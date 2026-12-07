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
    this.usedFallback = false,
    this.requestsLatestRecordedDate = false,
  });

  final String question;
  final DateRange? dateRange;
  final DiaryDateBasis dateBasis;
  final List<RetrievedMemory> memories;
  final bool usedFallback;
  final bool requestsLatestRecordedDate;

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

  Future<RetrievalResult> retrieve(String question, DateTime localNow) async {
    final dateRange = _dateResolver.resolve(question, localNow);
    final dateBasis = _usesRecordedDate(question)
        ? DiaryDateBasis.recorded
        : DiaryDateBasis.occasion;
    final terms = _searchTerms(question);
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

    final scored = <({DiaryRecord record, int score})>[];
    final dateCandidates = <DiaryRecord>[];

    for (final record in records) {
      final recordDate = dateBasis == DiaryDateBasis.recorded
          ? record.recordedAt
          : record.occasionDate;
      if (record.type == DiaryRecordType.entry && dateRange != null) {
        if (recordDate == null || !dateRange.contains(recordDate)) continue;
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
    if (dateRange != null && !hasMatchingEntry && dateCandidates.isNotEmpty) {
      final existingIds = scored.map((item) => item.record.sourceId).toSet();
      scored.addAll(
        dateCandidates
            .where((record) => !existingIds.contains(record.sourceId))
            .map((record) => (record: record, score: 0)),
      );
      usedFallback = true;
    } else if (dateRange == null &&
        scored.isEmpty &&
        records.isNotEmpty &&
        _shouldUseRecentFallback(question)) {
      final recent = records.toList()
        ..sort(
          (left, right) =>
              (right.recordedAt ?? right.occasionDate ?? DateTime(1)).compareTo(
                left.recordedAt ?? left.occasionDate ?? DateTime(1),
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
      return (rightDate ?? DateTime(1)).compareTo(leftDate ?? DateTime(1));
    });

    final matches = scored.take(AiConfig.maxRetrievedRecords).toList();
    return RetrievalResult(
      question: question,
      dateRange: dateRange,
      dateBasis: dateBasis,
      usedFallback: usedFallback,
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

  Set<String> _searchTerms(String question) {
    final tokens = question.toLowerCase().split(RegExp(r'[^a-z0-9]+'));
    return {
      for (final token in tokens)
        if (token.length > 2 && !_stopWords.contains(token)) _normalize(token),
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
      r'\b(about me|myself|my profile|who am i)\b',
      caseSensitive: false,
    ).hasMatch(question)) {
      if (record.type == DiaryRecordType.profile) score += 12;
      if (record.type == DiaryRecordType.memory) score += 4;
    }
    if (record.type == DiaryRecordType.person &&
        record.aliases.any((alias) => _mentions(question, alias))) {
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
    if (token == 'met' || token == 'meeting' || token == 'meetings') {
      return 'meet';
    }
    if (token == 'appointments') return 'appointment';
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
    if (token.endsWith('s') && token.length > 4) {
      return token.substring(0, token.length - 1);
    }
    return token;
  }

  static const _stopWords = {
    'about',
    'after',
    'ago',
    'and',
    'are',
    'did',
    'for',
    'from',
    'have',
    'how',
    'into',
    'last',
    'next',
    'that',
    'the',
    'this',
    'was',
    'what',
    'when',
    'where',
    'who',
    'with',
    'you',
    'your',
    'today',
    'yesterday',
    'tomorrow',
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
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
