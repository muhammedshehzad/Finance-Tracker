import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../services/report/report_data.dart';

/// The report as one tall card, sized for a phone screen and for sharing as
/// an image. Always drawn light, so a shared image looks the same whatever
/// theme the phone uses.
class ReportCard extends StatelessWidget {
  const ReportCard(this.data, {super.key});

  final ReportData data;

  /// Logical width; the shared image is three times this.
  static const width = 400.0;

  static const _brand = Color(0xFF00796B);
  static const _brandDark = Color(0xFF004D40);
  static const _ink = Color(0xFF1B1F23);
  static const _muted = Color(0xFF5F6B73);
  static const _faint = Color(0xFF8A959C);
  static const _line = Color(0xFFE2E7EA);
  static const _panel = Color(0xFFF4F7F8);
  static const _income = Color(0xFF1565C0);
  static const _expense = Color(0xFFC62828);

  TextStyle _t(
    double size, {
    FontWeight weight = FontWeight.w400,
    Color color = _ink,
    double? spacing,
    String? family,
  }) => TextStyle(
    fontFamily: family ?? 'Inter',
    fontSize: size,
    fontWeight: weight,
    color: color,
    letterSpacing: spacing,
    height: 1.25,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  @override
  Widget build(BuildContext context) {
    final rate = data.savingsRate;
    final change = data.expenseChange;
    final categories = _topCategories();
    final top = data.topExpenses(3);

    Widget section(String title, Widget child, {String? note}) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _t(14, weight: FontWeight.w600),
                ),
              ),
              if (note != null) ...[const SizedBox(width: 8), Text(note, style: _t(11, color: _faint))],
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );

    return MediaQuery.withNoTextScaling(
      child: SizedBox(
        width: width,
        child: DecoratedBox(
          decoration: const BoxDecoration(color: Colors.white),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header.
              Container(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 22),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [_brand, _brandDark],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            data.period.heading.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _t(10.5, weight: FontWeight.w600, color: Colors.white70, spacing: 1.2),
                          ),
                        ),
                        Text(
                          'Finance Tracker',
                          style: _t(11, weight: FontWeight.w600, color: Colors.white),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      data.period.title,
                      maxLines: 2,
                      style: _t(28, weight: FontWeight.w600, color: Colors.white, family: 'InterDisplay'),
                    ),
                    const SizedBox(height: 18),
                    Text('Net for the period', style: _t(11.5, color: Colors.white70)),
                    const SizedBox(height: 2),
                    Text(
                      formatMoney(data.net, signed: true),
                      style: _t(34, weight: FontWeight.w600, color: Colors.white, family: 'InterDisplay'),
                    ),
                    if (rate != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        rate >= 0 ? 'Kept ${(rate * 100).round()}% of income' : 'Spent more than came in',
                        style: _t(12, color: Colors.white),
                      ),
                    ],
                  ],
                ),
              ),
              // Income and spending.
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Row(
                  children: [
                    _figure('Income', formatMoney(data.income), _income),
                    const SizedBox(width: 10),
                    _figure('Spent', formatMoney(data.expense), _expense),
                    const SizedBox(width: 10),
                    _figure('Per day', formatMoney(data.dailyAverage), _ink),
                  ],
                ),
              ),
              if (change != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                  child: Text(
                    '${change < 0 ? '↓' : '↑'} ${(change.abs() * 100).round()}% '
                    '${change < 0 ? 'less' : 'more'} spent than ${data.previousLabel}',
                    style: _t(12, weight: FontWeight.w500, color: change < 0 ? _brand : _expense),
                  ),
                ),
              if (data.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 36, 20, 16),
                  child: Text(
                    'Nothing was recorded in this period.',
                    textAlign: TextAlign.center,
                    style: _t(13, color: _muted),
                  ),
                ),
              if (categories.isNotEmpty)
                section(
                  'Where the money went',
                  Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: SizedBox(
                          height: 10,
                          child: Row(
                            children: [
                              for (final c in categories)
                                Expanded(
                                  flex: math.max(1, (c.share * 1000).round()),
                                  child: Container(color: Color(c.color)),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final c in categories)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(color: Color(c.color), shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  c.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: _t(13, weight: FontWeight.w500),
                                ),
                              ),
                              Text(_percent(c.share), style: _t(12, color: _faint)),
                              const SizedBox(width: 12),
                              SizedBox(
                                width: 84,
                                child: Text(
                                  formatMoney(c.total),
                                  textAlign: TextAlign.right,
                                  style: _t(13, weight: FontWeight.w500),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              if (data.expense > 0) section('Spending over time', _Trend(data), note: 'by ${data.trendUnit}'),
              if (top.isNotEmpty)
                section(
                  'Largest expenses',
                  Column(
                    children: [
                      for (final r in top)
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: const BoxDecoration(
                            border: Border(bottom: BorderSide(color: _line)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      r.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: _t(13, weight: FontWeight.w500),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${DateFormat('d MMM').format(r.date)} · ${r.category}',
                                      style: _t(11, color: _faint),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                formatMoney(r.amount),
                                style: _t(13, weight: FontWeight.w600, color: _expense),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                child: Row(
                  children: [
                    Text(
                      '${data.rows.length} ${data.rows.length == 1 ? 'entry' : 'entries'}',
                      style: _t(10.5, color: _faint),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Made with Finance Tracker · ${DateFormat('d MMM yyyy').format(data.generatedAt)}',
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _t(10.5, color: _faint),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _figure(String label, String value, Color color) => Expanded(
    child: Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
      decoration: BoxDecoration(color: _panel, borderRadius: BorderRadius.circular(10)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: _t(9.5, weight: FontWeight.w600, color: _muted, spacing: 0.6),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: _t(16, weight: FontWeight.w600, color: color, family: 'InterDisplay'),
            ),
          ),
        ],
      ),
    ),
  );

  /// The five largest categories, and the rest together as "Other".
  List<ReportCategory> _topCategories() {
    final all = data.expenseByCategory;
    if (all.length <= 6) return all;
    final rest = all.skip(5);
    return [
      ...all.take(5),
      ReportCategory(
        name: 'Other (${rest.length})',
        color: 0xFFB0BEC5,
        total: rest.fold(0, (s, c) => s + c.total),
        count: rest.fold(0, (s, c) => s + c.count),
        share: rest.fold(0, (s, c) => s + c.share),
      ),
    ];
  }

  static String _percent(double share) {
    final p = share * 100;
    if (p > 0 && p < 1) return '<1%';
    return '${p.round()}%';
  }
}

class _Trend extends StatelessWidget {
  const _Trend(this.data);
  final ReportData data;

  @override
  Widget build(BuildContext context) {
    final bars = data.trend;
    final peak = bars.fold<int>(0, (m, b) => math.max(m, b.expense));
    final every = math.max(1, (bars.length / 8).ceil());
    const height = 84.0;
    return Column(
      children: [
        SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final b in bars)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: bars.length > 20 ? 1 : 3),
                    child: Container(
                      height: peak == 0 ? 0 : math.max(b.expense > 0 ? 2 : 0, height * b.expense / peak),
                      decoration: BoxDecoration(
                        color: b.expense == peak ? ReportCard._brand : const Color(0xFF80CBC4),
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Container(height: 1, color: ReportCard._line),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final (i, b) in bars.indexed)
              Expanded(
                child: Text(
                  i % every == 0 ? b.label : '',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.visible,
                  softWrap: false,
                  style: const TextStyle(fontFamily: 'Inter', fontSize: 9, color: ReportCard._faint),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
