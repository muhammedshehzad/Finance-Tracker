import 'package:finance_tracker/core/dates.dart';
import 'package:finance_tracker/ui/transactions/budget_view.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a running month is set against the same days of the month before', () {
    final e = comparableMonthEnds(DateTime(2026, 12), DateTime(2026, 12, 1, 13));
    expect(e.partial, isTrue);
    expect(e.thisEnd, DateTime(2026, 12, 2));
    expect(e.lastEnd, DateTime(2026, 11, 2), reason: 'only 1 November');
  });

  test('the 31st is set against all of a 30-day month, and a past month against all of the one before', () {
    expect(comparableMonthEnds(DateTime(2026, 12), DateTime(2026, 12, 31)).lastEnd, DateTime(2026, 12));
    final past = comparableMonthEnds(DateTime(2026, 10), DateTime(2026, 12, 1));
    expect(past.partial, isFalse);
    expect(past.thisEnd, DateTime(2026, 11));
    expect(past.lastEnd, DateTime(2026, 10));
  });

  test('the line says what it compares', () {
    final nov = DateTime(2026, 11);
    expect(
      budgetComparisonText(spent: 202400, before: 330000, lastMonth: nov, beforeThrough: DateTime(2026, 11, 1)),
      'You\'ve spent 39% less than by this point in November (₹3,300 by 1 Nov).',
    );
    expect(
      budgetComparisonText(spent: 0, before: 330000, lastMonth: nov, beforeThrough: DateTime(2026, 11, 1)),
      'Nothing spent yet this month. By 1 Nov you had spent ₹3,300.',
    );
    expect(
      budgetComparisonText(spent: 120000, before: 100000, lastMonth: nov),
      'You spent 20% more than in November (₹1,000).',
    );
    expect(
      budgetComparisonText(spent: 101000, before: 100000, lastMonth: nov),
      'You spent about the same as in November (₹1,000).',
    );
  });
}
