import 'package:intl/intl.dart';

import '../../core/dates.dart';
import '../../data/finance_repository.dart';
import '../../data/models/account.dart';
import '../../data/models/category.dart';
import '../../data/models/txn.dart';

/// The stretch of time a report covers. [end] is exclusive.
class ReportPeriod {
  ReportPeriod.month(DateTime d) : start = startOfMonth(d), end = startOfNextMonth(d), kind = ReportPeriodKind.month;

  ReportPeriod.year(int year) : start = DateTime(year), end = DateTime(year + 1), kind = ReportPeriodKind.year;

  /// From the start of [first] to the end of [last], both included.
  ReportPeriod.range(DateTime first, DateTime last)
    : start = startOfDay(first),
      end = startOfDay(last).add(const Duration(days: 1)),
      kind = ReportPeriodKind.range;

  const ReportPeriod._(this.start, this.end, this.kind);

  final DateTime start;
  final DateTime end;
  final ReportPeriodKind kind;

  /// The last day included.
  DateTime get last => end.subtract(const Duration(days: 1));

  int get days =>
      DateTime.utc(end.year, end.month, end.day).difference(DateTime.utc(start.year, start.month, start.day)).inDays;

  /// "November 2026", "2026" or "1 Nov – 15 Nov 2026".
  String get title => switch (kind) {
    ReportPeriodKind.month => DateFormat('MMMM yyyy').format(start),
    ReportPeriodKind.year => '${start.year}',
    ReportPeriodKind.range =>
      days == 1
          ? fullDateFormat.format(start)
          : start.year == last.year
          ? '${DateFormat('d MMM').format(start)} – ${fullDateFormat.format(last)}'
          : '${fullDateFormat.format(start)} – ${fullDateFormat.format(last)}',
  };

  /// What the report is called: "Monthly report", "Yearly report" or "Report".
  String get heading => switch (kind) {
    ReportPeriodKind.month => 'Monthly report',
    ReportPeriodKind.year => 'Yearly report',
    ReportPeriodKind.range => 'Report',
  };

  /// The period just before, to compare with: last month, last year, or
  /// the same number of days before a range.
  ReportPeriod get previous => switch (kind) {
    ReportPeriodKind.month => ReportPeriod.month(DateTime(start.year, start.month - 1)),
    ReportPeriodKind.year => ReportPeriod.year(start.year - 1),
    ReportPeriodKind.range => ReportPeriod._(
      DateTime(start.year, start.month, start.day - days),
      start,
      ReportPeriodKind.range,
    ),
  };

  /// Short word for [previous] in sentences: "last month", "last year",
  /// "the previous 15 days".
  String get previousLabel => switch (kind) {
    ReportPeriodKind.month => DateFormat('MMMM').format(previous.start),
    ReportPeriodKind.year => '${previous.start.year}',
    ReportPeriodKind.range => days == 1 ? 'the day before' : 'the previous $days days',
  };

  /// A file-name-safe version of [title].
  String get fileStem => title.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-').replaceAll(RegExp(r'^-|-$'), '');

  @override
  bool operator ==(Object other) => other is ReportPeriod && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

enum ReportPeriodKind { month, year, range }

/// One category's share of the period's spending or income.
class ReportCategory {
  const ReportCategory({
    required this.name,
    required this.color,
    required this.total,
    required this.count,
    required this.share,
  });

  final String name;

  /// ARGB.
  final int color;

  /// Paise.
  final int total;
  final int count;

  /// 0 to 1.
  final double share;
}

/// Spending and income in one slice of the period, for the trend chart.
class TrendBar {
  const TrendBar(this.label, this.start, {this.expense = 0, this.income = 0});
  final String label;
  final DateTime start;
  final int expense;
  final int income;

  TrendBar add(Txn t) => TrendBar(
    label,
    start,
    expense: expense + (t.type == TxnType.expense ? t.amount : 0),
    income: income + (t.type == TxnType.income ? t.amount : 0),
  );
}

/// One entry as the report lists it.
class ReportRow {
  const ReportRow({
    required this.date,
    required this.title,
    required this.category,
    required this.account,
    required this.type,
    required this.amount,
  });

