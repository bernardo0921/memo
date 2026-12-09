import '../../../core/ai/ai_config.dart';
import '../../diary/data/diary_repository.dart';
import '../../diary/domain/diary_record.dart';
import 'date_resolver.dart';

class RetrievedMemory {
  const RetrievedMemory({required this.reference, required this.record});

  final String reference;
  final DiaryRecord record;

  DiarySource toSource() => DiarySource(
    id: record.id,
    type: record.type,
    title: record.title.trim().isEmpty ? 'Untitled entry' : record.title,
    occasionDate: record.occasionDate,
    recordedAt: record.recordedAt,
    excerpt: record.text,
  );
}

class RetrievalResult {
  const RetrievalResult({
    required this.question,
    required this.dateRange,
    required this.dateBasis,
    required this.memories,
    this.dateRanges = const [],
    this.mismatchedOccasionDates = const [],
    this.usedFallback = false,
    this.requestsLatestRecordedDate = false,
    this.isSummaryQuery = false,
  });

  final String question;
  final DateRange? dateRange;
  final List<DateRange> dateRanges;
  final DiaryDateBasis dateBasis;
  final List<RetrievedMemory> memories;
  final List<DateTime> mismatchedOccasionDates;
  final bool usedFallback;
  final bool requestsLatestRecordedDate;
  final bool isSummaryQuery;

  List<DiarySource> get sources =>
      memories.map((item) => item.toSource()).toList();
}

class MemoryRetriever {
  MemoryRetriever({
    required this._repository,
    this._dateResolver = const DateResolver(),
  });

  final DiaryRepository _repository;
  final DateResolver _dateResolver;

