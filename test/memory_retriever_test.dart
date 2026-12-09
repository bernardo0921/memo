import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:memo/features/ai_assistant/domain/memory_retriever.dart';
import 'package:memo/features/diary/data/diary_repository.dart';
import 'package:memo/features/diary/domain/diary_record.dart';

void main() {
  late Directory storageDirectory;
  late DiaryRepository repository;

  setUp(() async {
    storageDirectory = await Directory.systemTemp.createTemp('memo-retriever-');
    repository = DiaryRepository(storageDirectory: storageDirectory);
    await repository.createVault('test-password-123');
  });

  tearDown(() async {
    if (await storageDirectory.exists()) {
      await storageDirectory.delete(recursive: true);
    }
  });

  test(
    'retrieves matching records only from the resolved date range',
    () async {
      await repository.saveWorkspace(
        notes: [
          JournalNote(
            id: 'monday-meeting',
            title: 'Planning',
            body: 'Met Alex to discuss the project draft.',
            occasionDate: DateTime(2026, 11, 30, 10),
            recordedAt: DateTime(2026, 12, 2),
            updatedAt: DateTime(2026, 12, 2),
          ),
          JournalNote(
            id: 'other-monday',
            title: 'Another meeting',
            body: 'Met Robin about the launch.',
            occasionDate: DateTime(2026, 12, 7, 10),
            recordedAt: DateTime(2026, 12, 7, 10),
            updatedAt: DateTime(2026, 12, 7, 10),
          ),
          JournalNote(
            id: 'unrelated',
            title: 'Groceries',
            body: 'Bought apples and bread.',
            occasionDate: DateTime(2026, 11, 30, 14),
            recordedAt: DateTime(2026, 11, 30, 14),
            updatedAt: DateTime(2026, 11, 30, 14),
          ),
        ],
        memories: const [],
      );

      final result = await MemoryRetriever(repository: repository)
          .retrieve('Who did I meet last Monday?', DateTime(2026, 12, 7, 15));

      expect(result.memories, hasLength(1));
      expect(result.memories.single.record.id, 'monday-meeting');
      expect(result.sources.single.id, 'monday-meeting');
    },
  );

  test(
    'uses recent candidates when wording has no exact keyword match',
    () async {
      await repository.saveWorkspace(
        notes: [
          JournalNote(
            id: 'bank',
            title: 'Errands',
            body: 'Visited the bank after work.',
            occasionDate: DateTime(2026, 12, 1),
            recordedAt: DateTime(2026, 12, 1),
            updatedAt: DateTime(2026, 12, 1),
          ),
        ],
        memories: const [],
      );

      final result = await MemoryRetriever(repository: repository)
          .retrieve('What did I discuss with Alex?', DateTime(2026, 12, 7));

      expect(result.memories, hasLength(1));
      expect(result.memories.single.record.id, 'bank');
      expect(result.usedFallback, isTrue);
    },
  );

  test(
    'finds the latest journal date without matching entry keywords',
    () async {
      await repository.saveWorkspace(
        notes: [
          JournalNote(
            id: 'older-entry',
            title: 'Plans',
            body: 'A few notes about the week.',
            occasionDate: null,
            recordedAt: DateTime(2026, 12, 2),
            updatedAt: DateTime(2026, 12, 2),
          ),
          JournalNote(
            id: 'latest-entry',
            title: 'A small update',
            body: 'Went for a walk and cooked dinner.',
            occasionDate: DateTime(2026, 12, 6),
            recordedAt: DateTime(2026, 12, 7),
            updatedAt: DateTime(2026, 12, 7),
          ),
        ],
        memories: const [],
      );

      final result = await MemoryRetriever(repository: repository).retrieve(
        'Can you remind me on the last day I recorded a journal?',
        DateTime(2026, 12, 7),
      );

      expect(result.requestsLatestRecordedDate, isTrue);
      expect(result.memories.single.record.id, 'latest-entry');
    },
  );

  test(
    'uses the recorded date only when the question asks when it was written',
    () async {
      await repository.saveWorkspace(
        notes: [
          JournalNote(
            id: 'backfilled-entry',
            title: 'Write update about Alex',
            body: 'I wrote about Alex and the project meeting.',
            occasionDate: DateTime(2026, 11, 30),
            recordedAt: DateTime(2026, 12, 2),
            updatedAt: DateTime(2026, 12, 7),
          ),
        ],
        memories: const [],
      );

      final retriever = MemoryRetriever(repository: repository);
      final recorded = await retriever.retrieve(
        'What did I write last Wednesday?',
        DateTime(2026, 12, 7),
      );
      final occasion = await retriever.retrieve(
        'What happened last Wednesday with Alex?',
        DateTime(2026, 12, 7),
      );

      expect(recorded.memories.single.record.id, 'backfilled-entry');
      expect(recorded.dateBasis, DiaryDateBasis.recorded);
      expect(occasion.memories, isEmpty);
      expect(occasion.dateBasis, DiaryDateBasis.occasion);
    },
  );

  test(
    'matches people by nickname and brings in linked journal entries',
    () async {
      final person = Person(
        id: 'alex',
        name: 'Alex Morgan',
        nicknames: ['AJ'],
        emails: ['alex@example.test'],
      );
      await repository.saveWorkspace(
        notes: [
          JournalNote(
            id: 'project-talk',
            title: 'Project update',
            body: 'We talked about the launch schedule.',
            occasionDate: DateTime(2026, 12, 3),
            recordedAt: DateTime(2026, 12, 3),
            updatedAt: DateTime(2026, 12, 3),
            personIds: ['alex'],
          ),
        ],
        memories: const [],
        people: [person],
      );

      final result = await MemoryRetriever(repository: repository)
          .retrieve('What did I talk about with AJ?', DateTime(2026, 12, 7));

      expect(
        result.memories.map((item) => item.record.id),
        containsAll(['project-talk', 'alex']),
      );
    },
  );

  test(
    'does not send unrelated recent records for general questions',
    () async {
      await repository.saveWorkspace(
        notes: [
          JournalNote(
            id: 'diary-note',
            title: 'Weekend errands',
            body: 'I visited the bank and bought groceries.',
            occasionDate: DateTime(2026, 12, 6),
            recordedAt: DateTime(2026, 12, 6),
            updatedAt: DateTime(2026, 12, 6),
          ),
        ],
        memories: const [],
      );

      final result = await MemoryRetriever(repository: repository)
          .retrieve('Explain how rainbows form.', DateTime(2026, 12, 7));

      expect(result.memories, isEmpty);
      expect(result.usedFallback, isFalse);
    },
  );

  test(
    'summarises today using occasionDate and excludes entries set to another day',
    () async {
      await repository.saveWorkspace(
        notes: [
          JournalNote(
            id: 'today-morning',
            title: 'Morning standup',
            body: 'Shared the sprint update.',
            occasionDate: DateTime(2026, 12, 8, 9, 30),
            recordedAt: DateTime(2026, 12, 8, 9, 35),
            updatedAt: DateTime(2026, 12, 8, 9, 35),
          ),
          JournalNote(
            id: 'today-evening',
            title: 'Gym',
            body: 'Ran 5 km after work.',
            occasionDate: DateTime(2026, 12, 8, 18, 0),
            recordedAt: DateTime(2026, 12, 8, 19, 0),
            updatedAt: DateTime(2026, 12, 8, 19, 0),
          ),
          JournalNote(
            id: 'backdated-today',
            title: 'Saturday hike',
            body: 'Hiked up the hill.',
            occasionDate: DateTime(2026, 12, 5),
            recordedAt: DateTime(2026, 12, 8, 10, 0),
            updatedAt: DateTime(2026, 12, 8, 10, 0),
          ),
        ],
        memories: const [],
      );

      final result = await MemoryRetriever(
        repository: repository,
      ).retrieve('Summarise my day', DateTime(2026, 12, 8, 22, 0));

      expect(result.usedFallback, isFalse);
      expect(result.memories.map((m) => m.record.id), [
        'today-morning',
        'today-evening',
      ]);
      expect(result.mismatchedOccasionDates, [DateTime(2026, 12, 5)]);
    },
  );

  test(
    'carries forward date context for follow-up questions in conversation',
    () async {
      await repository.saveWorkspace(
        notes: [
          JournalNote(
            id: 'dec-5',
            title: 'Dinner with Sam',
            body: 'Went to a ramen shop with Sam.',
            occasionDate: DateTime(2026, 12, 5),
            recordedAt: DateTime(2026, 12, 8),
            updatedAt: DateTime(2026, 12, 8),
          ),
        ],
        memories: const [],
      );

      final result = await MemoryRetriever(repository: repository).retrieve(
        'Tell me more about it',
        DateTime(2026, 12, 8, 22, 0),
        conversation: const [
          AssistantMessage(text: 'What happened on Dec 5?', fromUser: true),
        ],
      );

      expect(result.memories.map((m) => m.record.id), ['dec-5']);
    },
  );
}
