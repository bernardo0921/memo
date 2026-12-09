import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/ai/ai_compute_settings.dart';
import 'core/ai/ai_exceptions.dart';
import 'core/ai/local_ai_engine.dart';
import 'features/ai_assistant/domain/ai_assistant_service.dart';
import 'features/ai_assistant/presentation/thread_name_dialog.dart';
import 'features/diary/data/diary_repository.dart';
import 'features/diary/domain/diary_record.dart';
import 'features/people/presentation/people_page.dart';
import 'features/people/presentation/person_editor_dialog.dart';
import 'features/people/presentation/person_link_picker.dart';
import 'features/profile/presentation/profile_page.dart';
import 'features/security/presentation/vault_gate.dart';
import 'features/settings/presentation/settings_page.dart';

void main() {
  runApp(const MemoApp());
}

const _ink = Color(0xFF252923);
const _muted = Color(0xFF7C8179);
const _paper = Color(0xFFF8F8F4);
const _line = Color(0xFFE8E9E2);
const _green = Color(0xFF536B55);
const _paleGreen = Color(0xFFEAF0E8);

class _JournalTextController extends TextEditingController {
  _JournalTextController({super.text});

  static const _hiddenMarker = TextStyle(
    color: Colors.transparent,
    fontSize: 0.01,
    height: 0.01,
  );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = <InlineSpan>[];
    final lines = text.split('\n');
    for (var index = 0; index < lines.length; index++) {
      final line = lines[index];
      var content = line;
      var lineStyle = style;
      if (line.startsWith('## ')) {
        spans.add(const TextSpan(text: '## ', style: _hiddenMarker));
        content = line.substring(3);
        lineStyle = style?.merge(
          const TextStyle(
            fontSize: 19,
            height: 1.4,
            fontWeight: FontWeight.w600,
          ),
        );
      } else if (line.startsWith('- ')) {
        // Keep a two-character prefix so text offsets still match the source.
        spans.add(
          TextSpan(
            text: '\u2022 ',
            style: style?.merge(
              const TextStyle(color: _green, fontWeight: FontWeight.w700),
            ),
          ),
        );
        content = line.substring(2);
      } else if (line.startsWith('> ')) {
        spans.add(const TextSpan(text: '> ', style: _hiddenMarker));
        content = line.substring(2);
        lineStyle = style?.merge(
          const TextStyle(color: _muted, fontStyle: FontStyle.italic),
        );
      }

      spans.addAll(_inlineSpans(content, lineStyle));
      if (index < lines.length - 1) {
        spans.add(TextSpan(text: '\n', style: style));
      }
    }
    return TextSpan(style: style, children: spans);
  }

  List<InlineSpan> _inlineSpans(String value, TextStyle? baseStyle) {
    final spans = <InlineSpan>[];
    final pattern = RegExp(r'\*\*(.+?)\*\*|\*(.+?)\*');
    var offset = 0;
    for (final match in pattern.allMatches(value)) {
      if (match.start > offset) {
        spans.add(
          TextSpan(
            text: value.substring(offset, match.start),
            style: baseStyle,
          ),
        );
      }
      final bold = match.group(1);
      final marker = bold == null ? '*' : '**';
      spans.add(TextSpan(text: marker, style: _hiddenMarker));
      spans.add(
        TextSpan(
          text: bold ?? match.group(2),
          style: baseStyle?.merge(
            TextStyle(
              fontWeight: bold == null ? null : FontWeight.w700,
              fontStyle: bold == null ? FontStyle.italic : null,
            ),
          ),
        ),
      );
      spans.add(TextSpan(text: marker, style: _hiddenMarker));
      offset = match.end;
    }
    if (offset < value.length) {
      spans.add(TextSpan(text: value.substring(offset), style: baseStyle));
    }
    return spans;
  }
}

enum _VaultPhase { initializing, setup, locked, unlocked, error }

class MemoApp extends StatelessWidget {
  const MemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Memo — your private journal',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: _paper,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _green,
          surface: _paper,
          primary: _green,
        ),
        fontFamily: 'Segoe UI',
        textTheme: const TextTheme(
          headlineMedium: TextStyle(
            color: _ink,
            fontSize: 30,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.8,
          ),
          titleLarge: TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
          bodyMedium: TextStyle(color: _ink, fontSize: 14, height: 1.5),
        ),
      ),
      home: const MemoHome(),
    );
  }
}

class MemoHome extends StatefulWidget {
  const MemoHome({super.key});

  @override
  State<MemoHome> createState() => _MemoHomeState();
}

class _MemoHomeState extends State<MemoHome> with WidgetsBindingObserver {
  static const _idleLockDuration = Duration(minutes: 5);

  final _chatController = TextEditingController();
  final _chatFocusNode = FocusNode();
  final _searchController = TextEditingController();
  final _chatScrollController = ScrollController();
  final Map<String, _JournalTextController> _noteBodyControllers = {};
  final _repository = DiaryRepository();
  final _settingsStore = AiSettingsStore();
  late final LocalAiEngine _aiEngine;
  late final AiAssistantService _assistantService;
  final List<JournalNote> _notes = [];
  final List<PersonalMemory> _memories = [];
  final List<Person> _people = [];
  final List<ChatThread> _threads = [];
  final List<AssistantMessage> _messages = [];

