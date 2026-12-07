enum DiaryRecordType { entry, memory }

class JournalNote {
  JournalNote({
    required this.id,
    required this.title,
    required this.body,
    required this.updatedAt,
    required this.occasionDate,
    required this.recordedAt,
  });

  final String id;
  String title;
  String body;
  DateTime? occasionDate;
  DateTime recordedAt;
  DateTime updatedAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'body': body,
    'occasionDate': occasionDate?.toIso8601String(),
    'recordedAt': recordedAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory JournalNote.fromJson(Map<String, dynamic> json) {
    final updatedAt = DateTime.parse(json['updatedAt'] as String);
    final legacyRecordedAt = json['createdAt'] == null
        ? updatedAt
        : DateTime.parse(json['createdAt'] as String);
    final recordedAt = json['recordedAt'] == null
        ? legacyRecordedAt
        : DateTime.parse(json['recordedAt'] as String);
    final occasionDate = json['occasionDate'] == null
        ? null
        : DateTime.parse(json['occasionDate'] as String);
    return JournalNote(
      id: json['id'] as String,
      title: json['title'] as String,
      body: json['body'] as String,
      occasionDate: occasionDate,
      recordedAt: recordedAt,
      updatedAt: updatedAt,
    );
  }
}

class PersonalMemory {
  PersonalMemory({required this.id, required this.title, required this.body});

  final String id;
  final String title;
  final String body;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'body': body};

  factory PersonalMemory.fromJson(Map<String, dynamic> json) => PersonalMemory(
    id: json['id'] as String,
    title: json['title'] as String,
    body: json['body'] as String,
  );
}

class DiaryWorkspace {
  const DiaryWorkspace({required this.notes, required this.memories});

  final List<JournalNote> notes;
  final List<PersonalMemory> memories;
}

class DiaryRecord {
  const DiaryRecord({
    required this.id,
    required this.type,
    required this.title,
    required this.text,
    required this.occasionDate,
    required this.recordedAt,
  });

  final String id;
  final DiaryRecordType type;
  final String title;
  final String text;
  final DateTime? occasionDate;
  final DateTime? recordedAt;

  String get sourceId => '${type.name}:$id';

  String get displayDate =>
      'Occasion: ${_formatDate(occasionDate)}; recorded: ${_formatDate(recordedAt)}';

  String _formatDate(DateTime? date) {
    if (date == null) return 'unknown';
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }
}

class DiarySource {
  const DiarySource({
    required this.id,
    required this.type,
    required this.title,
    required this.occasionDate,
    required this.recordedAt,
    required this.excerpt,
  });

  final String id;
  final DiaryRecordType type;
  final String title;
  final DateTime? occasionDate;
  final DateTime? recordedAt;
  final String excerpt;
}

enum DiaryDateBasis { occasion, recorded }

class AssistantMessage {
  const AssistantMessage({
    required this.text,
    required this.fromUser,
    this.sources = const [],
    this.isError = false,
  });

  final String text;
  final bool fromUser;
  final List<DiarySource> sources;
  final bool isError;
}

class DateRange {
  const DateRange({
    required this.startInclusive,
    required this.endExclusive,
    required this.description,
  });

  final DateTime startInclusive;
  final DateTime endExclusive;
  final String description;

  bool contains(DateTime value) =>
      !value.isBefore(startInclusive) && value.isBefore(endExclusive);
}
