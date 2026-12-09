import '../../../features/diary/domain/diary_record.dart';

class DateResolver {
  const DateResolver();

  DateRange? resolve(String question, DateTime now) {
    final ranges = resolveAll(question, now);
    if (ranges.isEmpty) return null;
    if (ranges.length == 1) return ranges.first;
    final starts = ranges.map((r) => r.startInclusive).toList()..sort();
    final ends = ranges.map((r) => r.endExclusive).toList()..sort();
    return DateRange(
      startInclusive: starts.first,
      endExclusive: ends.last,
      description: ranges.map((r) => r.description).join(' and '),
    );
  }

  /// Extracts all resolved calendar dates or date ranges mentioned in [question].
  ///
  /// For explicit spanning expressions ("between X and Y", "from X to Y"),
  /// returns a single merged [DateRange]. For multi-date comparisons
  /// ("compare today and yesterday"), returns each date as a separate range.
  List<DateRange> resolveAll(String question, DateTime now) {
    final normalized = question.toLowerCase();
    final today = DateTime(now.year, now.month, now.day);

    final spanPattern = RegExp(
      r'\b(?:between|from)\s+(.+?)\s+(?:and|to|through|until)\s+([^?.!,;]+)',
    );
    final spanMatch = spanPattern.firstMatch(normalized);
    if (spanMatch != null) {
      final first = _resolveSingleExpressions(spanMatch.group(1)!, today, normalized);
      final second = _resolveSingleExpressions(spanMatch.group(2)!, today, normalized);
      if (first.isNotEmpty && second.isNotEmpty) {
        final start = first.first.startInclusive.isBefore(second.first.startInclusive)
            ? first.first.startInclusive
            : second.first.startInclusive;
        final end = first.first.endExclusive.isAfter(second.first.endExclusive)
            ? first.first.endExclusive
            : second.first.endExclusive;
        return [
          DateRange(
            startInclusive: start,
            endExclusive: end,
            description: '${first.first.description} to ${second.first.description}',
          ),
        ];
      }
    }

    return _resolveSingleExpressions(normalized, today, normalized);
  }