  Future<RetrievalResult> retrieve(
    String question,
    DateTime localNow, {
    List<AssistantMessage> conversation = const [],
  }) async {
    var dateRanges = _dateResolver.resolveAll(question, localNow);
    var dateRange = _dateResolver.resolve(question, localNow);
    final dateBasis = _usesRecordedDate(question)
        ? DiaryDateBasis.recorded
        : DiaryDateBasis.occasion;
    final isSummaryQuery = _isSummaryQuestion(question);

    var terms = _searchTerms(question, stripDateWords: dateRanges.isNotEmpty);
    if (dateBasis == DiaryDateBasis.recorded) {
      terms.removeAll(_recordedDateTerms.map(_normalize));
    }

    final records = await _repository.loadRecords();
    final requestsLatestRecordedDate =
        dateRange == null && _asksLatestRecordedDate(question);
    if (requestsLatestRecordedDate) {
      final entries =
          records
              .where((record) => record.type == DiaryRecordType.entry)
              .toList()
            ..sort(
              (left, right) => (right.recordedAt ?? DateTime(1)).compareTo(
                left.recordedAt ?? DateTime(1),
              ),
            );
      final latest = entries.take(1).toList();
      return RetrievalResult(
        question: question,
        dateRange: null,
        dateBasis: DiaryDateBasis.recorded,
        requestsLatestRecordedDate: true,
        memories: [
          for (var index = 0; index < latest.length; index++)
            RetrievedMemory(reference: 'S${index + 1}', record: latest[index]),
        ],
      );
    }

    // Carry forward topic/date context for short follow-up questions in chat.
    if (dateRanges.isEmpty &&
        terms.isEmpty &&
        !_mentionsAnyPerson(question, records) &&
        _looksLikeFollowUp(question) &&
        conversation.isNotEmpty) {
      final priorUser = conversation.reversed
          .where((msg) => msg.fromUser && msg.text.trim().isNotEmpty)
          .take(2);
      for (final previous in priorUser) {
        final prevRanges = _dateResolver.resolveAll(previous.text, localNow);
        final prevTerms = _searchTerms(
          previous.text,
          stripDateWords: prevRanges.isNotEmpty,
        );
        if (prevRanges.isNotEmpty ||
            prevTerms.isNotEmpty ||
            _mentionsAnyPerson(previous.text, records)) {
          dateRanges = prevRanges;
          dateRange = _dateResolver.resolve(previous.text, localNow);
          terms = prevTerms;
          break;
        }
      }
    }

    final scored = <({DiaryRecord record, int score})>[];
    final dateCandidates = <DiaryRecord>[];
    final mismatchedOccasionDates = <DateTime>[];

    for (final record in records) {
      final recordDate = dateBasis == DiaryDateBasis.recorded
          ? record.recordedAt
          : record.occasionDate;

      if (record.type == DiaryRecordType.entry && dateRanges.isNotEmpty) {
        final inRange =
            recordDate != null &&
            dateRanges.any((range) => range.contains(recordDate));
        if (!inRange) {
          if (dateBasis == DiaryDateBasis.occasion &&
              record.recordedAt != null &&
              dateRanges.any((range) => range.contains(record.recordedAt!)) &&
              record.occasionDate != null) {
            mismatchedOccasionDates.add(record.occasionDate!);
          }
          continue;
        }
        dateCandidates.add(record);
      }

      final score = _score(record, terms, question);
      if (score > 0) {
        scored.add((record: record, score: score));
      }
    }

    var usedFallback = false;
    final hasMatchingEntry = scored.any(
      (item) => item.record.type == DiaryRecordType.entry,
    );

    if (dateRanges.isNotEmpty) {
      if (terms.isEmpty && dateCandidates.isNotEmpty) {
        // Summary / open-ended date queries ("Summarise my day", "What happened yesterday?")
        // directly match every entry in the requested date range(s).
        final existingIds = scored.map((item) => item.record.sourceId).toSet();
        scored.addAll(
          dateCandidates
              .where((record) => !existingIds.contains(record.sourceId))
              .map((record) => (record: record, score: 10)),
        );
      } else if (!hasMatchingEntry && dateCandidates.isNotEmpty) {
        final existingIds = scored.map((item) => item.record.sourceId).toSet();
        scored.addAll(
          dateCandidates
              .where((record) => !existingIds.contains(record.sourceId))
              .map((record) => (record: record, score: 0)),
        );
        usedFallback = true;
      }
    } else if (scored.isEmpty &&
        records.isNotEmpty &&
        _shouldUseRecentFallback(question)) {
      final recent = records.toList()
        ..sort(
          (left, right) =>
              (right.occasionDate ?? right.recordedAt ?? DateTime(1)).compareTo(
                left.occasionDate ?? left.recordedAt ?? DateTime(1),
              ),
        );
      scored.addAll(recent.map((record) => (record: record, score: 0)));
      usedFallback = true;
    }

    scored.sort((left, right) {
      final scoreOrder = right.score.compareTo(left.score);
      if (scoreOrder != 0) return scoreOrder;
      final leftDate = dateBasis == DiaryDateBasis.recorded
          ? left.record.recordedAt
          : left.record.occasionDate;
      final rightDate = dateBasis == DiaryDateBasis.recorded
          ? right.record.recordedAt
          : right.record.occasionDate;
      if (isSummaryQuery && dateRanges.isNotEmpty) {
        return (leftDate ?? DateTime(1)).compareTo(rightDate ?? DateTime(1));
      }
      return (rightDate ?? DateTime(1)).compareTo(leftDate ?? DateTime(1));
    });

    final maxResults = (dateRanges.isNotEmpty && (terms.isEmpty || isSummaryQuery))
        ? AiConfig.maxSummaryRetrievedRecords
        : AiConfig.maxRetrievedRecords;
    final matches = scored.take(maxResults).toList();

    return RetrievalResult(
      question: question,
      dateRange: dateRange,
      dateRanges: dateRanges,
      dateBasis: dateBasis,
      mismatchedOccasionDates: mismatchedOccasionDates,
      usedFallback: usedFallback,
      isSummaryQuery: isSummaryQuery,
      memories: [
        for (var index = 0; index < matches.length; index++)
          RetrievedMemory(
            reference: 'S${index + 1}',
            record: matches[index].record,
          ),
      ],
    );
  }

  bool _usesRecordedDate(String question) => RegExp(
    r'\b(record|recorded|recording|wrote|write|written|logged|journaled|entered|created|added|saved)\b',
  ).hasMatch(question.toLowerCase());

