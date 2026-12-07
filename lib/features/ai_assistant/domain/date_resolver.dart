import '../../../features/diary/domain/diary_record.dart';

class DateResolver {
  const DateResolver();

  DateRange? resolve(String question, DateTime now) {
    final normalized = question.toLowerCase();
    final today = DateTime(now.year, now.month, now.day);

    if (RegExp(r'\btoday\b').hasMatch(normalized)) {
      return _day(today, 'today');
    }
    if (RegExp(r'\byesterday\b').hasMatch(normalized)) {
      return _day(today.subtract(const Duration(days: 1)), 'yesterday');
    }
    if (RegExp(r'\btomorrow\b').hasMatch(normalized)) {
      return _day(today.add(const Duration(days: 1)), 'tomorrow');
    }
    if (RegExp(r'\btwo weeks ago\b').hasMatch(normalized)) {
      return _day(today.subtract(const Duration(days: 14)), 'two weeks ago');
    }
    if (RegExp(r'\blast week\b').hasMatch(normalized)) {
      final thisMonday = today.subtract(Duration(days: today.weekday - 1));
      final lastMonday = thisMonday.subtract(const Duration(days: 7));
      return DateRange(
        startInclusive: lastMonday,
        endExclusive: thisMonday,
        description: 'last week',
      );
    }
    if (RegExp(r'\bthis week\b').hasMatch(normalized)) {
      final thisMonday = today.subtract(Duration(days: today.weekday - 1));
      return DateRange(
        startInclusive: thisMonday,
        endExclusive: thisMonday.add(const Duration(days: 7)),
        description: 'this week',
      );
    }
    if (RegExp(r'\bthis month\b').hasMatch(normalized)) {
      final firstOfThisMonth = DateTime(today.year, today.month);
      return DateRange(
        startInclusive: firstOfThisMonth,
        endExclusive: DateTime(today.year, today.month + 1),
        description: 'this month',
      );
    }
    if (RegExp(r'\blast month\b').hasMatch(normalized)) {
      final firstOfThisMonth = DateTime(today.year, today.month);
      final firstOfLastMonth = DateTime(today.year, today.month - 1);
      return DateRange(
        startInclusive: firstOfLastMonth,
        endExclusive: firstOfThisMonth,
        description: 'last month',
      );
    }
    if (RegExp(r'\bnext month\b').hasMatch(normalized)) {
      final firstOfThisMonth = DateTime(today.year, today.month);
      final firstOfNextMonth = DateTime(
        firstOfThisMonth.year,
        firstOfThisMonth.month + 1,
      );
      return DateRange(
        startInclusive: firstOfNextMonth,
        endExclusive: DateTime(
          firstOfNextMonth.year,
          firstOfNextMonth.month + 1,
        ),
        description: 'next month',
      );
    }

    final weekdayPattern = RegExp(
      r'\b(this|last|next)\s+(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b',
    );
    final weekdayMatch = weekdayPattern.firstMatch(normalized);
    if (weekdayMatch != null) {
      final modifier = weekdayMatch.group(1)!;
      final weekday = _weekdays.indexOf(weekdayMatch.group(2)!) + 1;
      final daysSinceMonday = today.weekday - DateTime.monday;
      final thisWeekMonday = today.subtract(Duration(days: daysSinceMonday));
      final selectedDate = switch (modifier) {
        'this' => thisWeekMonday.add(Duration(days: weekday - 1)),
        'last' => thisWeekMonday
            .subtract(const Duration(days: 7))
            .add(Duration(days: weekday - 1)),
        _ => _nextWeekday(today, weekday),
      };
      return _day(selectedDate, weekdayMatch.group(0)!);
    }
    return null;
  }

  DateRange _day(DateTime date, String description) => DateRange(
    startInclusive: date,
    endExclusive: date.add(const Duration(days: 1)),
    description: description,
  );

  DateTime _nextWeekday(DateTime today, int weekday) {
    var daysAhead = (weekday - today.weekday) % DateTime.daysPerWeek;
    if (daysAhead == 0) daysAhead = DateTime.daysPerWeek;
    return today.add(Duration(days: daysAhead));
  }

  static const _weekdays = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];
}
