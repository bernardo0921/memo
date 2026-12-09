import 'package:flutter_test/flutter_test.dart';
import 'package:memo/core/ai/local_ai_engine.dart';
import 'package:memo/features/ai_assistant/domain/ai_assistant_service.dart';
import 'package:memo/features/ai_assistant/domain/memory_retriever.dart';
import 'package:memo/features/diary/data/diary_repository.dart';
import 'package:memo/features/diary/domain/diary_record.dart';

void main() {
  test(
    'answers the most recent recorded-date question with its source',
    () async {
      final repository = _InMemoryRepository([
        DiaryRecord(
          id: 'older',
          type: DiaryRecordType.entry,
          title: 'Plans',
          text: 'Notes from earlier.',
          occasionDate: null,
          recordedAt: DateTime(2026, 12, 2),
        ),
        DiaryRecord(
          id: 'latest',
          type: DiaryRecordType.entry,
          title: 'Dinner',
          text: 'Cooked dinner after a walk.',
          occasionDate: DateTime(2026, 12, 6),
          recordedAt: DateTime(2026, 12, 7),
        ),
      ]);
      final service = AiAssistantService(
        repository: repository,
        engine: _UnusedAiEngine(),
        retriever: MemoryRetriever(repository: repository),
      );

      final reply = await service.ask(
        question: 'Can you remind me on the last day I recorded a journal?',
        conversation: const [],
        now: DateTime(2026, 12, 7),
      );

      expect(reply.text, contains('2026-12-07'));
      expect(reply.sources.single.id, 'latest');
    },
  );

  test('does not present an uncited fallback answer as fact', () async {
    final repository = _InMemoryRepository([
      DiaryRecord(
        id: 'errand',
        type: DiaryRecordType.entry,
        title: 'A quick trip',
        text: 'Visited the bank before lunch.',
        occasionDate: DateTime(2026, 12, 6),
        recordedAt: DateTime(2026, 12, 7),
      ),
    ]);
    final service = AiAssistantService(
      repository: repository,
      engine: _FixedAnswerAiEngine('You went to the bank.'),
      retriever: MemoryRetriever(repository: repository),
    );

    final reply = await service.ask(
      question: 'Could you jog my memory about that outing?',
      conversation: const [],
      now: DateTime(2026, 12, 7),
    );

    expect(reply.text, contains('couldn’t find enough supporting detail'));
    expect(reply.text, isNot(contains('You went to the bank.')));
    expect(reply.sources.single.id, 'errand');
  });

  test(
    'allows clearly labeled general knowledge without diary records',
    () async {
      final service = AiAssistantService(
        repository: _InMemoryRepository(const []),
        engine: _FixedAnswerAiEngine('Rainbows form when light is refracted.'),
        retriever: MemoryRetriever(repository: _InMemoryRepository(const [])),
      );

      final reply = await service.ask(
        question: 'Explain how rainbows form.',
        conversation: const [],
        now: DateTime(2026, 12, 7),
      );

      expect(
        reply.text,
        startsWith('General knowledge (not verified by your diary):'),
      );
      expect(reply.text, contains('Rainbows form'));
      expect(reply.sources, isEmpty);
    },
  );

  test(
    'refuses unsupported personal facts without calling the model',
    () async {
      final repository = _InMemoryRepository(const []);
      final service = AiAssistantService(
        repository: repository,
        engine: _UnusedAiEngine(),
        retriever: MemoryRetriever(repository: repository),
      );

      final reply = await service.ask(
        question: 'Who did I meet yesterday?',
        conversation: const [],
        now: DateTime(2026, 12, 7),
      );

      expect(reply.text, contains('enough information'));
      expect(reply.sources, isEmpty);
    },
  );

  test(
    'summarises my day using system date comparison and backdated occasion dates',
    () async {
      final capturingEngine = _CapturingAiEngine(
        'You had a productive day with a sprint update and a run.',
      );
      final repository = _InMemoryRepository([
        DiaryRecord(
          id: 'today-note',
          type: DiaryRecordType.entry,
          title: 'Daily work',
          text: 'Finished the Windows build fix.',
          occasionDate: DateTime(2026, 12, 8),
          recordedAt: DateTime(2026, 12, 8, 21, 30),
        ),
        DiaryRecord(
          id: 'earlier-note',
          type: DiaryRecordType.entry,
          title: 'Weekend trip',
          text: 'Visited the coast.',
          occasionDate: DateTime(2026, 12, 5),
          recordedAt: DateTime(2026, 12, 8, 20, 0),
        ),
      ]);
      final service = AiAssistantService(
        repository: repository,
        engine: capturingEngine,
        retriever: MemoryRetriever(repository: repository),
      );

      final reply = await service.ask(
        question: 'Summarise my day',
        conversation: const [],
        now: DateTime(2026, 12, 8, 22, 42),
      );

      expect(reply.text, contains('productive day'));
      expect(reply.sources.single.id, 'today-note');
      expect(
        capturingEngine.lastPrompt,
        contains('System local date and time: Tuesday, 2026-12-08 22:42'),
      );
      expect(
        capturingEngine.lastPrompt,
        contains('Occasion: Tue 2026-12-08 (today)'),
      );
      expect(capturingEngine.lastPrompt, isNot(contains('Weekend trip')));
    },
  );

  test(
    'explains when today only has entries backdated to a different occasion date',
    () async {
      final repository = _InMemoryRepository([
        DiaryRecord(
          id: 'backdated',
          type: DiaryRecordType.entry,
          title: 'Saturday outing',
          text: 'Went hiking.',
          occasionDate: DateTime(2026, 12, 5),
          recordedAt: DateTime(2026, 12, 8, 11, 0),
        ),
      ]);
      final service = AiAssistantService(
        repository: repository,
        engine: _UnusedAiEngine(),
        retriever: MemoryRetriever(repository: repository),
      );

      final reply = await service.ask(
        question: 'Summarise my day',
        conversation: const [],
        now: DateTime(2026, 12, 8, 22, 42),
      );

      expect(reply.text, contains('2026-12-05'));
      expect(reply.sources, isEmpty);
    },
  );

  test('answers system date and time questions directly', () async {
    final service = AiAssistantService(
      repository: _InMemoryRepository(const []),
      engine: _UnusedAiEngine(),
      retriever: MemoryRetriever(repository: _InMemoryRepository(const [])),
    );

    final reply = await service.ask(
      question: "What is today's date?",
      conversation: const [],
      now: DateTime(2026, 12, 8, 22, 42),
    );

    expect(reply.text, contains('Tuesday, 2026-12-08 at 22:42'));
  });
}

class _InMemoryRepository extends DiaryRepository {
  _InMemoryRepository(this.records);

  final List<DiaryRecord> records;

  @override
  Future<List<DiaryRecord>> loadRecords() async => records;
}

class _UnusedAiEngine extends LocalAiEngine {
  @override
  Future<String> generate(String prompt) => Future.error(
    StateError('The model should not be called for this query.'),
  );
}

class _FixedAnswerAiEngine extends LocalAiEngine {
  _FixedAnswerAiEngine(this.answer);

  final String answer;

  @override
  Future<String> generate(String prompt) async => answer;
}

class _CapturingAiEngine extends LocalAiEngine {
  _CapturingAiEngine(this.answer);

  final String answer;
  String? lastPrompt;

  @override
  Future<String> generate(String prompt) async {
    lastPrompt = prompt;
    return answer;
  }
}