  bool _isSummaryQuestion(String question) => RegExp(
    r'\b(summari[sz]e|summary|recap|overview|review|how was|what happened|what did i do|what have i done|catch me up|brief me|compare)\b',
  ).hasMatch(question.toLowerCase());

  bool _looksLikeFollowUp(String question) => RegExp(
    r'\b(more|detail|details|elaborate|explain that|who else|what else|why|that|those|them|it|there|tell me more)\b',
  ).hasMatch(question.toLowerCase());

  bool _mentionsAnyPerson(String question, List<DiaryRecord> records) {
    for (final record in records) {
      if (record.type == DiaryRecordType.person &&
          ([record.title, ...record.aliases].any((a) => _mentions(question, a)))) {
        return true;
      }
    }
    return false;
  }

  bool _asksLatestRecordedDate(String question) {
    final normalized = question.toLowerCase();
    final asksForLatest = RegExp(r'\b(last|latest|most recent)\b')
        .hasMatch(normalized);
    final asksForDate = RegExp(r'\b(when|day|date)\b|\bwhat day\b')
        .hasMatch(normalized);
    final mentionsEntry = RegExp(
      r'\b(diary|journal|entry|entries|note|memo|record|recorded|wrote|written)\b',
    ).hasMatch(normalized);
    return asksForLatest && asksForDate && mentionsEntry;
  }

  Set<String> _searchTerms(String question, {bool stripDateWords = false}) {
    final tokens = question.toLowerCase().split(RegExp(r'[^a-z0-9]+'));
    return {
      for (final token in tokens)
        if (token.length > 2 &&
            !_stopWords.contains(token) &&
            (!stripDateWords || !_dateWords.contains(token)))
          _normalize(token),
    };
  }

  int _score(DiaryRecord record, Set<String> terms, String question) {
    final titleTerms = _terms(record.title);
    final bodyTerms = _terms(record.text);
    var score = 0;
    for (final term in terms) {
      if (titleTerms.contains(term)) score += 4;
      if (bodyTerms.contains(term)) score += 2;
    }
    if (RegExp(
      r'\b(about me|myself|my profile|who am i|my preferences|my routine)\b',
      caseSensitive: false,
    ).hasMatch(question)) {
      if (record.type == DiaryRecordType.profile) score += 12;
      if (record.type == DiaryRecordType.memory) score += 4;
    }
    if (record.type == DiaryRecordType.person &&
        ([record.title, ...record.aliases].any((alias) => _mentions(question, alias)))) {
      score += 12;
    }
    for (final person in record.linkedPeople) {
      if ([
        person.name,
        ...person.nicknames,
      ].any((name) => _mentions(question, name))) {
        score += 8;
      }
    }
    return score;
  }

  bool _mentions(String question, String value) {
    final normalized = value.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    if (normalized.contains('@')) {
      return question.toLowerCase().contains(normalized);
    }

    return RegExp(
      '\\b${RegExp.escape(normalized)}\\b',
      caseSensitive: false,
    ).hasMatch(question);
  }

  bool _shouldUseRecentFallback(String question) {
    final normalized = question.toLowerCase();
    final generalRequest = RegExp(
      r'\b(explain|define|how to|how do|what is|why does|why do|recommend|give me advice|tell me a joke|what do you think)\b',
    ).hasMatch(normalized);
    final personalContext = RegExp(
      r'\b(my|mine|myself|i|me|we|us|our|ours|diary|journal|entry|memory|remember|recently|yesterday|last week|what did|who did|when did|where did)\b',
    ).hasMatch(normalized);
    return !generalRequest || personalContext;
  }

  Set<String> _terms(String text) => {
    for (final token in text.toLowerCase().split(RegExp(r'[^a-z0-9]+')))
      if (token.length > 2) _normalize(token),
  };

