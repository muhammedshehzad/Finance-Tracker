import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/models/txn.dart';
import 'report_data.dart';

/// The Inter weights a report is set in. Bundled, so the rupee sign and
/// figures look the same on every phone.
class ReportFonts {
  const ReportFonts({
    required this.regular,
    required this.medium,
    required this.semiBold,
    required this.bold,
    required this.display,
  });

  final pw.Font regular;
  final pw.Font medium;
  final pw.Font semiBold;
  final pw.Font bold;
  final pw.Font display;

  static ReportFonts fromBytes(Map<String, ByteData> files) => ReportFonts(
    regular: pw.Font.ttf(files['Inter-Regular']!),
    medium: pw.Font.ttf(files['Inter-Medium']!),
    semiBold: pw.Font.ttf(files['Inter-SemiBold']!),
    bold: pw.Font.ttf(files['Inter-Bold']!),
    display: pw.Font.ttf(files['InterDisplay-SemiBold']!),
  );

  static const names = ['Inter-Regular', 'Inter-Medium', 'Inter-SemiBold', 'Inter-Bold', 'InterDisplay-SemiBold'];

  /// Reads the fonts from the app's assets.
  static Future<ReportFonts> load() async =>
      fromBytes({for (final n in names) n: await rootBundle.load('assets/fonts/$n.ttf')});
}

/// Characters the bundled fonts can draw: Latin, the rupee sign and common
/// punctuation. Anything else (emoji, other scripts) is left out of the
/// PDF rather than drawn as empty boxes.
String pdfSafe(String s) {
  bool ok(int r) =>
      (r >= 0x20 && r <= 0x7e) ||
      (r >= 0xa0 && r <= 0x17f) ||
      const {
        0x2013,
        0x2014,
        0x2018,
        0x2019,
        0x201c,
        0x201d,
        0x2022,
        0x2026,
        0x20b9,
        0x2191,
        0x2192,
        0x2193,
        0x2212,
      }.contains(r);
  return String.fromCharCodes(s.runes.where(ok)).replaceAll(RegExp(r'\s+'), ' ').trim();
}

class _C {
  static const brand = PdfColor.fromInt(0xFF00796B);
  static const ink = PdfColor.fromInt(0xFF1B1F23);
  static const muted = PdfColor.fromInt(0xFF5F6B73);
  static const faint = PdfColor.fromInt(0xFF8A959C);
  static const line = PdfColor.fromInt(0xFFE2E7EA);
  static const panel = PdfColor.fromInt(0xFFF4F7F8);
  static const zebra = PdfColor.fromInt(0xFFF9FAFB);
  static const income = PdfColor.fromInt(0xFF1565C0);
  static const expense = PdfColor.fromInt(0xFFC62828);
  static const bar = PdfColor.fromInt(0xFF26A69A);
}