  final DateTime date;
  final String title;
  final String category;
  final String account;
  final TxnType type;

  /// Paise, always positive; [type] gives the direction.
  final int amount;
}

/// Everything a report shows, worked out once for both the PDF and the
/// image.
class ReportData {
  const ReportData({
    required this.period,
    required this.generatedAt,
    required this.income,
    required this.expense,
    required this.previous,
    this.previousPartial = false,
    required this.expenseByCategory,
    required this.incomeByCategory,
    required this.trend,
    required this.trendUnit,
    required this.rows,
    required this.transferCount,
  });

  final ReportPeriod period;
  final DateTime generatedAt;

  /// Paise. Transfers between your own accounts count as neither.
  final int income;
  final int expense;
  int get net => income - expense;

  /// The period before, for comparison. While [period] is still running,
  /// only as many days of it as have passed in [period], so a month that
  /// started yesterday isn't set against a whole month.
  final PeriodSummary previous;

  /// Whether [previous] covers only part of the period before.
  final bool previousPartial;

  /// What [previous] is, to follow "than": "November", "by this point in
  /// November", "the previous 15 days".
  String get previousLabel {
    if (!previousPartial) {
      return period.kind == ReportPeriodKind.range ? period.previousLabel : 'in ${period.previousLabel}';
    }
    return period.kind == ReportPeriodKind.range ? 'the same days before' : 'by this point in ${period.previousLabel}';
  }

  final List<ReportCategory> expenseByCategory;
  final List<ReportCategory> incomeByCategory;

  final List<TrendBar> trend;

  /// "day", "week" or "month": what one bar of [trend] covers.
  final String trendUnit;

  /// Every entry in the period, oldest first, transfers included.
  final List<ReportRow> rows;
  final int transferCount;

  bool get isEmpty => rows.isEmpty;

  /// Share of income kept, or null without income.
  double? get savingsRate => income > 0 ? net / income : null;

  /// Spending per day over the days that have passed.
  int get dailyAverage {
    final today = startOfDay(generatedAt).add(const Duration(days: 1));
    final until = today.isBefore(period.end) ? today : period.end;
    final days = until.difference(period.start).inDays;
    return days <= 0 ? 0 : expense ~/ days;
  }

  /// The largest expenses, biggest first.
  List<ReportRow> topExpenses([int n = 5]) {
    final list = rows.where((r) => r.type == TxnType.expense).toList()..sort((a, b) => b.amount.compareTo(a.amount));
    return list.take(n).toList();
  }

  /// How spending moved against the period before, e.g. -0.12 for 12%
  /// less. Null when there was no spending before.
  double? get expenseChange => previous.expense == 0 ? null : (expense - previous.expense) / previous.expense;

  static const _uncategorised = 0xFF9E9E9E;

  /// Reads the period from [repo].
  static Future<ReportData> build(FinanceRepository repo, ReportPeriod period, {DateTime? now}) async {
    final txns = (await repo.txnsBetween(period.start, period.end)).reversed.toList();
    final accounts = {for (final a in await repo.accounts(includeArchived: true)) a.id!: a};
    final categories = {for (final c in await repo.categories(includeArchived: true)) c.id!: c};
    final generatedAt = now ?? DateTime.now();
    final before = period.previous;
    final until = startOfDay(generatedAt).add(const Duration(days: 1));
    final partial = until.isBefore(period.end) && until.isAfter(period.start);
    var previousEnd = before.end;
    if (partial) {
      final elapsed = DateTime.utc(
        until.year,
        until.month,
        until.day,
      ).difference(DateTime.utc(period.start.year, period.start.month, period.start.day)).inDays;
      final end = DateTime(before.start.year, before.start.month, before.start.day + elapsed);
      if (end.isBefore(previousEnd)) previousEnd = end;
    }
    final previous = await repo.summary(before.start, previousEnd);

    var income = 0;
    var expense = 0;
    var transfers = 0;
    final rows = <ReportRow>[];
    for (final t in txns) {
      switch (t.type) {
        case TxnType.income:
          income += t.amount;
        case TxnType.expense:
          expense += t.amount;
        case TxnType.transfer:
          transfers++;
      }
      rows.add(_row(t, accounts, categories));
    }

    final (unit, trend) = _trend(period, txns);
    return ReportData(
      period: period,
      generatedAt: generatedAt,
      income: income,
      expense: expense,
      previous: previous,
      previousPartial: partial,
      expenseByCategory: _byCategory(txns, TxnType.expense, categories, expense),
      incomeByCategory: _byCategory(txns, TxnType.income, categories, income),
      trend: trend,
      trendUnit: unit,
      rows: rows,
      transferCount: transfers,
    );
  }

