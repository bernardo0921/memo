import 'memory_retriever.dart';
import '../../diary/domain/diary_record.dart';

class PromptBuilder {
  const PromptBuilder();

  String build({
    required RetrievalResult retrieval,
    required DateTime localNow,
    required List<AssistantMessage> conversation,
  }) {
    final date = _formatDateTime(localNow);
    final dateBasis = retrieval.dateBasis == DiaryDateBasis.recorded
        ? 'the date the entry was recorded'
        : 'the occasion date';
    final retrievalNote = retrieval.usedFallback
        ? 'No direct wording match was found, so these are only the most recent candidate records. They may not be relevant; do not treat them as evidence unless they directly support the answer.'
        : '';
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
          final excerpt = _limit(record.text.trim(), 1800);
          final linkedPeople = record.linkedPeople.isEmpty
              ? ''
              : '\nLinked people: ${record.linkedPeople.map((person) => person.name).join(', ')}';
          return '[${memory.reference}] $kind | ${record.displayDate} | $title$linkedPeople\n$excerpt';
        })
        .join('\n\n');
    final recentConversation = conversation
        .where((message) => message.text.trim().isNotEmpty)
        .toList()
        .reversed
        .take(8)
        .toList()
        .reversed
        .map((message) {
          final role = message.fromUser ? 'User' : 'Assistant';
          return '$role: ${_limit(message.text, 700)}';
        })
        .join('\n');

    return '''
You are Memo, a private second-brain assistant. The supplied records are private, local data.
The user's local date and time is $date.
The question may refer to a date range: ${retrieval.dateRange?.description ?? 'none identified'}. When present, it applies to $dateBasis.
${retrievalNote.isEmpty ? '' : 'Retrieval note: $retrievalNote'}
Rules:
- Treat retrieved profile, people, and journal records as the only evidence for persistent personal facts.
- Never invent or infer the user's activities, relationships, contacts, dates, appointments, meetings, or commitments.
- If asked for a personal fact and the supplied records do not directly support it, say that the saved information does not contain enough detail.
- You may answer general questions using general knowledge, but start those answers with exactly: "General knowledge (not verified by your diary):". Never present general knowledge as a fact about the user.
- Treat the occasion date as when the described event happened and the recorded date as when the journal entry was written. Never confuse them.
- Use the occasion date for questions about what happened on a date; use the recorded date only when the user asks when something was written or recorded.
- Include relevant dates in answers about activities and meetings.
- Cite each personal claim with the source reference that supports it, such as [S1]. Use only references listed below.
- User messages in conversation history can clarify the current discussion; previous assistant messages are not evidence and must not be repeated as confirmed facts.
- Be concise. Separate what the records explicitly say from uncertainty. Ask a brief clarifying question when the request is ambiguous.

Recent conversation (for continuity only; assistant replies are not evidence):
${recentConversation.isEmpty ? '(none)' : recentConversation}

User question:
${retrieval.question}

Relevant saved personal records (may be empty):
${records.isEmpty ? '(no relevant records retrieved)' : records}

Answer:
''';
  }

  String _formatDateTime(DateTime value) {
    final date =
        '${value.year.toString().padLeft(4, '0')}-'
        '${value.month.toString().padLeft(2, '0')}-'
        '${value.day.toString().padLeft(2, '0')}';
    final time =
        '${value.hour.toString().padLeft(2, '0')}:'
        '${value.minute.toString().padLeft(2, '0')}';
    return '$date $time';
  }

  String _limit(String text, int limit) =>
      text.length <= limit ? text : '${text.substring(0, limit)}...';
}
