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
}
