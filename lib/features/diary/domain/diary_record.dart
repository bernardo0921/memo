enum DiaryRecordType { entry, memory, profile, person }

class JournalNote {
  JournalNote({
    required this.id,
    required this.title,
    required this.body,
    required this.updatedAt,
    required this.occasionDate,
    required this.recordedAt,
    List<String>? personIds,
  }) : personIds = personIds ?? [];

  final String id;
  String title;
  String body;
  DateTime? occasionDate;
  DateTime recordedAt;
  DateTime updatedAt;
  final List<String> personIds;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'body': body,
    'occasionDate': occasionDate?.toIso8601String(),
    'recordedAt': recordedAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'personIds': personIds,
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
      personIds: (json['personIds'] as List<dynamic>? ?? const [])
          .cast<String>(),
    );
  }
}

class Person {
  Person({
    required this.id,
    required this.name,
    this.nicknames = const [],
    this.emails = const [],
    this.details = '',
  });

  final String id;
  String name;
  List<String> nicknames;
  List<String> emails;
  String details;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'nicknames': nicknames,
    'emails': emails,
    'details': details,
  };

  factory Person.fromJson(Map<String, dynamic> json) => Person(
    id: json['id'] as String,
    name: json['name'] as String,
    nicknames: (json['nicknames'] as List<dynamic>? ?? const []).cast<String>(),
    emails: (json['emails'] as List<dynamic>? ?? const []).cast<String>(),
    details: json['details'] as String? ?? '',
  );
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
  const DiaryWorkspace({
    required this.notes,
    required this.memories,
    this.aboutMe = '',
    this.people = const [],
    this.threads = const [],
  });

  final List<JournalNote> notes;
  final List<PersonalMemory> memories;
  final String aboutMe;
  final List<Person> people;
  final List<ChatThread> threads;
}

class DiaryRecord {
  const DiaryRecord({
    required this.id,
    required this.type,
    required this.title,
    required this.text,
    required this.occasionDate,
    required this.recordedAt,
    this.aliases = const [],
    this.linkedPeople = const [],
  });

  final String id;
  final DiaryRecordType type;
  final String title;
  final String text;
  final DateTime? occasionDate;
  final DateTime? recordedAt;
  final List<String> aliases;
  final List<Person> linkedPeople;

  String get sourceId => '${type.name}:$id';

  String get displayDate =>
      'Occasion: ${_formatDate(occasionDate)}; recorded: ${_formatDate(recordedAt)}';

  /// Formats the record's occasion and recorded timestamps alongside their
  /// weekday and day difference relative to [localNow].
  String describeDatesRelativeTo(DateTime localNow) {
    final occasionLabel = occasionDate == null
        ? 'unknown'
        : _formatWithRelative(occasionDate!, localNow, includeMidnightTime: false);
    final recordedLabel = recordedAt == null
        ? 'unknown'
        : _formatWithRelative(recordedAt!, localNow, includeMidnightTime: true);
    return 'Occasion: $occasionLabel; Recorded: $recordedLabel';
  }

  String _formatDate(DateTime? date) {
    if (date == null) return 'unknown';
    return '${date.year.toString().padLeft(4, '0')}-'
        '${date.month.toString().padLeft(2, '0')}-'
        '${date.day.toString().padLeft(2, '0')}';
  }

  String _formatWithRelative(
    DateTime date,
    DateTime localNow, {
    required bool includeMidnightTime,
  }) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final weekday = weekdays[date.weekday - 1];
    final isoDate = _formatDate(date);
    final hasTime =
        date.hour != 0 || date.minute != 0 || (includeMidnightTime && date.second != 0);
    final timePart = hasTime
        ? ' ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}'
        : '';

    final today = DateTime(localNow.year, localNow.month, localNow.day);
    final targetDay = DateTime(date.year, date.month, date.day);
    final dayDiff = today.difference(targetDay).inDays;
    final relative = switch (dayDiff) {
      0 => 'today',
      1 => 'yesterday',
      -1 => 'tomorrow',
      > 1 => '$dayDiff days ago',
      _ => 'in ${-dayDiff} days',
    };
    return '$weekday $isoDate$timePart ($relative)';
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

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    'title': title,
    'occasionDate': occasionDate?.toIso8601String(),
    'recordedAt': recordedAt?.toIso8601String(),
    'excerpt': excerpt,
  };

  factory DiarySource.fromJson(Map<String, dynamic> json) => DiarySource(
    id: json['id'] as String,
    type: DiaryRecordType.values.firstWhere(
      (type) => type.name == json['type'],
      orElse: () => DiaryRecordType.memory,
    ),
    title: json['title'] as String,
    occasionDate: json['occasionDate'] == null
        ? null
        : DateTime.parse(json['occasionDate'] as String),
    recordedAt: json['recordedAt'] == null
        ? null
        : DateTime.parse(json['recordedAt'] as String),
    excerpt: json['excerpt'] as String? ?? '',
  );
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

  Map<String, Object?> toJson() => {
    'text': text,
    'fromUser': fromUser,
    'sources': sources.map((source) => source.toJson()).toList(),
    'isError': isError,
  };

  factory AssistantMessage.fromJson(Map<String, dynamic> json) =>
      AssistantMessage(
        text: json['text'] as String,
        fromUser: json['fromUser'] as bool,
        sources: (json['sources'] as List<dynamic>? ?? const [])
            .map(
              (source) => DiarySource.fromJson(source as Map<String, dynamic>),
            )
            .toList(),
        isError: json['isError'] as bool? ?? false,
      );
}

class ChatThread {
  ChatThread({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.isTitleCustom = false,
    List<AssistantMessage>? messages,
  }) : messages = messages ?? [];

  final String id;
  String title;
  final DateTime createdAt;
  DateTime updatedAt;
  bool isTitleCustom;
  final List<AssistantMessage> messages;

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'isTitleCustom': isTitleCustom,
    'messages': messages.map((message) => message.toJson()).toList(),
  };

  factory ChatThread.fromJson(Map<String, dynamic> json) => ChatThread(
    id: json['id'] as String,
    title: json['title'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    updatedAt: DateTime.parse(json['updatedAt'] as String),
    isTitleCustom: json['isTitleCustom'] as bool? ?? false,
    messages: (json['messages'] as List<dynamic>? ?? const [])
        .map(
          (message) =>
              AssistantMessage.fromJson(message as Map<String, dynamic>),
        )
        .toList(),
  );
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
