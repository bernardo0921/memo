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
          final kind = record.type == DiaryRecordType.entry
              ? 'Journal entry'
              : 'Personal memory';
          final title = record.title.trim().isEmpty
              ? '(untitled)'
              : record.title;
          final excerpt = _limit(record.text.trim(), 1800);
          return '[${memory.reference}] $kind | ${record.displayDate} | $title\n$excerpt';
        })
        .join('\n\n');
    final recentConversation = conversation
        .where((message) => message.text.trim().isNotEmpty)
        .toList()
        .reversed
        .take(4)
        .toList()
        .reversed
        .map((message) {
          final role = message.fromUser ? 'User' : 'Assistant';
          return '$role: ${_limit(message.text, 700)}';
        })
        .join('\n');

    return '''
You are Memo, a private diary-memory assistant. Answer only from the supplied diary records.
The user's local date and time is $date.
The question may refer to a date range: ${retrieval.dateRange?.description ?? 'none identified'}. When present, it applies to $dateBasis.
${retrievalNote.isEmpty ? '' : 'Retrieval note: $retrievalNote'}
Rules:
- Do not invent, infer, or fill in diary activities, people, dates, appointments, meetings, or commitments.
- If the records do not directly support an answer, clearly say the diary does not contain enough information.
- Treat the occasion date as when the described event happened and the recorded date as when the journal entry was written. Never confuse them.
- Use the occasion date for questions about what happened on a date; use the recorded date only when the user asks when something was written or recorded.
- Include relevant dates in answers about activities and meetings.
- Cite each factual claim with its source reference, such as [S1]. Use only references listed below.
- Be concise. Distinguish explicit facts from uncertainty.

Recent conversation (context only; diary records remain the source of truth):
${recentConversation.isEmpty ? '(none)' : recentConversation}

User question:
${retrieval.question}

Relevant diary records:
$records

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