  static ReportRow _row(Txn t, Map<int, Account> accounts, Map<int, Category> categories) {
    final from = accounts[t.accountId]?.name ?? 'Account';
    if (t.type == TxnType.transfer) {
      final to = accounts[t.toAccountId]?.name ?? 'Account';
      return ReportRow(
        date: t.date,
        title: t.note.trim().isNotEmpty ? t.note.trim() : 'Transfer',
        category: 'Transfer',
        account: '$from → $to',
        type: t.type,
        amount: t.amount,
      );
    }
    final category = categories[t.categoryId]?.name ?? 'Uncategorised';
    final title = [
      t.payee,
      t.note,
      t.description,
    ].map((s) => s?.trim() ?? '').firstWhere((s) => s.isNotEmpty, orElse: () => category);
    return ReportRow(date: t.date, title: title, category: category, account: from, type: t.type, amount: t.amount);
  }

  static List<ReportCategory> _byCategory(List<Txn> txns, TxnType type, Map<int, Category> categories, int sum) {
    final totals = <int?, (int, int)>{};
    for (final t in txns.where((t) => t.type == type)) {
      final (total, count) = totals[t.categoryId] ?? (0, 0);
      totals[t.categoryId] = (total + t.amount, count + 1);
    }
    final list = [
      for (final MapEntry(key: id, value: (total, count)) in totals.entries)
        ReportCategory(
          name: categories[id]?.name ?? 'Uncategorised',
          color: categories[id]?.color ?? _uncategorised,
          total: total,
          count: count,
          share: sum == 0 ? 0 : total / sum,
        ),
    ]..sort((a, b) => b.total.compareTo(a.total));
    return list;
  }

  /// Days for a month or less, weeks up to about three months, months
  /// beyond that.
  static (String, List<TrendBar>) _trend(ReportPeriod period, List<Txn> txns) {
    final days = period.days;
    final List<TrendBar> bars;
    final String unit;
    if (days <= 31) {
      unit = 'day';
      bars = [
        for (var i = 0; i < days; i++)
          () {
            final d = DateTime(period.start.year, period.start.month, period.start.day + i);
            return TrendBar('${d.day}', d);
          }(),
      ];
    } else if (days <= 98) {
      unit = 'week';
      bars = [
        for (var i = 0; i * 7 < days; i++)
          () {
            final d = DateTime(period.start.year, period.start.month, period.start.day + i * 7);
            return TrendBar(DateFormat('d MMM').format(d), d);
          }(),
      ];
    } else {
      unit = 'month';
      bars = [];
      for (
        var d = DateTime(period.start.year, period.start.month);
        d.isBefore(period.end);
        d = DateTime(d.year, d.month + 1)
      ) {
        bars.add(TrendBar(DateFormat(days > 366 ? 'MMM yy' : 'MMM').format(d), d));
      }
    }
    for (final t in txns) {
      if (t.type == TxnType.transfer) continue;
      var i = bars.length - 1;
      while (i > 0 && t.date.isBefore(bars[i].start)) {
        i--;
      }
      bars[i] = bars[i].add(t);
    }
    return (unit, bars);
  }
}
