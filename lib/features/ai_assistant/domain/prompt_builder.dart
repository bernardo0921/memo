import '../../diary/domain/diary_record.dart';
import 'memory_retriever.dart';

class PromptBuilder {
  const PromptBuilder();

  String build({
    required RetrievalResult retrieval,
    required DateTime localNow,
    required List<AssistantMessage> conversation,
  }) {
    final nowLabel = _formatDateTimeWithWeekday(localNow);
    final dateBasis = retrieval.dateBasis == DiaryDateBasis.recorded
        ? 'recorded date (when the note was written)'
        : 'occasion date (when the event happened)';
    final retrievalNote = retrieval.usedFallback
        ? 'No direct wording match was found; these are candidate records only. Do not treat them as evidence unless they directly answer the question.'
        : '';
    final excerptLimit = retrieval.memories.length > 6 ? 650 : 1200;

    final records = retrieval.memories
        .map((memory) {
          final record = memory.record;
          final kind = switch (record.type) {
            DiaryRecordType.entry => 'Journal entry',
            DiaryRecordType.memory => 'Profile note',
            DiaryRecordType.profile => 'About-me profile',
            DiaryRecordType.person => 'Person record',
          };
          final title = record.title.trim().isEmpty
              ? '(untitled)'
              : record.title;
          final excerpt = _limit(record.text.trim(), excerptLimit);
          final dateLabel = record.type == DiaryRecordType.entry
              ? record.describeDatesRelativeTo(localNow)
              : 'Evergreen personal record';
          final linkedPeople = record.linkedPeople.isEmpty
              ? ''
              : '\nLinked people: ${record.linkedPeople.map(_formatPerson).join(', ')}';
          return '[${memory.reference}] $kind | $dateLabel | $title$linkedPeople\n$excerpt';
        })
        .join('\n\n');

    final recentConversation = conversation
        .where((message) => message.text.trim().isNotEmpty)
        .toList()
        .reversed
        .take(6)
        .toList()
        .reversed
        .map((message) {
          final role = message.fromUser ? 'User' : 'Assistant';
          return '$role: ${_limit(message.text, 450)}';
        })
        .join('\n');

    final dateFilterLabel = retrieval.dateRanges.isEmpty
        ? (retrieval.dateRange?.description ?? 'none')
        : retrieval.dateRanges.map((r) => '${r.description} (${_isoDate(r.startInclusive)})').join(', ');

    return '''
System local date and time: $nowLabel
Date filter: $dateFilterLabel (applies to $dateBasis)
${retrievalNote.isEmpty ? '' : 'Retrieval note: $retrievalNote\n'}Rules:
- Use ONLY the records below as evidence for personal facts, dates, people, or activities; never invent details.
- Occasion date = when the event happened; Recorded date = when the note was written. Compare both against the system date/time above when asked about timing.
- Include relevant dates and cite supporting records inline like [S1], [S2].
- If the records do not contain enough detail, say so clearly.
- For general knowledge unrelated to the user's records, begin with: "General knowledge (not verified by your diary):".
- Previous assistant messages are context only, never personal evidence.

Recent conversation:
${recentConversation.isEmpty ? '(none)' : recentConversation}

User question:
${retrieval.question}

Retrieved records:
${records.isEmpty ? '(none)' : records}

Answer:
''';
  }

  String _formatPerson(Person person) => person.nicknames.isEmpty
      ? person.name
      : '${person.name} (${person.nicknames.join(', ')})';

  String _formatDateTimeWithWeekday(DateTime value) {
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final weekday = weekdays[value.weekday - 1];
    final date = _isoDate(value);
    final time =
        '${value.hour.toString().padLeft(2, '0')}:'
        '${value.minute.toString().padLeft(2, '0')}';
    return '$weekday, $date $time';
  }

  String _isoDate(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  String _limit(String text, int limit) =>
      text.length <= limit ? text : '${text.substring(0, limit)}...';
}
