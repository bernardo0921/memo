import '../../../core/ai/local_ai_engine.dart';
import '../../diary/data/diary_repository.dart';
import '../../diary/domain/diary_record.dart';
import 'memory_retriever.dart';
import 'prompt_builder.dart';

class AssistantReply {
  const AssistantReply({required this.text, required this.sources});

  final String text;
  final List<DiarySource> sources;
}

class AiAssistantService {
  AiAssistantService({
    required DiaryRepository repository,
    required this._engine,
    MemoryRetriever? retriever,
    this._promptBuilder = const PromptBuilder(),
  }) : _retriever = retriever ?? MemoryRetriever(repository: repository);

  final LocalAiEngine _engine;
  final MemoryRetriever _retriever;
  final PromptBuilder _promptBuilder;

  Future<void> initialize() => _engine.initialize();
  void cancel() => _engine.cancel();

  Future<AssistantReply> ask({
    required String question,
    required List<AssistantMessage> conversation,
    DateTime? now,
  }) async {
    final localNow = now ?? DateTime.now();
    final retrieval = await _retriever.retrieve(question, localNow);
    if (retrieval.requestsLatestRecordedDate) {
      if (retrieval.memories.isEmpty) {
        return const AssistantReply(
          text: 'I couldn’t find any journal entries to check yet.',
          sources: [],
        );
      }
      final latest = retrieval.memories.first;
      final recordedAt = latest.record.recordedAt!;
      return AssistantReply(
        text:
            'Your most recently recorded journal entry is dated ${_formatDate(recordedAt)}. [${latest.reference}]',
        sources: [latest.toSource()],
      );
    }

    if (retrieval.memories.isEmpty) {
      final range = retrieval.dateRange;
      final missing = range == null
          ? 'I couldn’t find diary entries or personal memories that contain '
                'enough information to answer that.'
          : 'I couldn’t find any diary entries dated ${range.description}. '
                'Your journal may not contain enough information to answer that.';
      return AssistantReply(text: missing, sources: const []);
    }

    final answer = await _engine.generate(
      _promptBuilder.build(
        retrieval: retrieval,
        localNow: localNow,
        conversation: conversation,
      ),
    );
    final allowedReferences = retrieval.memories
        .map((memory) => memory.reference)
        .toSet();
    final citedReferences = RegExp(r'\[(S\d+)\]')
        .allMatches(answer)
        .map((match) => match.group(1)!)
        .toSet();
    if (citedReferences.isEmpty ||
        !allowedReferences.containsAll(citedReferences)) {
      return AssistantReply(
        text: retrieval.usedFallback
            ? 'I couldn’t find enough supporting detail in the recent entries I checked. Try mentioning a person, place, or activity, or review the entries below.'
            : 'The local model did not provide verifiable diary references, so I can’t present its response as a confirmed answer. Please review the matching entries below.',
        sources: retrieval.sources,
      );
    }

    return AssistantReply(
      text: answer,
      sources: retrieval.memories
          .where((memory) => citedReferences.contains(memory.reference))
          .map((memory) => memory.toSource())
          .toList(),
    );
  }

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<void> dispose() => _engine.dispose();
}
