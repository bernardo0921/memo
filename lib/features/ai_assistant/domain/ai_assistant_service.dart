import '../../../core/ai/local_ai_engine.dart';
import '../../diary/data/diary_repository.dart';
import '../../diary/domain/diary_record.dart';
import 'memory_retriever.dart';
import 'intent_classifier.dart';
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
    this._intentClassifier = const IntentClassifier(),
    this._promptBuilder = const PromptBuilder(),
  }) : _retriever = retriever ?? MemoryRetriever(repository: repository);

  final LocalAiEngine _engine;
  final MemoryRetriever _retriever;
  final IntentClassifier _intentClassifier;
  final PromptBuilder _promptBuilder;

  Future<void> initialize() => _engine.initialize();
  void cancel() => _engine.cancel();

  Future<AssistantReply> ask({
    required String question,
    required List<AssistantMessage> conversation,
    DateTime? now,
  }) async {
    final localNow = now ?? DateTime.now();
    final intent = _intentClassifier.classify(question);

    if (intent == AssistantIntent.greeting) {
      return const AssistantReply(
        text: 'Hi! I can help you look through your journal or talk something through.',
        sources: [],
      );
    }
    if (intent == AssistantIntent.deviceDateTime) {
      return AssistantReply(
        text:
            'It is currently ${_formatDateTime(localNow)} (local system time).',
        sources: const [],
      );
    }

    final retrieval = intent == AssistantIntent.journalLookup
        ? await _retriever.retrieve(
            question,
            localNow,
            conversation: conversation,
          )
        : RetrievalResult(
            question: question,
            dateRange: null,
            dateBasis: DiaryDateBasis.occasion,
            memories: const [],
          );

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

    if (_asksForSystemDateTime(question) && retrieval.memories.isEmpty) {
      return AssistantReply(
        text:
            'It is currently ${_formatDateTime(localNow)} (local system time).',
        sources: const [],
      );
    }

    final referencesCurrentConversation = _asksAboutCurrentConversation(
      question,
    );
    final requiresPersonalEvidence =
        intent == AssistantIntent.journalLookup ||
        _requiresPersonalEvidence(
          question,
          retrieval,
          referencesCurrentConversation,
        );

    if (retrieval.memories.isEmpty && requiresPersonalEvidence) {
      final range = retrieval.dateRange;
      if (range == null) {
        return const AssistantReply(
          text: 'I couldn’t find saved information that is enough to answer that personal question.',
          sources: [],
        );
      }
      if (retrieval.mismatchedOccasionDates.isNotEmpty) {
        final uniqueDates =
            retrieval.mismatchedOccasionDates.map(_formatDate).toSet().toList()
              ..sort();
        final count = retrieval.mismatchedOccasionDates.length;
        return AssistantReply(
          text:
              'I couldn’t find enough information dated ${range.description} (${_formatDate(range.startInclusive)}) by occasion date. '
              'You did record $count ${count == 1 ? 'entry' : 'entries'} on that day for a different occasion date (${uniqueDates.join(', ')}).',
          sources: const [],
        );
      }
      return AssistantReply(
        text:
            'I couldn’t find any diary entries dated ${range.description}. '
            'Your journal may not contain enough information to answer that.',
        sources: const [],
      );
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
        final isGroundedDateSummary =
            !retrieval.usedFallback &&
            retrieval.dateRanges.isNotEmpty &&
            retrieval.isSummaryQuery &&
            retrieval.memories.isNotEmpty;
        if (isGroundedDateSummary) {
          return AssistantReply(
            text: answer.trim(),
            sources: retrieval.sources,
          );
        }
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
    if ((retrieval.dateRange != null || retrieval.dateRanges.isNotEmpty) &&
        RegExp(
          r'\b(meet|met|meeting|discuss|discussed|visit|visited|work|worked|attend|attended|activity|activities|appointment|happen|happened|do|did|done|summari[sz]e|summary|recap|overview|review|compare|was|were)\b',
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
      r'\b(what|who|where|when|which|how|did|have|am|was|were|tell me|describe|summari[sz]e|recap)\b',
    ).hasMatch(normalized);
    final requestsAdviceOrGeneralHelp = RegExp(
      r'\b(should|could|recommend|advice|suggest|how to|explain|help me)\b',
    ).hasMatch(normalized);
    return hasFirstPerson && asksForFact && !requestsAdviceOrGeneralHelp;
  }

  bool _asksForSystemDateTime(String question) => RegExp(
    r"\b(?:what(?:'?s| is)\s+(?:today'?s\s+date|the\s+date|the\s+time|today)|what\s+day\s+is\s+(?:it|today)|current\s+(?:date|time))\b",
  ).hasMatch(question.toLowerCase());

  bool _asksAboutCurrentConversation(String question) => RegExp(
    r'\b(this chat|this conversation|our chat|our conversation|just said|just discussed|what did we talk about)\b',
  ).hasMatch(question.toLowerCase());

  String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  String _formatDateTime(DateTime value) {
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final time =
        '${value.hour.toString().padLeft(2, '0')}:'
        '${value.minute.toString().padLeft(2, '0')}';
    return '${weekdays[value.weekday - 1]}, ${_formatDate(value)} at $time';
  }

  Future<void> dispose() => _engine.dispose();
}