/// Builds the report as an A4 PDF: summary, how spending moved over the
/// period, where it went, the largest expenses, and every entry.
Future<Uint8List> buildReportPdf(ReportData data, ReportFonts fonts) {
  final doc = pw.Document(
    title: '${data.period.heading}, ${data.period.title}',
    author: 'Finance Tracker',
    creator: 'Finance Tracker',
  );
  final theme = pw.ThemeData.withFont(base: fonts.regular, bold: fonts.semiBold).copyWith(
    defaultTextStyle: pw.TextStyle(font: fonts.regular, fontSize: 9.5, color: _C.ink, lineSpacing: 1.5),
  );

  pw.TextStyle s(double size, {pw.Font? font, PdfColor color = _C.ink, double? spacing}) =>
      pw.TextStyle(font: font ?? fonts.regular, fontSize: size, color: color, letterSpacing: spacing);

  final generated = DateFormat('d MMM yyyy, h:mm a').format(data.generatedAt);

  pw.Widget sectionTitle(String text, [String? note]) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 22, bottom: 8),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Text(text, style: s(12, font: fonts.semiBold)),
        if (note != null) ...[pw.SizedBox(width: 8), pw.Text(note, style: s(8.5, color: _C.faint))],
      ],
    ),
  );

  pw.Widget tile(String label, String value, PdfColor color, {String? hint}) => pw.Expanded(
    child: pw.Container(
      padding: const pw.EdgeInsets.fromLTRB(12, 10, 12, 11),
      decoration: const pw.BoxDecoration(color: _C.panel, borderRadius: pw.BorderRadius.all(pw.Radius.circular(8))),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            label.toUpperCase(),
            style: s(7, font: fonts.semiBold, color: _C.muted, spacing: 0.6),
          ),
          pw.SizedBox(height: 5),
          pw.Text(
            value,
            style: s(15, font: fonts.display, color: color),
          ),
          if (hint != null) ...[pw.SizedBox(height: 3), pw.Text(hint, style: s(7.5, color: _C.faint))],
        ],
      ),
    ),
  );

  final rate = data.savingsRate;
  final summary = pw.Row(
    children: [
      tile('Income', formatMoney(data.income), _C.income),
      pw.SizedBox(width: 8),
      tile('Expenses', formatMoney(data.expense), _C.expense, hint: '${formatMoney(data.dailyAverage)} a day'),
      pw.SizedBox(width: 8),
      tile('Net', formatMoney(data.net, signed: true), data.net < 0 ? _C.expense : _C.ink),
      pw.SizedBox(width: 8),
      tile(
        'Saved',
        rate == null ? '–' : '${(rate * 100).round()}%',
        rate != null && rate < 0 ? _C.expense : _C.brand,
        hint: rate == null ? 'No income recorded' : 'of income',
      ),
    ],
  );

  final change = data.expenseChange;
  final comparison = change == null
      ? null
      : 'You spent ${(change.abs() * 100).round()}% ${change < 0 ? 'less' : 'more'} than '
            '${data.previousLabel} (${formatMoney(data.previous.expense)}).';

  pw.Widget trendChart() {
    final bars = data.trend;
    final peak = bars.fold<int>(0, (m, b) => math.max(m, b.expense));
    const height = 96.0;
    final every = math.max(1, (bars.length / 12).ceil());
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Container(
          height: height,
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: _C.line)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              for (final b in bars)
                pw.Expanded(
                  child: pw.Padding(
                    padding: pw.EdgeInsets.symmetric(horizontal: bars.length > 20 ? 1 : 3),
                    child: pw.Container(
                      height: peak == 0 ? 0 : math.max(b.expense > 0 ? 1.5 : 0, height * b.expense / peak),
                      decoration: pw.BoxDecoration(
                        color: b.expense == peak && peak > 0 ? _C.brand : _C.bar,
                        borderRadius: const pw.BorderRadius.vertical(top: pw.Radius.circular(2)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        pw.SizedBox(height: 4),
        pw.Row(
          children: [
            for (final (i, b) in bars.indexed)
              pw.Expanded(
                child: pw.Text(
                  i % every == 0 ? b.label : '',
                  textAlign: pw.TextAlign.center,
                  style: s(6.5, color: _C.faint),
                ),
              ),
          ],
        ),
        if (peak > 0) ...[
          pw.SizedBox(height: 6),
          pw.Text(
            'Highest ${data.trendUnit}: ${formatMoney(peak)}, '
            '${_peakLabel(data, bars.firstWhere((b) => b.expense == peak))}.',
            style: s(8, color: _C.muted),
          ),
        ],
      ],
    );
  }

  pw.Widget categoryTable(List<ReportCategory> cats) => pw.Table(
    columnWidths: const {
      0: pw.FlexColumnWidth(3.2),
      1: pw.FixedColumnWidth(46),
      2: pw.FlexColumnWidth(2.4),
      3: pw.FixedColumnWidth(38),
      4: pw.FixedColumnWidth(78),
    },
    defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
    children: [
      pw.TableRow(
        decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: _C.line)),
        ),
        children: [
          for (final (h, right) in [
            ('Category', false),
            ('Entries', true),
            ('', false),
            ('Share', true),
            ('Amount', true),
          ])
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 5),
              child: pw.Text(
                h.toUpperCase(),
                textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
                style: s(7, font: fonts.semiBold, color: _C.muted, spacing: 0.5),
              ),
            ),
        ],
      ),
      for (final c in cats)
        pw.TableRow(
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: _C.line, width: 0.5)),
          ),
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 6),
              child: pw.Row(
                children: [
                  pw.Container(
                    width: 7,
                    height: 7,
                    decoration: pw.BoxDecoration(color: PdfColor.fromInt(c.color), shape: pw.BoxShape.circle),
                  ),
                  pw.SizedBox(width: 7),
                  pw.Expanded(
                    child: pw.Text(pdfSafe(c.name), style: s(9.5, font: fonts.medium)),
                  ),
                ],
              ),
            ),
            pw.Text(
              '${c.count}',
              textAlign: pw.TextAlign.right,
              style: s(9, color: _C.muted),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.only(left: 14),
              child: pw.Stack(
                children: [
                  pw.Container(height: 5, decoration: _track),
                  pw.Row(
                    children: [
                      pw.Expanded(
                        flex: math.max(1, (c.share * 1000).round()),
                        child: pw.Container(
                          height: 5,
                          decoration: pw.BoxDecoration(
                            color: PdfColor.fromInt(c.color),
                            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(3)),
                          ),
                        ),
                      ),
                      pw.Expanded(flex: math.max(0, 1000 - (c.share * 1000).round()), child: pw.SizedBox()),
                    ],
                  ),
                ],
              ),
            ),
            pw.Text(
              _percent(c.share),
              textAlign: pw.TextAlign.right,
              style: s(9, color: _C.muted),
            ),
            pw.Text(
              formatMoney(c.total),
              textAlign: pw.TextAlign.right,
              style: s(9.5, font: fonts.medium),
            ),
          ],
        ),
    ],
  );

  pw.Widget entriesTable(List<ReportRow> rows, {bool repeatHeader = true}) {
    pw.Widget cell(String text, {bool right = false, pw.TextStyle? style}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5),
      child: pw.Text(
        text,
        maxLines: 2,
        textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
        style: style ?? s(8.5),
      ),
    );
    return pw.Table(
      columnWidths: const {
        0: pw.FixedColumnWidth(52),
        1: pw.FlexColumnWidth(3.4),
        2: pw.FlexColumnWidth(2),
        3: pw.FlexColumnWidth(2),
        4: pw.FixedColumnWidth(74),
      },
      defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
      children: [
        pw.TableRow(
          repeat: repeatHeader,
          decoration: const pw.BoxDecoration(color: _C.panel),
          children: [
            for (final (h, right) in [
              ('Date', false),
              ('Details', false),
              ('Category', false),
              ('Account', false),
              ('Amount', true),
            ])
              cell(
                h.toUpperCase(),
                right: right,
                style: s(7, font: fonts.semiBold, color: _C.muted, spacing: 0.5),
              ),
          ],
        ),
        for (final (i, r) in rows.indexed)
          pw.TableRow(
            decoration: pw.BoxDecoration(
              color: i.isOdd ? _C.zebra : null,
              border: const pw.Border(bottom: pw.BorderSide(color: _C.line, width: 0.4)),
            ),
            children: [
              cell(DateFormat('d MMM').format(r.date), style: s(8.5, color: _C.muted)),
              cell(
                pdfSafe(r.title).isEmpty ? pdfSafe(r.category) : pdfSafe(r.title),
                style: s(8.5, font: fonts.medium),
              ),
              cell(pdfSafe(r.category), style: s(8.5, color: _C.muted)),
              cell(pdfSafe(r.account), style: s(8.5, color: _C.muted)),
              cell(
                switch (r.type) {
                  TxnType.expense => '−${formatMoney(r.amount)}',
                  TxnType.income => '+${formatMoney(r.amount)}',
                  TxnType.transfer => formatMoney(r.amount),
                },
                right: true,
                style: s(
                  8.5,
                  font: fonts.medium,
                  color: switch (r.type) {
                    TxnType.expense => _C.expense,
                    TxnType.income => _C.income,
                    TxnType.transfer => _C.muted,
                  },
                ),
              ),
            ],
          ),
      ],
    );
  }

  doc.addPage(
    pw.MultiPage(
      theme: theme,
      maxPages: 400,
      pageFormat: PdfPageFormat.a4.copyWith(marginLeft: 40, marginRight: 40, marginTop: 36, marginBottom: 32),
      header: (context) => context.pageNumber == 1
          ? pw.SizedBox()
          : pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 14),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('${data.period.heading} · ${data.period.title}', style: s(8, color: _C.muted)),
                  pw.Text(
                    'Finance Tracker',
                    style: s(8, font: fonts.semiBold, color: _C.brand),
                  ),
                ],
              ),
            ),
      footer: (context) => pw.Container(
        padding: const pw.EdgeInsets.only(top: 8),
        decoration: const pw.BoxDecoration(
          border: pw.Border(top: pw.BorderSide(color: _C.line, width: 0.5)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('Generated $generated', style: s(7.5, color: _C.faint)),
            pw.Text('Page ${context.pageNumber} of ${context.pagesCount}', style: s(7.5, color: _C.faint)),
          ],
        ),
      ),
      build: (context) => [
        // Title block.
        pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 16),
          margin: const pw.EdgeInsets.only(bottom: 16),
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: _C.brand, width: 1.5)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    data.period.heading.toUpperCase(),
                    style: s(8, font: fonts.semiBold, color: _C.brand, spacing: 1.2),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(data.period.title, style: s(24, font: fonts.display)),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    '${fullDateFormat.format(data.period.start)} to ${fullDateFormat.format(data.period.last)}',
                    style: s(8.5, color: _C.muted),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'Finance Tracker',
                    style: s(11, font: fonts.bold, color: _C.brand),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    '${data.rows.length} ${data.rows.length == 1 ? 'entry' : 'entries'}',
                    style: s(8.5, color: _C.muted),
                  ),
                ],
              ),
            ],
          ),
        ),
        summary,
        if (comparison != null) ...[pw.SizedBox(height: 10), pw.Text(comparison, style: s(9, color: _C.muted))],
        if (data.isEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 40),
            child: pw.Center(
              child: pw.Text('Nothing was recorded in this period.', style: s(11, color: _C.muted)),
            ),
          ),
        if (data.expense > 0) ...[
          sectionTitle('Spending over time', 'by ${data.trendUnit}'),
          trendChart(),
          sectionTitle('Where the money went', '${data.expenseByCategory.length} categories'),
          categoryTable(data.expenseByCategory),
        ],
        if (data.income > 0) ...[sectionTitle('Income'), categoryTable(data.incomeByCategory)],
        if (data.expense > 0) ...[
          sectionTitle('Largest expenses'),
          entriesTable(data.topExpenses(), repeatHeader: false),
        ],
        if (!data.isEmpty) ...[
          // The full list starts on its own page once it is more than a few
          // lines, so it doesn't begin with a stray row at the foot of page 1.
          if (data.rows.length > 8) pw.NewPage(),
          sectionTitle(
            'All entries',
            data.transferCount > 0
                ? 'Transfers between your accounts are listed but not counted as income or spending'
                : null,
          ),
          entriesTable(data.rows),
        ],
      ],
    ),
  );
  return doc.save();
}

const _track = pw.BoxDecoration(color: _C.line, borderRadius: pw.BorderRadius.all(pw.Radius.circular(3)));

String _percent(double share) {
  final p = share * 100;
  if (p > 0 && p < 1) return '<1%';
  return '${p.round()}%';
}

String _peakLabel(ReportData data, TrendBar bar) => switch (data.trendUnit) {
  'day' => 'on ${DateFormat('d MMM').format(bar.start)}',
  'week' => 'the week of ${DateFormat('d MMM').format(bar.start)}',
  _ => 'in ${DateFormat('MMMM yyyy').format(bar.start)}',
};
