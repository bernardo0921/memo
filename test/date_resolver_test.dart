import 'package:flutter_test/flutter_test.dart';
import 'package:memo/features/ai_assistant/domain/date_resolver.dart';

void main() {
  const resolver = DateResolver();
  final now = DateTime(2026, 12, 7, 15, 45);

  test('resolves relative days using local calendar dates', () {
    expect(
      resolver.resolve('What happened yesterday?', now)!.startInclusive,
      DateTime(2026, 12, 6),
    );
    expect(
      resolver.resolve('What is happening tomorrow?', now)!.startInclusive,
      DateTime(2026, 12, 8),
    );
    expect(
      resolver.resolve('What did I do two weeks ago?', now)!.startInclusive,
      DateTime(2026, 11, 23),
    );
  });

  test('resolves weekday expressions and week boundaries', () {
    expect(
      resolver.resolve('What happened this Monday?', now)!.startInclusive,
      DateTime(2026, 12, 7),
    );
    expect(
      resolver.resolve('What happened last Monday?', now)!.startInclusive,
      DateTime(2026, 11, 30),
    );
    expect(
      resolver.resolve('What is on next Friday?', now)!.startInclusive,
      DateTime(2026, 12, 11),
    );

    final lastWeek = resolver.resolve('Summarize last week', now)!;
    expect(lastWeek.startInclusive, DateTime(2026, 11, 30));
    expect(lastWeek.endExclusive, DateTime(2026, 12, 7));
    expect(lastWeek.contains(DateTime(2026, 12, 6, 23, 59)), isTrue);
    expect(lastWeek.contains(DateTime(2026, 12, 7)), isFalse);
  });

  test('resolves month ranges across year boundaries', () {
    final nextMonth = resolver.resolve('What is planned next month?', now)!;
    expect(nextMonth.startInclusive, DateTime(2027, 1, 1));
    expect(nextMonth.endExclusive, DateTime(2027, 2, 1));

    final thisMonth = resolver.resolve('Summarize this month', now)!;
    expect(thisMonth.startInclusive, DateTime(2026, 12, 1));
    expect(thisMonth.endExclusive, DateTime(2027, 1, 1));
  });
}
