import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memo/core/security/vault_cipher.dart';
import 'package:memo/features/diary/data/diary_repository.dart';
import 'package:memo/features/diary/domain/diary_record.dart';

void main() {
  late Directory storageDirectory;
  late DiaryRepository repository;

  setUp(() async {
    storageDirectory = await Directory.systemTemp.createTemp('memo-vault-');
    repository = DiaryRepository(storageDirectory: storageDirectory);
  });

  tearDown(() async {
    repository.lock();
    if (await storageDirectory.exists()) {
      await storageDirectory.delete(recursive: true);
    }
  });

  test('encrypts journal data and rejects an incorrect password', () async {
    await repository.createVault('correct-horse-battery');
    await repository.saveWorkspace(
      notes: [
        JournalNote(
          id: 'secret-entry',
          title: 'Private title',
          body: 'A private diary detail.',
          occasionDate: DateTime(2026, 12, 4),
          recordedAt: DateTime(2026, 12, 7),
          updatedAt: DateTime(2026, 12, 7),
        ),
      ],
      memories: const [],
    );
    repository.lock();

    final file = File(
      '${storageDirectory.path}${Platform.pathSeparator}journal.json',
    );
    final encryptedBytes = await file.readAsBytes();
    expect(utf8.decode(encryptedBytes), isNot(contains('Private title')));
    expect(await repository.inspectVault(), DiaryVaultFileState.encrypted);
    await expectLater(
      repository.unlock('incorrect-password'),
      throwsA(isA<IncorrectVaultPassword>()),
    );

    await repository.unlock('correct-horse-battery');
    final workspace = await repository.loadWorkspace();
    expect(workspace.notes.single.title, 'Private title');
    expect(workspace.notes.single.occasionDate, DateTime(2026, 12, 4));
    expect(workspace.notes.single.recordedAt, DateTime(2026, 12, 7));
  });

  test('persists people links, profile, and encrypted chat threads', () async {
    await repository.createVault('correct-horse-battery');
    final person = Person(
      id: 'alex',
      name: 'Alex Morgan',
      nicknames: ['AJ'],
      emails: ['alex@example.test'],
      details: 'Project collaborator.',
    );
    final source = DiarySource(
      id: 'entry-1',
      type: DiaryRecordType.entry,
      title: 'Coffee',
      occasionDate: DateTime(2026, 12, 4),
      recordedAt: DateTime(2026, 12, 4),
      excerpt: 'Met Alex for coffee.',
    );
    await repository.saveWorkspace(
      notes: [
        JournalNote(
          id: 'entry-1',
          title: 'Coffee',
          body: 'Met Alex for coffee.',
          occasionDate: DateTime(2026, 12, 4),
          recordedAt: DateTime(2026, 12, 4),
          updatedAt: DateTime(2026, 12, 4),
          personIds: ['alex'],
        ),
      ],
      memories: const [],
      aboutMe: 'I prefer concise summaries.',
      people: [person],
      threads: [
        ChatThread(
          id: 'thread-1',
          title: 'Alex',
          createdAt: DateTime(2026, 12, 4),
          updatedAt: DateTime(2026, 12, 4),
          isTitleCustom: true,
          messages: [
            AssistantMessage(
              text: 'You met Alex for coffee. [S1]',
              fromUser: false,
              sources: [source],
            ),
          ],
        ),
      ],
    );

    final workspace = await repository.loadWorkspace();
    expect(workspace.aboutMe, 'I prefer concise summaries.');
    expect(workspace.people.single.emails, ['alex@example.test']);
    expect(workspace.notes.single.personIds, ['alex']);
    expect(
      workspace.threads.single.messages.single.sources.single.id,
      'entry-1',
    );
    expect(workspace.threads.single.isTitleCustom, isTrue);
    final records = await repository.loadRecords();
    expect(
      records
          .firstWhere((record) => record.id == 'entry-1')
          .linkedPeople
          .single
          .name,
      'Alex Morgan',
    );
    expect(records.firstWhere((record) => record.id == 'alex').aliases, [
      'AJ',
      'alex@example.test',
    ]);
  });

  test(
    'encrypts an existing plaintext journal without losing its dates',
    () async {
      final file = File(
        '${storageDirectory.path}${Platform.pathSeparator}journal.json',
      );
      await file.writeAsString(
        jsonEncode({
          'notes': [
            {
              'id': 'legacy',
              'title': 'Older entry',
              'body': 'Remembered event.',
              'createdAt': '2026-12-04T10:00:00.000',
              'updatedAt': '2026-12-06T15:00:00.000',
            },
          ],
          'memories': [],
        }),
      );

      expect(
        await repository.inspectVault(),
        DiaryVaultFileState.legacyPlaintext,
      );
      await repository.createVault('migrate-this-journal-123');

      final encryptedText = await file.readAsString();
      expect(encryptedText, isNot(contains('Older entry')));
      final note = (await repository.loadWorkspace()).notes.single;
      expect(note.occasionDate, isNull);
      expect(note.recordedAt, DateTime(2026, 12, 4, 10));
      expect(note.updatedAt, DateTime(2026, 12, 6, 15));
    },
  );
}