  List<DateRange> _resolveSingleExpressions(
    String segment,
    DateTime today,
    String fullQuestion,
  ) {
    final found = <({int start, DateRange range})>[];
    final occupied = <({int start, int end})>[];

    void addMatch(int start, int end, DateRange range) {
      for (final span in occupied) {
        if (start < span.end && end > span.start) return;
      }
      occupied.add((start: start, end: end));
      found.add((start: start, range: range));
    }

    // 1. ISO and numeric dates: YYYY-MM-DD, YYYY/MM/DD, DD/MM/YYYY, MM/DD/YYYY.
    final isoPattern = RegExp(r'\b(\d{4})[-/](\d{1,2})[-/](\d{1,2})\b');
    for (final match in isoPattern.allMatches(segment)) {
      final year = int.parse(match.group(1)!);
      final month = int.parse(match.group(2)!);
      final day = int.parse(match.group(3)!);
      final parsed = _safeDate(year, month, day);
      if (parsed != null) {
        addMatch(match.start, match.end, _day(parsed, _isoDate(parsed)));
      }
    }

    final slashPattern = RegExp(r'\b(\d{1,2})[-/](\d{1,2})[-/](\d{4})\b');
    for (final match in slashPattern.allMatches(segment)) {
      final first = int.parse(match.group(1)!);
      final second = int.parse(match.group(2)!);
      final year = int.parse(match.group(3)!);
      final DateTime? parsed;
      if (first > 12) {
        parsed = _safeDate(year, second, first);
      } else if (second > 12) {
        parsed = _safeDate(year, first, second);
      } else {
        // Default to D/M/Y when both numbers <= 12.
        parsed = _safeDate(year, second, first);
      }
      if (parsed != null) {
        addMatch(match.start, match.end, _day(parsed, _isoDate(parsed)));
      }
    }

    // 2. Named month + day (+ optional year), in both orders.
    final monthFirstPattern = RegExp(
      r'\b(' +
          _monthRegexGroup +
          r')\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s*(\d{4}))?\b',
    );
    for (final match in monthFirstPattern.allMatches(segment)) {
      final month = _monthIndex(match.group(1)!);
      final day = int.parse(match.group(2)!);
      final explicitYear = match.group(3) == null ? null : int.parse(match.group(3)!);
      final parsed = _resolveMonthDay(month, day, explicitYear, today, fullQuestion);
      if (parsed != null) {
        addMatch(match.start, match.end, _day(parsed, _isoDate(parsed)));
      }
    }

    final dayFirstPattern = RegExp(
      r'\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?(' +
          _monthRegexGroup +
          r')(?:,?\s*(\d{4}))?\b',
    );
    for (final match in dayFirstPattern.allMatches(segment)) {
      final day = int.parse(match.group(1)!);
      final month = _monthIndex(match.group(2)!);
      final explicitYear = match.group(3) == null ? null : int.parse(match.group(3)!);
      final parsed = _resolveMonthDay(month, day, explicitYear, today, fullQuestion);
      if (parsed != null) {
        addMatch(match.start, match.end, _day(parsed, _isoDate(parsed)));
      }
    }

    // 3. Relative multi-day ranges ("past 3 days", "last 7 days").
    final rollingDaysPattern = RegExp(
      r'\b(?:past|last|previous)\s+(\d+|' +
          _numberWordGroup +
          r')\s+days\b',
    );
    for (final match in rollingDaysPattern.allMatches(segment)) {
      final count = _parseNumber(match.group(1)!);
      if (count != null && count > 0) {
        final start = today.subtract(Duration(days: count - 1));
        addMatch(
          match.start,
          match.end,
          DateRange(
            startInclusive: start,
            endExclusive: today.add(const Duration(days: 1)),
            description: match.group(0)!,
          ),
        );
      }
    }

    final pastWeekRolling = RegExp(r'\b(?:in the )?past week\b');
    for (final match in pastWeekRolling.allMatches(segment)) {
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: today.subtract(const Duration(days: 6)),
          endExclusive: today.add(const Duration(days: 1)),
          description: 'past week',
        ),
      );
    }

    // 4. "day before yesterday" / "day after tomorrow".
    for (final match in RegExp(r'\bday before yesterday\b').allMatches(segment)) {
      addMatch(
        match.start,
        match.end,
        _day(today.subtract(const Duration(days: 2)), 'day before yesterday'),
      );
    }
    for (final match in RegExp(r'\bday after tomorrow\b').allMatches(segment)) {
      addMatch(
        match.start,
        match.end,
        _day(today.add(const Duration(days: 2)), 'day after tomorrow'),
      );
    }

    // 5. "N days ago", "N weeks ago", "in N days".
    final daysAgoPattern = RegExp(
      r'\b(\d+|a|an|' + _numberWordGroup + r')\s+days?\s+ago\b',
    );
    for (final match in daysAgoPattern.allMatches(segment)) {
      final count = _parseNumber(match.group(1)!);
      if (count != null) {
        addMatch(
          match.start,
          match.end,
          _day(today.subtract(Duration(days: count)), match.group(0)!),
        );
      }
    }

    final fewDaysAgoPattern = RegExp(r'\b(?:a )?(?:couple(?: of)?|few)\s+days\s+ago\b');
    for (final match in fewDaysAgoPattern.allMatches(segment)) {
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: today.subtract(const Duration(days: 4)),
          endExclusive: today,
          description: match.group(0)!,
        ),
      );
    }

    final inDaysPattern = RegExp(
      r'\bin\s+(\d+|a|an|' + _numberWordGroup + r')\s+days?\b',
    );
    for (final match in inDaysPattern.allMatches(segment)) {
      final count = _parseNumber(match.group(1)!);
      if (count != null) {
        addMatch(
          match.start,
          match.end,
          _day(today.add(Duration(days: count)), match.group(0)!),
        );
      }
    }

    final weeksAgoPattern = RegExp(
      r'\b(\d+|a|an|' + _numberWordGroup + r')\s+weeks?\s+ago\b',
    );
    for (final match in weeksAgoPattern.allMatches(segment)) {
      final count = _parseNumber(match.group(1)!);
      if (count != null) {
        addMatch(
          match.start,
          match.end,
          _day(today.subtract(Duration(days: count * 7)), match.group(0)!),
        );
      }
    }

    // 6. Standard relative day expressions (including "my day", "this morning", etc.).
    final todayPattern = RegExp(
      r"\b(?:today(?:'?s)?|todays|tonight|my day|this day|for the day|of the day|this morning|this afternoon|this evening)\b",
    );
    for (final match in todayPattern.allMatches(segment)) {
      addMatch(match.start, match.end, _day(today, 'today'));
    }

    for (final match in RegExp(r"\byesterday(?:'?s)?\b").allMatches(segment)) {
      addMatch(
        match.start,
        match.end,
        _day(today.subtract(const Duration(days: 1)), 'yesterday'),
      );
    }

    for (final match in RegExp(r"\btomorrow(?:'?s)?\b").allMatches(segment)) {
      addMatch(
        match.start,
        match.end,
        _day(today.add(const Duration(days: 1)), 'tomorrow'),
      );
    }

    // 7. Weekends.
    final weekendPattern = RegExp(r'\b(this|last|next)\s+weekend\b');
    for (final match in weekendPattern.allMatches(segment)) {
      final modifier = match.group(1)!;
      final thisMonday = today.subtract(Duration(days: today.weekday - 1));
      final thisSaturday = thisMonday.add(const Duration(days: 5));
      final saturday = switch (modifier) {
        'last' => thisSaturday.subtract(const Duration(days: 7)),
        'next' => thisSaturday.add(const Duration(days: 7)),
        _ => thisSaturday,
      };
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: saturday,
          endExclusive: saturday.add(const Duration(days: 2)),
          description: match.group(0)!,
        ),
      );
    }

    // 8. Weekdays with modifier ("this/last/next Monday").
    final modifiedWeekdayPattern = RegExp(
      r'\b(this|last|next)\s+(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b',
    );
    for (final match in modifiedWeekdayPattern.allMatches(segment)) {
      final modifier = match.group(1)!;
      final weekday = _weekdays.indexOf(match.group(2)!) + 1;
      final daysSinceMonday = today.weekday - DateTime.monday;
      final thisWeekMonday = today.subtract(Duration(days: daysSinceMonday));
      final selectedDate = switch (modifier) {
        'this' => thisWeekMonday.add(Duration(days: weekday - 1)),
        'last' => thisWeekMonday
            .subtract(const Duration(days: 7))
            .add(Duration(days: weekday - 1)),
        _ => _nextWeekday(today, weekday),
      };
      addMatch(match.start, match.end, _day(selectedDate, match.group(0)!));
    }

    // 9. Bare weekdays ("on Monday", "Friday's").
    final bareWeekdayPattern = RegExp(
      r"\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday)(?:'?s)?\b",
    );
    final isFutureQuestion = _hasFutureCue(fullQuestion);
    for (final match in bareWeekdayPattern.allMatches(segment)) {
      final weekday = _weekdays.indexOf(match.group(1)!) + 1;
      final selectedDate = isFutureQuestion
          ? _onOrAfterWeekday(today, weekday)
          : _onOrBeforeWeekday(today, weekday);
      addMatch(match.start, match.end, _day(selectedDate, match.group(1)!));
    }

    // 10. Weeks, months, years.
    for (final match in RegExp(r'\blast week\b').allMatches(segment)) {
      final thisMonday = today.subtract(Duration(days: today.weekday - 1));
      final lastMonday = thisMonday.subtract(const Duration(days: 7));
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: lastMonday,
          endExclusive: thisMonday,
          description: 'last week',
        ),
      );
    }
    for (final match in RegExp(r'\bthis week\b').allMatches(segment)) {
      final thisMonday = today.subtract(Duration(days: today.weekday - 1));
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: thisMonday,
          endExclusive: thisMonday.add(const Duration(days: 7)),
          description: 'this week',
        ),
      );
    }
    for (final match in RegExp(r'\bnext week\b').allMatches(segment)) {
      final thisMonday = today.subtract(Duration(days: today.weekday - 1));
      final nextMonday = thisMonday.add(const Duration(days: 7));
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: nextMonday,
          endExclusive: nextMonday.add(const Duration(days: 7)),
          description: 'next week',
        ),
      );
    }

    for (final match in RegExp(r'\bthis month\b').allMatches(segment)) {
      final firstOfThisMonth = DateTime(today.year, today.month);
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: firstOfThisMonth,
          endExclusive: DateTime(today.year, today.month + 1),
          description: 'this month',
        ),
      );
    }
    for (final match in RegExp(r'\blast month\b').allMatches(segment)) {
      final firstOfThisMonth = DateTime(today.year, today.month);
      final firstOfLastMonth = DateTime(today.year, today.month - 1);
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: firstOfLastMonth,
          endExclusive: firstOfThisMonth,
          description: 'last month',
        ),
      );
    }
    for (final match in RegExp(r'\bnext month\b').allMatches(segment)) {
      final firstOfThisMonth = DateTime(today.year, today.month);
      final firstOfNextMonth = DateTime(
        firstOfThisMonth.year,
        firstOfThisMonth.month + 1,
      );
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: firstOfNextMonth,
          endExclusive: DateTime(
            firstOfNextMonth.year,
            firstOfNextMonth.month + 1,
          ),
          description: 'next month',
        ),
      );
    }

    for (final match in RegExp(r'\bthis year\b').allMatches(segment)) {
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: DateTime(today.year),
          endExclusive: DateTime(today.year + 1),
          description: 'this year',
        ),
      );
    }
    for (final match in RegExp(r'\blast year\b').allMatches(segment)) {
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: DateTime(today.year - 1),
          endExclusive: DateTime(today.year),
          description: 'last year',
        ),
      );
    }

    // 11. Standalone month name ("in December", "November 2026").
    final monthOnlyPattern = RegExp(
      r'\b(' + _monthRegexGroup + r')(?:\s+(\d{4}))?\b',
    );
    for (final match in monthOnlyPattern.allMatches(segment)) {
      final month = _monthIndex(match.group(1)!);
      final year = match.group(2) == null
          ? _inferMonthYear(month, today, fullQuestion)
          : int.parse(match.group(2)!);
      final start = DateTime(year, month);
      addMatch(
        match.start,
        match.end,
        DateRange(
          startInclusive: start,
          endExclusive: DateTime(year, month + 1),
          description: match.group(0)!,
        ),
      );
    }

    found.sort((a, b) => a.start.compareTo(b.start));
    return found.map((entry) => entry.range).toList();
  }

  DateRange _day(DateTime date, String description) => DateRange(
    startInclusive: date,
    endExclusive: date.add(const Duration(days: 1)),
    description: description,
  );

  DateTime? _safeDate(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final candidate = DateTime(year, month, day);
    if (candidate.year != year ||
        candidate.month != month ||
        candidate.day != day) {
      return null;
    }
    return candidate;
  }

  DateTime? _resolveMonthDay(
    int month,
    int day,
    int? explicitYear,
    DateTime today,
    String fullQuestion,
  ) {
    if (explicitYear != null) {
      return _safeDate(explicitYear, month, day);
    }
    final thisYearDate = _safeDate(today.year, month, day);
    if (thisYearDate == null) return null;
    if (thisYearDate.isAfter(today.add(const Duration(days: 30))) &&
        _hasPastCue(fullQuestion) &&
        !_hasFutureCue(fullQuestion)) {
      return _safeDate(today.year - 1, month, day) ?? thisYearDate;
    }
    return thisYearDate;
  }

  int _inferMonthYear(int month, DateTime today, String fullQuestion) {
    if (month > today.month &&
        _hasPastCue(fullQuestion) &&
        !_hasFutureCue(fullQuestion)) {
      return today.year - 1;
    }
    return today.year;
  }

  bool _hasPastCue(String question) => RegExp(
    r'\b(did|was|were|had|happened|wrote|written|recorded|visited|met|went|done|ago|last|summarise|summarize|summary|recap)\b',
  ).hasMatch(question);

  bool _hasFutureCue(String question) => RegExp(
    r'\b(will|going to|plan|planned|planning|upcoming|schedule|scheduled|next)\b',
  ).hasMatch(question);

  DateTime _nextWeekday(DateTime today, int weekday) {
    var daysAhead = (weekday - today.weekday) % DateTime.daysPerWeek;
    if (daysAhead == 0) daysAhead = DateTime.daysPerWeek;
    return today.add(Duration(days: daysAhead));
  }

  DateTime _onOrAfterWeekday(DateTime today, int weekday) {
    final daysAhead = (weekday - today.weekday) % DateTime.daysPerWeek;
    return today.add(Duration(days: daysAhead));
  }

  DateTime _onOrBeforeWeekday(DateTime today, int weekday) {
    final daysBack = (today.weekday - weekday) % DateTime.daysPerWeek;
    return today.subtract(Duration(days: daysBack));
  }

  int? _parseNumber(String token) {
    final numeric = int.tryParse(token);
    if (numeric != null) return numeric;
    return switch (token) {
      'a' || 'an' || 'one' => 1,
      'two' => 2,
      'three' => 3,
      'four' => 4,
      'five' => 5,
      'six' => 6,
      'seven' => 7,
      'eight' => 8,
      'nine' => 9,
      'ten' => 10,
      'fourteen' => 14,
      _ => null,
    };
  }

  int _monthIndex(String token) {
    final lower = token.toLowerCase();
    for (var i = 0; i < _monthNames.length; i++) {
      if (_monthNames[i].startsWith(lower.substring(0, 3))) return i + 1;
    }
    return 1;
  }

  String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  static const _weekdays = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];

  static const _monthNames = [
    'january',
    'february',
    'march',
    'april',
    'may',
    'june',
    'july',
    'august',
    'september',
    'october',
    'november',
    'december',
  ];

  static const _monthRegexGroup =
      'january|jan|february|feb|march|mar|april|apr|may|june|jun|july|jul|august|aug|september|sept|sep|october|oct|november|nov|december|dec';

  static const _numberWordGroup =
      'one|two|three|four|five|six|seven|eight|nine|ten';
}
