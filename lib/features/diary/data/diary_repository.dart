import 'dart:convert';
import 'dart:io';

import '../../../core/security/vault_cipher.dart';
import '../domain/diary_record.dart';

enum DiaryVaultFileState { empty, legacyPlaintext, encrypted }

class DiaryRepository {
  DiaryRepository({this._storageDirectory, VaultCipher? cipher})
    : _cipher = cipher ?? VaultCipher();

  final Directory? _storageDirectory;
  final VaultCipher _cipher;
  VaultSession? _session;
  Future<void> _writeQueue = Future<void>.value();

  bool get isUnlocked => _session != null;

  Future<File> dataFile() async {
    final storageDirectory = _storageDirectory;
    if (storageDirectory != null) {
      await storageDirectory.create(recursive: true);
      return File(
        '${storageDirectory.path}${Platform.pathSeparator}journal.json',
      );
    }

    final String? basePath;
    if (Platform.isWindows) {
      basePath =
          Platform.environment['APPDATA'] ??
          Platform.environment['USERPROFILE'];
    } else if (Platform.isMacOS) {
      final home = Platform.environment['HOME'];
      basePath = home == null
          ? null
          : '$home${Platform.pathSeparator}Library'
                '${Platform.pathSeparator}Application Support';
    } else {
      basePath =
          Platform.environment['XDG_DATA_HOME'] ??
          _pathInHome('.local${Platform.pathSeparator}share');
    }
    if (basePath == null || basePath.isEmpty) {
      throw const FileSystemException(
        'Could not locate the user data directory for Memo.',
      );
    }

    final directory = Directory('$basePath${Platform.pathSeparator}Memo');
    await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}journal.json');
  }

  Future<DiaryVaultFileState> inspectVault() async {
    final file = await dataFile();
    if (!await file.exists()) return DiaryVaultFileState.empty;
    final bytes = await file.readAsBytes();
    if (_cipher.isEncrypted(bytes)) return DiaryVaultFileState.encrypted;
    _decodeWorkspace(jsonDecode(utf8.decode(bytes)));
    return DiaryVaultFileState.legacyPlaintext;
  }

  Future<void> createVault(String password) async {
    if (_session != null) {
      throw StateError('The diary vault is already unlocked.');
    }
    final file = await dataFile();
    DiaryWorkspace workspace = const DiaryWorkspace(notes: [], memories: []);
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      if (_cipher.isEncrypted(bytes)) {
        throw StateError('The diary vault already exists.');
      }
      workspace = _decodeWorkspace(jsonDecode(utf8.decode(bytes)));
    }

    final session = await _cipher.createSession(password);
    try {
      await _writeEncrypted(file, session, _encodeWorkspace(workspace));
      _session = session;
    } catch (_) {
      session.lock();
      rethrow;
    }
  }

  Future<void> unlock(String password) async {
    if (_session != null) return;
    final file = await dataFile();
    final encryptedFile = await file.readAsBytes();
    final session = await _cipher.openSession(password, encryptedFile);
    try {
      _decodeWorkspace(jsonDecode(await session.decrypt(encryptedFile)));
      _session = session;
    } catch (_) {
      session.lock();
      rethrow;
    }
  }

  void lock() {
    _session?.lock();
    _session = null;
  }

  Future<DiaryWorkspace> loadWorkspace() async {
    final session = _requireSession();
    final file = await dataFile();
    final decoded = jsonDecode(await session.decrypt(await file.readAsBytes()));
    return _decodeWorkspace(decoded);
  }

  DiaryWorkspace _decodeWorkspace(Object? decoded) {
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException(
        'The local journal file has an invalid shape.',
      );
    }
    final noteItems = decoded['notes'] as List<dynamic>? ?? const [];
    final memoryItems = decoded['memories'] as List<dynamic>? ?? const [];
    final peopleItems = decoded['people'] as List<dynamic>? ?? const [];
    final threadItems = decoded['threads'] as List<dynamic>? ?? const [];
    return DiaryWorkspace(
      notes: noteItems
          .map((item) => JournalNote.fromJson(item as Map<String, dynamic>))
          .toList(),
      memories: memoryItems
          .map((item) => PersonalMemory.fromJson(item as Map<String, dynamic>))
          .toList(),
      aboutMe: decoded['aboutMe'] as String? ?? '',
      people: peopleItems
          .map((item) => Person.fromJson(item as Map<String, dynamic>))
          .toList(),
      threads: threadItems
          .map((item) => ChatThread.fromJson(item as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, Object?> _encodeWorkspace(DiaryWorkspace workspace) => {
    'notes': workspace.notes.map((note) => note.toJson()).toList(),
    'memories': workspace.memories.map((memory) => memory.toJson()).toList(),
    'aboutMe': workspace.aboutMe,
    'people': workspace.people.map((person) => person.toJson()).toList(),
    'threads': workspace.threads.map((thread) => thread.toJson()).toList(),
  };

  Future<void> saveWorkspace({
    required List<JournalNote> notes,
    required List<PersonalMemory> memories,
    String aboutMe = '',
    List<Person> people = const [],
    List<ChatThread> threads = const [],
  }) {
    final operation = _writeQueue.then((_) async {
      final session = _requireSession();
      final file = await dataFile();
      final workspace = DiaryWorkspace(
        notes: notes,
        memories: memories,
        aboutMe: aboutMe,
        people: people,
        threads: threads,
      );
      await _writeEncrypted(file, session, _encodeWorkspace(workspace));
    });
    _writeQueue = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _writeEncrypted(
    File file,
    VaultSession session,
    Map<String, Object?> workspaceJson,
  ) async {
    final encrypted = await session.encrypt(jsonEncode(workspaceJson));
    final temporaryFile = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporaryFile.writeAsBytes(encrypted, flush: true);
      await temporaryFile.rename(file.path);
    } finally {
      if (await temporaryFile.exists()) {
        await temporaryFile.delete();
      }
    }
  }

  VaultSession _requireSession() {
    final session = _session;
    if (session == null) throw StateError('Unlock the diary vault first.');
    return session;
  }

  Future<List<DiaryRecord>> loadRecords() async {
    final workspace = await loadWorkspace();
    return [
      ...workspace.notes.map(
        (note) => DiaryRecord(
          id: note.id,
          type: DiaryRecordType.entry,
          title: note.title,
          text: note.body,
          occasionDate: note.occasionDate,
          recordedAt: note.recordedAt,
          linkedPeople: workspace.people
              .where((person) => note.personIds.contains(person.id))
              .toList(),
        ),
      ),
      ...workspace.memories.map(
        (memory) => DiaryRecord(
          id: memory.id,
          type: DiaryRecordType.memory,
          title: memory.title,
          text: memory.body,
          occasionDate: null,
          recordedAt: null,
        ),
      ),
      if (workspace.aboutMe.trim().isNotEmpty)
        DiaryRecord(
          id: 'about-me',
          type: DiaryRecordType.profile,
          title: 'About me',
          text: workspace.aboutMe,
          occasionDate: null,
          recordedAt: null,
        ),
      ...workspace.people.map(
        (person) => DiaryRecord(
          id: person.id,
          type: DiaryRecordType.person,
          title: person.name,
          text: [
            if (person.nicknames.isNotEmpty)
              'Nicknames: ${person.nicknames.join(', ')}',
            if (person.emails.isNotEmpty) 'Emails: ${person.emails.join(', ')}',
            if (person.details.trim().isNotEmpty) person.details.trim(),
          ].join('\n'),
          occasionDate: null,
          recordedAt: null,
          aliases: [...person.nicknames, ...person.emails],
        ),
      ),
    ];
  }

  String? _pathInHome(String relativePath) {
    final home = Platform.environment['HOME'];
    return home == null ? null : '$home${Platform.pathSeparator}$relativePath';
  }
}