  String _normalize(String token) {
    final irregular = _irregularVerbs[token];
    if (irregular != null) return irregular;
    if (token.endsWith('ing') && token.length > 5) {
      return token.substring(0, token.length - 3);
    }
    if (token.endsWith('ied') && token.length > 5) {
      return '${token.substring(0, token.length - 3)}y';
    }
    if (token.endsWith('ies') && token.length > 5) {
      return '${token.substring(0, token.length - 3)}y';
    }
    if (token.endsWith('ed') && token.length > 4) {
      return token.substring(0, token.length - 2);
    }
    if (token.endsWith('es') && token.length > 4) {
      return token.substring(0, token.length - 2);
    }
    if (token.endsWith('s') && token.length > 4) {
      return token.substring(0, token.length - 1);
    }
    return token;
  }

  static const _irregularVerbs = {
    'met': 'meet',
    'meeting': 'meet',
    'meetings': 'meet',
    'appointments': 'appointment',
    'went': 'go',
    'going': 'go',
    'saw': 'see',
    'seen': 'see',
    'spoke': 'speak',
    'spoken': 'speak',
    'wrote': 'write',
    'written': 'write',
    'ate': 'eat',
    'eaten': 'eat',
    'bought': 'buy',
    'ran': 'run',
    'made': 'make',
    'took': 'take',
    'taken': 'take',
    'came': 'come',
    'got': 'get',
    'gotten': 'get',
    'spent': 'spend',
    'felt': 'feel',
    'thought': 'think',
    'left': 'leave',
    'found': 'find',
    'told': 'tell',
    'sent': 'send',
    'paid': 'pay',
    'drove': 'drive',
    'driven': 'drive',
  };

  static const _stopWords = {
    'about',
    'activities',
    'activity',
    'after',
    'ago',
    'all',
    'also',
    'and',
    'any',
    'anything',
    'are',
    'been',
    'being',
    'between',
    'brief',
    'can',
    'compare',
    'comparing',
    'comparison',
    'could',
    'day',
    'days',
    'diary',
    'did',
    'difference',
    'does',
    'doing',
    'done',
    'entries',
    'entry',
    'even',
    'event',
    'events',
    'everything',
    'for',
    'from',
    'give',
    'had',
    'happen',
    'happened',
    'happening',
    'has',
    'have',
    'having',
    'here',
    'how',
    'into',
    'journal',
    'just',
    'last',
    'list',
    'many',
    'memo',
    'memos',
    'mine',
    'month',
    'months',
    'more',
    'most',
    'much',
    'myself',
    'next',
    'note',
    'notes',
    'nothing',
    'only',
    'our',
    'ours',
    'over',
    'overview',
    'please',
    'really',
    'recap',
    'review',
    'should',
    'show',
    'some',
    'something',
    'still',
    'summarize',
    'summarizing',
    'summarise',
    'summarising',
    'summary',
    'tell',
    'than',
    'that',
    'the',
    'their',
    'them',
    'then',
    'there',
    'these',
    'they',
    'thing',
    'things',
    'this',
    'those',
    'through',
    'todays',
    'today',
    'tomorrow',
    'tonight',
    'until',
    'very',
    'was',
    'week',
    'weekend',
    'weeks',
    'were',
    'what',
    'when',
    'where',
    'which',
    'who',
    'will',
    'with',
    'would',
    'year',
    'years',
    'yesterday',
    'you',
    'your',
    'yours',
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  };

  static const _dateWords = {
    'january',
    'jan',
    'february',
    'feb',
    'march',
    'mar',
    'april',
    'apr',
    'may',
    'june',
    'jun',
    'july',
    'jul',
    'august',
    'aug',
    'september',
    'sept',
    'sep',
    'october',
    'oct',
    'november',
    'nov',
    'december',
    'dec',
    'morning',
    'afternoon',
    'evening',
    'before',
    'after',
    'past',
    'previous',
    'one',
    'two',
    'three',
    'four',
    'five',
    'six',
    'seven',
    'eight',
    'nine',
    'ten',
  };

  static const _recordedDateTerms = {
    'record',
    'recorded',
    'recording',
    'write',
    'wrote',
    'written',
    'logged',
    'journaled',
    'entered',
    'created',
    'added',
    'saved',
  };
}
