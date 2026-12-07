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

    final referencesCurrentConversation = _asksAboutCurrentConversation(
      question,
    );
    final requiresPersonalEvidence = _requiresPersonalEvidence(
      question,
      retrieval,
      referencesCurrentConversation,
    );
    if (retrieval.memories.isEmpty && requiresPersonalEvidence) {
      final range = retrieval.dateRange;
      final missing = range == null
          ? 'I couldn’t find saved information that is enough to answer that personal question.'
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
    if (citedReferences.isNotEmpty &&
        !allowedReferences.containsAll(citedReferences)) {
      return AssistantReply(
        text: retrieval.usedFallback
            ? 'I couldn’t find enough supporting detail in the recent entries I checked. Try mentioning a person, place, or activity, or review the entries below.'
            : 'The local model did not provide verifiable diary references, so I can’t present its response as a confirmed answer. Please review the matching entries below.',
        sources: retrieval.sources,
      );
    }

    if (citedReferences.isEmpty) {
      if (requiresPersonalEvidence) {
        return AssistantReply(
          text: retrieval.usedFallback
              ? 'I couldn’t find enough supporting detail in the recent entries I checked. Try mentioning a person, place, or activity, or review the entries below.'
              : 'The local model did not provide verifiable sources, so I can’t present personal details as confirmed. Please review the matching records below.',
          sources: retrieval.sources,
        );
      }
      if (referencesCurrentConversation) {
        return AssistantReply(
          text:
              'From this conversation (not saved in your diary):\n${answer.trim()}',
          sources: const [],
        );
      }
      final generalAnswer =
          answer.trim().startsWith(
            'General knowledge (not verified by your diary):',
          )
          ? answer.trim()
          : 'General knowledge (not verified by your diary):\n${answer.trim()}';
      return AssistantReply(text: generalAnswer, sources: const []);
    }

    return AssistantReply(
      text: answer,
      sources: retrieval.memories
          .where((memory) => citedReferences.contains(memory.reference))
          .map((memory) => memory.toSource())
          .toList(),
    );
  }

  bool _requiresPersonalEvidence(
    String question,
    RetrievalResult retrieval,
    bool referencesCurrentConversation,
  ) {
    if (referencesCurrentConversation) return false;
    final normalized = question.toLowerCase();
    if (retrieval.dateRange != null &&
        RegExp(
          r'\b(meet|meeting|discuss|visit|work|attend|activity|appointment|happen|do)\b',
        ).hasMatch(normalized)) {
      return true;
    }
    final explicitlyAboutSavedHistory = RegExp(
      r'\b(journal|diary|entry|entries|memory|memories|recorded|remember|last time|yesterday|last week|recently|who did i|what did i|when did i|where did i)\b',
    ).hasMatch(normalized);
    if (explicitlyAboutSavedHistory) return true;

    final asksForContactOrRelationship = RegExp(
      r'\b(email address|email|nickname|nicknames|relationship|my friend|my colleague|my manager)\b',
    ).hasMatch(normalized);
    if (asksForContactOrRelationship) return true;

    final hasFirstPerson = RegExp(r'\b(i|me|my|mine|we|us|our|ours)\b')
        .hasMatch(normalized);
    final asksForFact = RegExp(
      r'\b(what|who|where|when|which|how many|how often|did|have|am|was|were|tell me|describe|summari[sz]e)\b',
    ).hasMatch(normalized);
    final requestsAdviceOrGeneralHelp = RegExp(
      r'\b(should|could|recommend|advice|suggest|how to|explain|help me)\b',
    ).hasMatch(normalized);
    return hasFirstPerson && asksForFact && !requestsAdviceOrGeneralHelp;
  }

  bool _asksAboutCurrentConversation(String question) => RegExp(
    r'\b(this chat|this conversation|our chat|our conversation|just said|just discussed|what did we talk about)\b',
  ).hasMatch(question.toLowerCase());

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<void> dispose() => _engine.dispose();
}