  Timer? _saveTimer;
  Timer? _idleLockTimer;
  String _activePage = 'chat';
  String? _selectedNoteId;
  String? _selectedPersonId;
  String? _activeThreadId;
  String _aboutMe = '';
  bool _isLoaded = false;
  bool _isAnswering = false;
  String? _loadError;
  _VaultPhase _vaultPhase = _VaultPhase.initializing;
  DiaryVaultFileState _vaultFileState = DiaryVaultFileState.empty;
  DateTime? _lastActivity;
  int _sessionGeneration = 0;
  AiComputeSettings _aiSettings = const AiComputeSettings();
  List<AiComputeDevice> _computeDevices = const [];
  bool _isLoadingDevices = false;
  String? _deviceLoadError;
  bool _isApplyingAiSettings = false;
  Future<void>? _aiSettingsLoad;
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycleListener = AppLifecycleListener(
      onExitRequested: () async {
        if (_repository.isUnlocked) {
          try {
            await _flushData();
          } catch (_) {}
          _repository.lock();
        }
        return AppExitResponse.exit;
      },
    );
    _aiEngine = LocalAiEngine();
    _assistantService = AiAssistantService(
      repository: _repository,
      engine: _aiEngine,
    );
    _aiSettingsLoad = _loadAiSettings();
    _prepareVault();
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _idleLockTimer?.cancel();
    _saveTimer?.cancel();
    if (_repository.isUnlocked) {
      unawaited(_saveData().whenComplete(_repository.lock));
    } else {
      _repository.lock();
    }
    unawaited(_assistantService.dispose());
    _chatController.dispose();
    _chatFocusNode.dispose();
    _searchController.dispose();
    _chatScrollController.dispose();
    for (final controller in _noteBodyControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_vaultPhase != _VaultPhase.unlocked) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (_saveTimer != null) {
        unawaited(_flushData());
      }
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    final lastActivity = _lastActivity;
    if (lastActivity != null &&
        DateTime.now().difference(lastActivity) >= _idleLockDuration) {
      _lockVault();
    } else {
      _scheduleIdleLock();
    }
  }

  Future<void> _prepareVault() async {
    try {
      final status = await _repository.inspectVault();
      if (!mounted) return;
      setState(() {
        _vaultFileState = status;
        _vaultPhase = status == DiaryVaultFileState.encrypted
            ? _VaultPhase.locked
            : _VaultPhase.setup;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error.toString();
        _isLoaded = true;
        _vaultPhase = _VaultPhase.error;
      });
    }
  }

  Future<void> _submitVaultPassword(String password) async {
    if (_vaultPhase == _VaultPhase.setup) {
      await _repository.createVault(password);
      if (!mounted) {
        _repository.lock();
        return;
      }
      setState(() {
        _vaultFileState = DiaryVaultFileState.encrypted;
        _vaultPhase = _VaultPhase.locked;
      });
    } else {
      await _repository.unlock(password);
    }
    try {
      final workspace = await _repository.loadWorkspace();
      if (!mounted) return;
      setState(() {
        _notes
          ..clear()
          ..addAll(workspace.notes);
        _memories
          ..clear()
          ..addAll(workspace.memories);
        _people
          ..clear()
          ..addAll(workspace.people);
        _threads
          ..clear()
          ..addAll(workspace.threads);
        _aboutMe = workspace.aboutMe;
        final latestThread = _latestThread;
        _activeThreadId = latestThread?.id;
        _messages
          ..clear()
          ..addAll(latestThread?.messages ?? const []);
        _isLoaded = true;
        _loadError = null;
        _vaultPhase = _VaultPhase.unlocked;
      });
      _recordActivity();
      unawaited(_preloadAiEngine());
    } catch (_) {
      _repository.lock();
      rethrow;
    }
  }

  void _recordActivity() {
    if (_vaultPhase != _VaultPhase.unlocked) return;
    _lastActivity = DateTime.now();
    _scheduleIdleLock();
  }

  void _scheduleIdleLock() {
    _idleLockTimer?.cancel();
    final lastActivity = _lastActivity;
    if (lastActivity == null || _vaultPhase != _VaultPhase.unlocked) return;
    final remaining =
        _idleLockDuration - DateTime.now().difference(lastActivity);
    _idleLockTimer = Timer(
      remaining.isNegative ? Duration.zero : remaining,
      _lockVault,
    );
  }

  Future<void> _lockVault() async {
    if (_vaultPhase != _VaultPhase.unlocked) return;
    _idleLockTimer?.cancel();
    try {
      await _flushData();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save before locking: $error')),
        );
      }
      _recordActivity();
      return;
    }
    if (_isAnswering) {
      try {
        _assistantService.cancel();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Could not cancel AI work: $error')),
          );
        }
      }
    }
    _sessionGeneration++;
    _repository.lock();
    _lastActivity = null;
    if (!mounted) return;
    setState(() {
      _notes.clear();
      _memories.clear();
      _people.clear();
      _threads.clear();
      _messages.clear();
      _aboutMe = '';
      _activeThreadId = null;
      _selectedPersonId = null;
      _chatController.clear();
      _searchController.clear();
      _selectedNoteId = null;
      _isAnswering = false;
      _isLoaded = false;
      _vaultPhase = _VaultPhase.locked;
    });
  }

  Future<void> _loadData() async {
    if (mounted) {
      setState(() {
        _isLoaded = false;
        _loadError = null;
      });
    }
    try {
      final workspace = await _repository.loadWorkspace();
      if (!mounted) return;
      setState(() {
        _notes
          ..clear()
          ..addAll(workspace.notes);
        _memories
          ..clear()
          ..addAll(workspace.memories);
        _people
          ..clear()
          ..addAll(workspace.people);
        _threads
          ..clear()
          ..addAll(workspace.threads);
        _aboutMe = workspace.aboutMe;
        final latestThread = _latestThread;
        _activeThreadId = latestThread?.id;
        _messages
          ..clear()
          ..addAll(latestThread?.messages ?? const []);
        _isLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error.toString();
        _isLoaded = true;
      });
    }
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 350), _saveData);
  }

  Future<void> _saveData() async {
    _syncActiveThread();
    await _repository.saveWorkspace(
      notes: _notes,
      memories: _memories,
      aboutMe: _aboutMe,
      people: _people,
      threads: _threads,
    );
  }

  Future<void> _flushData() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    await _saveData();
  }

  String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

  void _createNote() {
    final now = DateTime.now();
    final note = JournalNote(
      id: _newId(),
      title: '',
      body: '',
      occasionDate: now,
      recordedAt: now,
      updatedAt: now,
    );
    setState(() {
      _notes.insert(0, note);
      _selectedNoteId = note.id;
      _activePage = 'journal';
    });
    _scheduleSave();
  }

  void _deleteNote(JournalNote note) {
    setState(() {
      _notes.remove(note);
      if (_selectedNoteId == note.id) {
        _selectedNoteId = _notes.isEmpty ? null : _notes.first.id;
      }
    });
    _scheduleSave();
  }

  void _updateNote(
    JournalNote note, {
    String? title,
    String? body,
    DateTime? occasionDate,
    DateTime? recordedAt,
    List<String>? personIds,
  }) {
    setState(() {
      if (title != null) note.title = title;
      if (body != null) note.body = body;
      if (occasionDate != null) note.occasionDate = occasionDate;
      if (recordedAt != null) note.recordedAt = recordedAt;
      if (personIds != null) {
        note.personIds
          ..clear()
          ..addAll(personIds);
      }
      note.updatedAt = DateTime.now();
    });
    _scheduleSave();
  }

  Future<void> _selectNoteDate(
    JournalNote note,
    DiaryDateBasis dateBasis,
  ) async {
    final currentDate =
        (dateBasis == DiaryDateBasis.occasion
            ? note.occasionDate
            : note.recordedAt) ??
        note.recordedAt;
    final date = await showDatePicker(
      context: context,
      initialDate: currentDate,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
      helpText: dateBasis == DiaryDateBasis.occasion
          ? 'When did this happen?'
          : 'When did you record this entry?',
    );
    if (date == null || !mounted) return;
    if (dateBasis == DiaryDateBasis.occasion) {
      _updateNote(
        note,
        occasionDate: DateTime(date.year, date.month, date.day),
      );
    } else {
      _updateNote(
        note,
        recordedAt: DateTime(
          date.year,
          date.month,
          date.day,
          currentDate.hour,
          currentDate.minute,
          currentDate.second,
        ),
      );
    }
  }

  Future<void> _addMemory() async {
    final result = await showDialog<PersonalMemory>(
      context: context,
      builder: (context) => const AddMemoryDialog(),
    );
    if (result == null || !mounted) return;
    setState(() => _memories.insert(0, result));
    _scheduleSave();
  }

  ChatThread? get _latestThread {
    if (_threads.isEmpty) return null;
    final threads = _threads.toList()
      ..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
    return threads.first;
  }

  void _syncActiveThread() {
    if (_messages.isEmpty) return;
    final now = DateTime.now();
    final id = _activeThreadId ?? _newId();
    _activeThreadId = id;
    final existingIndex = _threads.indexWhere((thread) => thread.id == id);
    final firstUserMessage = _messages.firstWhere(
      (message) => message.fromUser,
      orElse: () => const AssistantMessage(text: '', fromUser: true),
    );
    final generatedTitle = firstUserMessage.text.trim();
    final title = generatedTitle.length > 42
        ? '${generatedTitle.substring(0, 39)}...'
        : generatedTitle.isEmpty
        ? 'New conversation'
        : generatedTitle;
    final existing = existingIndex < 0 ? null : _threads[existingIndex];
    final thread = ChatThread(
      id: id,
      title: existing?.isTitleCustom == true ? existing!.title : title,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
      isTitleCustom: existing?.isTitleCustom ?? false,
      messages: List<AssistantMessage>.of(_messages),
    );
    if (existingIndex < 0) {
      _threads.insert(0, thread);
    } else {
      _threads[existingIndex] = thread;
    }
  }

  Future<void> _selectThread(ChatThread thread) async {
    if (_isAnswering || thread.id == _activeThreadId) {
      setState(() => _activePage = 'chat');
      return;
    }
    await _flushData();
    if (!mounted) return;
    setState(() {
      _activeThreadId = thread.id;
      _messages
        ..clear()
        ..addAll(thread.messages);
      _activePage = 'chat';
    });
  }

  void _startNewThread() {
    if (_isAnswering) return;
    _activeThreadId = null;
    setState(() {
      _messages.clear();
      _activePage = 'chat';
    });
  }

  void _clearCurrentThread() {
    final id = _activeThreadId;
    setState(() {
      _messages.clear();
      if (id != null) _threads.removeWhere((thread) => thread.id == id);
      _activeThreadId = null;
    });
    _scheduleSave();
  }

  Future<void> _renameThread(ChatThread thread) async {
    final name = await ThreadNameDialog.show(context, thread.title);
    if (name == null || name.trim().isEmpty || !mounted) return;
    setState(() {
      thread
        ..title = name.trim()
        ..isTitleCustom = true
        ..updatedAt = DateTime.now();
    });
    _scheduleSave();
  }

  void _deleteThread(ChatThread thread) {
    setState(() {
      _threads.removeWhere((item) => item.id == thread.id);
      if (_activeThreadId == thread.id) {
        _messages.clear();
        _activeThreadId = null;
      }
    });
    _scheduleSave();
  }

  void _savePerson(Person person) {
    final index = _people.indexWhere((item) => item.id == person.id);
    setState(() {
      if (index < 0) {
        _people.add(person);
      } else {
        _people[index] = person;
      }
      _selectedPersonId = person.id;
    });
    _scheduleSave();
  }

  Future<void> _addPersonToNote(JournalNote note) async {
    final person = await PersonEditorDialog.show(context);
    if (person == null || !mounted) return;
    _savePerson(person);
    _updateNote(note, personIds: [...note.personIds, person.id]);
  }

  void _togglePersonOnNote(JournalNote note, Person person) {
    final ids = List<String>.of(note.personIds);
    if (!ids.remove(person.id)) ids.add(person.id);
    _updateNote(note, personIds: ids);
  }

  Future<void> _sendMessage([String? suggestion]) async {
    final text = (suggestion ?? _chatController.text).trim();
    if (text.isEmpty || _isAnswering) return;
    final sessionGeneration = _sessionGeneration;
    final conversation = List<AssistantMessage>.of(_messages);
    setState(() {
      _messages.add(AssistantMessage(text: text, fromUser: true));
      _chatController.clear();
      _isAnswering = true;
    });
    try {
      await _aiSettingsLoad;
      _syncActiveThread();
      await _flushData();
      final reply = await _assistantService.ask(
        question: text,
        conversation: conversation,
      );
      if (!mounted || sessionGeneration != _sessionGeneration) return;
      setState(() {
        _messages.add(
          AssistantMessage(
            text: reply.text,
            fromUser: false,
            sources: reply.sources,
          ),
        );
        _syncActiveThread();
      });
      _scheduleSave();
    } on AiCancelledException {
      if (!mounted || sessionGeneration != _sessionGeneration) return;
      setState(() {
        _messages.add(
          const AssistantMessage(text: 'Response cancelled.', fromUser: false),
        );
        _syncActiveThread();
      });
      _scheduleSave();
    } catch (error) {
      if (!mounted || sessionGeneration != _sessionGeneration) return;
      setState(() {
        _messages.add(
          AssistantMessage(
            text: 'I could not complete the local AI request: $error',
            fromUser: false,
            isError: true,
          ),
        );
        _syncActiveThread();
      });
      _scheduleSave();
    } finally {
      if (mounted && sessionGeneration == _sessionGeneration) {
        setState(() => _isAnswering = false);
      }
    }
    if (!mounted || sessionGeneration != _sessionGeneration) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScrollController.hasClients) {
        _chatScrollController.animateTo(
          _chatScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_vaultPhase == _VaultPhase.initializing) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: _green)),
      );
    }
    if (_vaultPhase == _VaultPhase.setup || _vaultPhase == _VaultPhase.locked) {
      return VaultGate(
        isSetup: _vaultPhase == _VaultPhase.setup,
        migratingExistingData:
            _vaultFileState == DiaryVaultFileState.legacyPlaintext,
        onSubmit: _submitVaultPassword,
      );
    }
    if (!_isLoaded) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: _green)),
      );
    }
    if (_loadError != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: _green,
                  size: 32,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Your local journal could not be opened.',
                  style: TextStyle(
                    color: _ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _loadError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _muted, fontSize: 12),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _vaultPhase == _VaultPhase.error
                      ? _prepareVault
                      : _loadData,
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Listener(
      onPointerDown: (_) => _recordActivity(),
      onPointerMove: (_) => _recordActivity(),
      onPointerSignal: (_) => _recordActivity(),
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent) _recordActivity();
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          body: Row(
            children: [
              _buildNavigation(MediaQuery.sizeOf(context).width),
              Expanded(
                child: Column(
                  children: [
                    _buildTopBar(),
                    Expanded(child: _buildActivePage()),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _loadAiSettings() async {
    final loaded = await _settingsStore.load();
    await _aiEngine.applyComputeSettings(loaded, loadIfIdle: false);
    if (!mounted) return;
    setState(() => _aiSettings = loaded);
  }

  Future<void> _preloadAiEngine() async {
    try {
      await _aiSettingsLoad;
      await _assistantService.initialize();
      if (mounted) setState(() {});
    } catch (_) {
      // Surface missing model or device errors only when the user invokes AI or opens Settings.
    }
  }

  Future<void> _refreshComputeDevices() async {
    if (_isLoadingDevices) return;
    setState(() {
      _isLoadingDevices = true;
      _deviceLoadError = null;
    });
    try {
      final devices = await _aiEngine.listComputeDevices();
      if (!mounted) return;
      setState(() => _computeDevices = devices);
    } catch (error) {
      if (!mounted) return;
      setState(() => _deviceLoadError = error.toString());
    } finally {
      if (mounted) {
        setState(() => _isLoadingDevices = false);
      }
    }
  }

  Future<void> _applyAiSettings(AiComputeSettings next) async {
    setState(() => _isApplyingAiSettings = true);
    try {
      await _aiSettingsLoad;
      await _settingsStore.save(next);
      await _aiEngine.applyComputeSettings(next, loadIfIdle: true);
      if (!mounted) return;
      setState(() => _aiSettings = next);
    } finally {
      if (mounted) {
        setState(() => _isApplyingAiSettings = false);
      }
    }
  }

  void _openSettingsPage() {
    setState(() => _activePage = 'settings');
    if (_computeDevices.isEmpty && !_isLoadingDevices) {
      unawaited(_refreshComputeDevices());
    }
  }

  Widget _buildActivePage() => switch (_activePage) {
    'journal' => _buildJournal(),
    'profile' => ProfilePage(
      aboutMe: _aboutMe,
      memories: _memories,
      onAboutMeChanged: (value) {
        setState(() => _aboutMe = value);
        _scheduleSave();
      },
      onAddMemory: _addMemory,
      onRemoveMemory: (memory) {
        setState(() => _memories.remove(memory));
        _scheduleSave();
      },
    ),
    'people' => PeoplePage(
      people: _people,
      selectedPersonId: _selectedPersonId,
      onSavePerson: _savePerson,
    ),
    'settings' => SettingsPage(
      devices: _computeDevices,
      isLoadingDevices: _isLoadingDevices,
      deviceLoadError: _deviceLoadError,
      settings: _aiSettings,
      engineStatus: _aiEngine.status,
      isApplying: _isApplyingAiSettings,
      isBusy: _isAnswering,
      onRefreshDevices: _refreshComputeDevices,
      onApplySettings: _applyAiSettings,
    ),
    _ => _buildChat(),
  };

  Widget _buildNavigation(double width) {
    final compact = width < 720;
    final navWidth = compact ? 76.0 : 224.0;
    return Container(
      width: navWidth,
      decoration: const BoxDecoration(
        color: Color(0xFFF1F2EC),
        border: Border(right: BorderSide(color: _line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 16 : 24, 25, 16, 30),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: _green,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    Icons.auto_awesome_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(width: 11),
                  const Text(
                    'memo',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.7,
                    ),
                  ),
                ],
              ],
            ),
          ),
          _navItem(
            icon: Icons.chat_bubble_outline_rounded,
            label: 'AI chat',
            selected: _activePage == 'chat',
            compact: compact,
            onTap: () => setState(() => _activePage = 'chat'),
          ),
          _navItem(
            icon: Icons.menu_book_rounded,
            label: 'Journal',
            selected: _activePage == 'journal',
            compact: compact,
            onTap: () => setState(() => _activePage = 'journal'),
          ),
          _navItem(
            icon: Icons.people_outline_rounded,
            label: 'People',
            selected: _activePage == 'people',
            compact: compact,
            onTap: () => setState(() => _activePage = 'people'),
          ),
          _navItem(
            icon: Icons.account_circle_outlined,
            label: 'About me',
            selected: _activePage == 'profile',
            compact: compact,
            onTap: () => setState(() => _activePage = 'profile'),
          ),
          _navItem(
            icon: Icons.tune_rounded,
            label: 'Settings',
            selected: _activePage == 'settings',
            compact: compact,
            onTap: _openSettingsPage,
          ),
          if (!compact)
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 24),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 14, 8),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'CONVERSATIONS',
                              style: TextStyle(
                                color: _muted,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Start a new chat',
                            onPressed: _startNewThread,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                    ),
                    if (_threads.isEmpty)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(24, 2, 20, 8),
                        child: Text(
                          'Your saved chats will appear here.',
                          style: TextStyle(
                            color: _muted,
                            fontSize: 11,
                            height: 1.5,
                          ),
                        ),
                      )
                    else
                      ...(_threads.toList()..sort(
                            (left, right) =>
                                right.updatedAt.compareTo(left.updatedAt),
                          ))
                          .take(8)
                          .map(_threadItem),
                    const SizedBox(height: 17),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 14, 8),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'YOUR SPACE',
                              style: TextStyle(
                                color: _muted,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'New journal entry',
                            onPressed: _createNote,
                            icon: const Icon(Icons.add_rounded, size: 18),
                            visualDensity: VisualDensity.compact,
                          ),
                        ],
                      ),
                    ),
                    if (_notes.isEmpty)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(24, 2, 20, 8),
                        child: Text(
                          'Your entries will appear here.',
                          style: TextStyle(
                            color: _muted,
                            fontSize: 11,
                            height: 1.5,
                          ),
                        ),
                      )
                    else
                      ..._notes.take(5).map(_recentNoteItem),
                  ],
                ),
              ),
            ),
          const Spacer(),
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 12 : 20, 12, 12, 20),
            child: Row(
              children: [
                const CircleAvatar(
                  radius: 17,
                  backgroundColor: Color(0xFFDCE4D8),
                  child: Icon(Icons.person_outline_rounded, color: _green),
                ),
                if (!compact) ...[
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Your private space',
                          style: TextStyle(
                            color: _ink,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          'Stored on this device',
                          style: TextStyle(color: _muted, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem({
    required IconData icon,
    required String label,
    required bool selected,
    required bool compact,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: 3),
      child: Tooltip(
        message: compact ? label : '',
        child: Material(
          color: selected ? _paleGreen : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: SizedBox(
              height: 42,
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (!compact) const SizedBox(width: 12),
                  Icon(icon, size: 18, color: selected ? _green : _muted),
                  if (!compact) ...[
                    const SizedBox(width: 12),
                    Text(
                      label,
                      style: TextStyle(
                        color: selected ? _green : _ink,
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _recentNoteItem(JournalNote note) {
    final title = note.title.trim().isEmpty ? 'Untitled entry' : note.title;
    return InkWell(
      onTap: () => setState(() {
        _selectedNoteId = note.id;
        _activePage = 'journal';
      }),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(26, 9, 18, 9),
        child: Row(
          children: [
            const Icon(Icons.description_outlined, size: 15, color: _muted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _ink, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _threadItem(ChatThread thread) {
    final title = thread.title.trim().isEmpty
        ? 'New conversation'
        : thread.title;
    return Padding(
      padding: const EdgeInsets.only(left: 14, right: 7),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _selectThread(thread),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 14,
                      color: thread.id == _activeThreadId ? _green : _muted,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _ink,
                          fontSize: 11,
                          fontWeight: thread.id == _activeThreadId
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Conversation actions',
            padding: EdgeInsets.zero,
            iconSize: 16,
            onSelected: (action) {
              if (action == 'rename') _renameThread(thread);
              if (action == 'delete') _deleteThread(thread);
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'rename', child: Text('Rename')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    final pageTitle = switch (_activePage) {
      'journal' => 'Journal',
      'profile' => 'About me',
      'people' => 'People',
      'settings' => 'Settings',
      _ => 'AI chat',
    };
    final engineStatus = _aiEngine.status;
    final statusLabel = _isAnswering
        ? 'Working locally'
        : engineStatus.isLoaded && engineStatus.offloadedLayers > 0
        ? 'GPU · ${engineStatus.offloadedLayers}/${engineStatus.totalLayers} layers'
        : engineStatus.isLoaded
        ? 'CPU · on-device'
        : 'On-device AI · no cloud';
    return Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: const BoxDecoration(
        color: _paper,
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: Row(
        children: [
          Text(
            pageTitle,
            style: const TextStyle(
              color: _ink,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFF0F1EC),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                if (_isAnswering)
                  const SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: _green,
                    ),
                  )
                else
                  const Icon(Icons.circle, size: 7, color: _green),
                const SizedBox(width: 7),
                Text(
                  statusLabel,
                  style: const TextStyle(color: _muted, fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (_activePage == 'chat')
            IconButton(
              tooltip: 'Start a new conversation',
              onPressed: _startNewThread,
              icon: const Icon(Icons.add_comment_outlined, size: 19),
              color: _muted,
            ),
          if (_activePage == 'chat' && (_messages.isNotEmpty || _isAnswering))
            IconButton(
              tooltip: _isAnswering
                  ? 'Cancel response'
                  : 'Delete this conversation',
              onPressed: _isAnswering ? _cancelResponse : _clearCurrentThread,
              icon: Icon(
                _isAnswering
                    ? Icons.stop_circle_outlined
                    : Icons.delete_sweep_outlined,
                size: 19,
                color: _isAnswering ? _green : _muted,
              ),
            ),
          IconButton(
            tooltip: 'Lock journal now',
            onPressed: _lockVault,
            icon: const Icon(Icons.lock_outline_rounded, size: 19),
            color: _muted,
          ),
        ],
      ),
    );
  }

  Widget _buildChat() {
    return Column(
      children: [
        Expanded(
          child: _messages.isEmpty
              ? _buildChatWelcome()
              : ListView.builder(
                  controller: _chatScrollController,
                  padding: const EdgeInsets.fromLTRB(38, 35, 38, 22),
                  itemCount: _messages.length + (_isAnswering ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index == _messages.length) {
                      return _buildThinkingIndicator();
                    }
                    final message = _messages[index];
                    return _chatBubble(message);
                  },
                ),
        ),
        _buildComposer(),
      ],
    );
  }

  Widget _buildThinkingIndicator() {
    return const Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(bottom: 16),
        child: Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 1.7, color: _green),
            ),
            SizedBox(width: 10),
            Text(
              'Searching your journal and thinking locally…',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChatWelcome() {
    final date = DateTime.now();
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final dateLabel =
        '${weekdays[date.weekday - 1]}, ${months[date.month - 1]} ${date.day}';

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 30, 32, 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dateLabel.toUpperCase(),
                style: const TextStyle(
                  color: _muted,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Today, in your words.',
                style: TextStyle(
                  color: _ink,
                  fontSize: 34,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -1.1,
                ),
              ),
              const SizedBox(height: 9),
              const Text(
                'A quiet place to untangle a thought, capture a moment, or simply begin.',
                style: TextStyle(color: _muted, fontSize: 14, height: 1.6),
              ),
              const SizedBox(height: 36),
              const Text(
                'A few ways to get started',
                style: TextStyle(
                  color: _ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 13),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _promptCard(
                    icon: Icons.wb_sunny_outlined,
                    title: 'Check in with yourself',
                    prompt: 'What’s been on my mind today?',
                  ),
                  _promptCard(
                    icon: Icons.spa_outlined,
                    title: 'Notice a small win',
                    prompt: 'What’s one thing that went well today?',
                  ),
                  _promptCard(
                    icon: Icons.edit_note_rounded,
                    title: 'Start a journal entry',
                    prompt: 'Help me get started with today’s journal.',
                  ),
                ],
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  const Icon(
                    Icons.lock_outline_rounded,
                    size: 14,
                    color: _muted,
                  ),
                  const SizedBox(width: 7),
                  const Text(
                    'Your writing stays on this device.',
                    style: TextStyle(color: _muted, fontSize: 11),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _promptCard({
    required IconData icon,
    required String title,
    required String prompt,
  }) {
    return SizedBox(
      width: 198,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            _chatController.text = prompt;
            _chatController.selection = TextSelection.collapsed(
              offset: _chatController.text.length,
            );
            _chatFocusNode.requestFocus();
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 92),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 18, color: _green),
                const SizedBox(height: 13),
                Text(
                  title,
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  prompt,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 10,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chatBubble(AssistantMessage message) {
    return Align(
      alignment: message.fromUser
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 580),
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 13),
        decoration: BoxDecoration(
          color: message.fromUser
              ? _green
              : message.isError
              ? const Color(0xFFFFF1EF)
              : Colors.white,
          borderRadius: BorderRadius.circular(15),
          border: message.fromUser
              ? null
              : Border.all(
                  color: message.isError ? const Color(0xFFE7C7C2) : _line,
                ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    message.fromUser
                        ? Icons.person_outline_rounded
                        : Icons.auto_awesome_rounded,
                    size: 13,
                    color: message.fromUser
                        ? Colors.white.withValues(alpha: 0.8)
                        : _green,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    message.fromUser ? 'You' : 'Memo · on-device',
                    style: TextStyle(
                      color: message.fromUser
                          ? Colors.white.withValues(alpha: 0.8)
                          : _muted,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              message.text,
              style: TextStyle(
                color: message.fromUser
                    ? Colors.white
                    : message.isError
                    ? const Color(0xFF8F3F35)
                    : _ink,
                fontSize: 13,
                height: 1.55,
              ),
            ),
            if (message.sources.isNotEmpty && !message.fromUser) ...[
              const SizedBox(height: 12),
              const Divider(height: 1, color: _line),
              const SizedBox(height: 8),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: message.sources.map((source) {
                  final date = switch (source.type) {
                    DiaryRecordType.entry =>
                      'Occasion ${source.occasionDate == null ? 'unknown' : _formatDate(source.occasionDate!)} · '
                          'recorded ${source.recordedAt == null ? 'unknown' : _formatDate(source.recordedAt!)}',
                    DiaryRecordType.memory => 'Profile note',
                    DiaryRecordType.profile => 'Profile',
                    DiaryRecordType.person => 'Person',
                  };
                  return ActionChip(
                    avatar: const Icon(
                      Icons.open_in_new_rounded,
                      color: _green,
                      size: 13,
                    ),
                    label: Text('${source.title} · $date'),
                    onPressed: () => _openSource(source),
                    visualDensity: VisualDensity.compact,
                    backgroundColor: _paleGreen,
                    side: BorderSide.none,
                    labelStyle: const TextStyle(color: _green, fontSize: 10),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _openSource(DiarySource source) {
    setState(() {
      switch (source.type) {
        case DiaryRecordType.entry:
          _selectedNoteId = source.id;
          _activePage = 'journal';
          break;
        case DiaryRecordType.person:
          _selectedPersonId = source.id;
          _activePage = 'people';
          break;
        case DiaryRecordType.profile:
        case DiaryRecordType.memory:
          _activePage = 'profile';
          break;
      }
    });
  }

  void _cancelResponse() {
    try {
      _assistantService.cancel();
    } catch (error) {
      setState(() {
        _messages.add(
          AssistantMessage(
            text: 'I could not cancel the local request: $error',
            fromUser: false,
            isError: true,
          ),
        );
      });
    }
  }

  Widget _buildComposer() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 23),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(17, 7, 8, 7),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: const Color(0xFFDCDDD5)),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x08000000),
                      blurRadius: 16,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Focus(
                        onKeyEvent: (node, event) {
                          if (event is KeyDownEvent &&
                              event.logicalKey == LogicalKeyboardKey.enter &&
                              !HardwareKeyboard.instance.isShiftPressed) {
                            if (!_isAnswering) _sendMessage();
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: TextField(
                          controller: _chatController,
                          focusNode: _chatFocusNode,
                          readOnly: _isAnswering,
                          minLines: 1,
                          maxLines: 5,
                          textCapitalization: TextCapitalization.sentences,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendMessage(),
                          decoration: const InputDecoration(
                            hintText: 'Write a thought, or ask yourself a question...',
                            hintStyle: TextStyle(color: _muted, fontSize: 13),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.symmetric(vertical: 11),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: 'Send message',
                      onPressed: _isAnswering ? null : _sendMessage,
                      style: IconButton.styleFrom(
                        backgroundColor: _green,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 9),
              Text(
                _isAnswering ? 'Your model runs entirely on this device.' : 'Private, on-device answers. Your notes are never sent to a service.',
                style: const TextStyle(color: _muted, fontSize: 10),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildJournal() {
    final selectedNote = _notes
        .where((note) => note.id == _selectedNoteId)
        .firstOrNull;
    final filteredNotes = _notes.where((note) {
      final query = _searchController.text.trim().toLowerCase();
      return query.isEmpty ||
          note.title.toLowerCase().contains(query) ||
          note.body.toLowerCase().contains(query);
    }).toList();
    return Row(
      children: [
        SizedBox(
          width: 250,
          child: Container(
            decoration: const BoxDecoration(
              border: Border(right: BorderSide(color: _line)),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(17, 18, 13, 12),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Entries',
                          style: TextStyle(
                            color: _ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'New journal entry',
                        onPressed: _createNote,
                        icon: const Icon(Icons.add_rounded, size: 19),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  child: SizedBox(
                    height: 36,
                    child: TextField(
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontSize: 12),
                      decoration: InputDecoration(
                        hintText: 'Search entries',
                        hintStyle: const TextStyle(color: _muted, fontSize: 12),
                        prefixIcon: const Icon(Icons.search_rounded, size: 17),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 34,
                        ),
                        contentPadding: EdgeInsets.zero,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9),
                          borderSide: const BorderSide(color: _line),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(9),
                          borderSide: const BorderSide(color: _line),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: filteredNotes.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(22),
                            child: Text(
                              _notes.isEmpty
                                  ? 'Your journal is ready when you are.'
                                  : 'No entries match your search.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: _muted,
                                fontSize: 12,
                                height: 1.5,
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          itemCount: filteredNotes.length,
                          itemBuilder: (context, index) {
                            final note = filteredNotes[index];
                            final active = selectedNote?.id == note.id;
                            return Material(
                              color: active ? _paleGreen : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () =>
                                    setState(() => _selectedNoteId = note.id),
                                child: Padding(
                                  padding: const EdgeInsets.all(11),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        note.title.trim().isEmpty
                                            ? 'Untitled entry'
                                            : note.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: _ink,
                                          fontSize: 12,
                                          fontWeight: active
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        note.body.trim().isEmpty
                                            ? 'No additional text'
                                            : note.body.replaceAll('\n', ' '),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: _muted,
                                          fontSize: 10,
                                          height: 1.4,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        _formatDate(
                                          note.occasionDate ?? note.recordedAt,
                                        ),
                                        style: const TextStyle(
                                          color: _muted,
                                          fontSize: 9,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: selectedNote == null
              ? _buildJournalEmpty()
              : _buildNoteEditor(selectedNote),
        ),
      ],
    );
  }

  Widget _buildJournalEmpty() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: _paleGreen,
              borderRadius: BorderRadius.circular(17),
            ),
            child: const Icon(Icons.edit_note_rounded, color: _green, size: 27),
          ),
          const SizedBox(height: 17),
          const Text(
            'Make room for a thought.',
            style: TextStyle(
              color: _ink,
              fontSize: 19,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 7),
          const Text(
            'Your entries are private and saved on this device.',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _createNote,
            icon: const Icon(Icons.add_rounded, size: 17),
            label: const Text('Write an entry'),
            style: FilledButton.styleFrom(
              backgroundColor: _green,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoteEditor(JournalNote note) {
    final bodyController = _noteBodyControllers.putIfAbsent(
      note.id,
      () => _JournalTextController(text: note.body),
    );
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 15, 20, 10),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _dateControl(
                      'Occasion',
                      note.occasionDate,
                      Icons.event_outlined,
                      () => _selectNoteDate(note, DiaryDateBasis.occasion),
                    ),
                    _dateControl(
                      'Recorded',
                      note.recordedAt,
                      Icons.edit_calendar_outlined,
                      () => _selectNoteDate(note, DiaryDateBasis.recorded),
                    ),
                    Text(
                      'Edited ${_formatDate(note.updatedAt)}',
                      style: const TextStyle(color: _muted, fontSize: 10),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Delete entry',
                onPressed: () => _deleteNote(note),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                color: _muted,
              ),
            ],
          ),
        ),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(38, 12, 38, 30),
                child: Column(
                  children: [
                    TextFormField(
                      key: ValueKey('note-title-${note.id}'),
                      initialValue: note.title,
                      onChanged: (value) => _updateNote(note, title: value),
                      style: const TextStyle(
                        color: _ink,
                        fontSize: 27,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.6,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Give this entry a title',
                        hintStyle: TextStyle(color: Color(0xFFB3B7AE)),
                        border: InputBorder.none,
                      ),
                    ),
                    const SizedBox(height: 7),
                    const Divider(color: _line, height: 1),
                    PersonLinkPicker(
                      text: '${note.title}\n${note.body}',
                      people: _people,
                      linkedPersonIds: note.personIds,
                      onTogglePerson: (person) =>
                          _togglePersonOnNote(note, person),
                      onAddPerson: () => _addPersonToNote(note),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        _formatAction(
                          'Bold',
                          Icons.format_bold_rounded,
                          () => _wrapSelection(bodyController, '**'),
                        ),
                        _formatAction(
                          'Italic',
                          Icons.format_italic_rounded,
                          () => _wrapSelection(bodyController, '*'),
                        ),
                        _formatAction(
                          'Heading',
                          Icons.title_rounded,
                          () => _prefixLines(bodyController, '## '),
                        ),
                        _formatAction(
                          'Bullet list',
                          Icons.format_list_bulleted_rounded,
                          () => _prefixLines(bodyController, '- '),
                        ),
                        const Spacer(),
                        Text(
                          '${note.body.trim().isEmpty ? 0 : note.body.trim().split(RegExp(r'\s+')).length} words',
                          style: const TextStyle(color: _muted, fontSize: 10),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: TextFormField(
                        key: ValueKey('note-body-${note.id}'),
                        controller: bodyController,
                        onChanged: (value) => _updateNote(note, body: value),
                        expands: true,
                        minLines: null,
                        maxLines: null,
                        textAlignVertical: TextAlignVertical.top,
                        style: const TextStyle(
                          color: _ink,
                          fontSize: 14,
                          height: 1.8,
                        ),
                        decoration: const InputDecoration(
                          hintText: 'Start anywhere. What happened today? What would you like to remember?',
                          hintStyle: TextStyle(color: Color(0xFFB3B7AE)),
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _formatAction(String label, IconData icon, VoidCallback onPressed) =>
      Tooltip(
        message: label,
        child: IconButton(
          onPressed: onPressed,
          icon: Icon(icon, size: 17),
          color: _muted,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        ),
      );

  void _wrapSelection(TextEditingController controller, String marker) {
    final value = controller.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    final selected = value.text.substring(start, end);
    final replacement = '$marker${selected.isEmpty ? 'text' : selected}$marker';
    final text = value.text.replaceRange(start, end, replacement);
    controller.value = TextEditingValue(
      text: text,
      selection: selected.isEmpty
          ? TextSelection.collapsed(offset: start + marker.length)
          : TextSelection.collapsed(offset: start + replacement.length),
    );
    final note = _notes
        .where((item) => _noteBodyControllers[item.id] == controller)
        .firstOrNull;
    if (note != null) _updateNote(note, body: text);
  }

  void _prefixLines(TextEditingController controller, String prefix) {
    final value = controller.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    final lineStart = value.text.lastIndexOf('\n', start - 1) + 1;
    final lineEndIndex = value.text.indexOf('\n', end);
    final lineEnd = lineEndIndex < 0 ? value.text.length : lineEndIndex;
    final selectedLines = value.text.substring(lineStart, lineEnd);
    final replacement = selectedLines
        .split('\n')
        .map((line) => '$prefix$line')
        .join('\n');
    final text = value.text.replaceRange(lineStart, lineEnd, replacement);
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: lineStart + replacement.length,
      ),
    );
    final note = _notes
        .where((item) => _noteBodyControllers[item.id] == controller)
        .firstOrNull;
    if (note != null) _updateNote(note, body: text);
  }

  Widget _dateControl(
    String label,
    DateTime? date,
    IconData icon,
    VoidCallback onPressed,
  ) => TextButton.icon(
    onPressed: onPressed,
    icon: Icon(icon, size: 15),
    label: Text('$label · ${date == null ? 'Set date' : _formatDate(date)}'),
    style: TextButton.styleFrom(
      foregroundColor: _green,
      textStyle: const TextStyle(fontSize: 11),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
  );

  String _formatDate(DateTime date) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }
}
