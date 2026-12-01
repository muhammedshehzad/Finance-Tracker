import 'dart:developer';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/dates.dart';
import '../../services/report/report_data.dart';
import '../../services/report/report_pdf.dart';
import '../../state/providers.dart';
import '../icons.dart';
import '../widgets/common.dart';
import 'report_card.dart';

/// What a report for [ReportPeriod] holds, read again when entries change.
final reportDataProvider = FutureProvider.autoDispose.family<ReportData, ReportPeriod>((ref, period) {
  ref.watch(dbRevisionProvider);
  return ReportData.build(ref.watch(repositoryProvider), period);
});

/// Builds the PDF away from the UI thread, so a year with hundreds of
/// entries doesn't freeze the screen.
Future<Uint8List> _pdfInBackground(ReportData data, ReportFonts fonts) =>
    Isolate.run(() => buildReportPdf(data, fonts));

/// Pick a month, a year or any dates, see the report, and share it as a PDF
/// or as an image.
class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key, this.initial});

  /// The period to open on; this month when null.
  final ReportPeriod? initial;

  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  late ReportPeriod _period = widget.initial ?? ReportPeriod.month(DateTime.now());
  final _cardKey = GlobalKey();
  String? _busy;

  static Future<ReportFonts>? _fonts;

  ReportPeriod? get _next {
    final next = switch (_period.kind) {
      ReportPeriodKind.month => ReportPeriod.month(_period.end),
      ReportPeriodKind.year => ReportPeriod.year(_period.end.year),
      ReportPeriodKind.range => null,
    };
    return next != null && next.start.isAfter(DateTime.now()) ? null : next;
  }

  void _setKind(ReportPeriodKind kind) {
    final now = DateTime.now();
    switch (kind) {
      case ReportPeriodKind.month:
        setState(() => _period = ReportPeriod.month(now));
      case ReportPeriodKind.year:
        setState(() => _period = ReportPeriod.year(now.year));
      case ReportPeriodKind.range:
        _pickDates();
    }
  }

  Future<void> _pickDates() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: DateTimeRange(
        start: _period.start,
        end: _period.last.isAfter(now) ? startOfDay(now) : _period.last,
      ),
      helpText: 'Report from and to',
      saveText: 'Show',
    );
    if (picked != null && mounted) setState(() => _period = ReportPeriod.range(picked.start, picked.end));
  }

  Future<File> _write(String extension, List<int> bytes) async {
    final dir = await getTemporaryDirectory();
    return File(p.join(dir.path, 'Finance-report-${_period.fileStem}.$extension')).writeAsBytes(bytes, flush: true);
  }

  Future<void> _share(String what, Future<XFile> Function(ReportData data) make) async {
    final data = ref.read(reportDataProvider(_period)).asData?.value;
    if (data == null || _busy != null) return;
    setState(() => _busy = what);
    try {
      final file = await make(data);
      await SharePlus.instance.share(ShareParams(files: [file], title: '${data.period.heading}: ${data.period.title}'));
    } catch (e, st) {
      log('Report $what failed', error: e, stackTrace: st);
      if (mounted) showSnack(context, 'The report couldn\'t be made. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _sharePdf() => _share('pdf', (data) async {
    final fonts = await (_fonts ??= ReportFonts.load());
    final bytes = await _pdfInBackground(data, fonts);
    return XFile((await _write('pdf', bytes)).path, mimeType: 'application/pdf');
  });

  Future<void> _shareImage() => _share('image', (data) async {
    final boundary = _cardKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return XFile((await _write('png', png!.buffer.asUint8List())).path, mimeType: 'image/png');
    } finally {
      image.dispose();
    }
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final report = ref.watch(reportDataProvider(_period));
    final ready = report.hasValue && !report.isLoading;
    final next = _next;

    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<ReportPeriodKind>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ReportPeriodKind.month, label: Text('Month')),
                  ButtonSegment(value: ReportPeriodKind.year, label: Text('Year')),
                  ButtonSegment(value: ReportPeriodKind.range, label: Text('Pick dates')),
                ],
                selected: {_period.kind},
                onSelectionChanged: (s) => _setKind(s.first),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Earlier',
                  icon: const AppIcon(AppIcons.previous),
                  onPressed: _period.kind == ReportPeriodKind.range
                      ? null
                      : () => setState(() => _period = _period.previous),
                ),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: _period.kind == ReportPeriodKind.range ? _pickDates : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(_period.title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Later',
                  icon: const AppIcon(AppIcons.next),
                  onPressed: next == null ? null : () => setState(() => _period = next),
                ),
              ],
            ),
          ),
          Expanded(
            child: AsyncBody<ReportData>(
              value: report,
              builder: (data) => ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: theme.colorScheme.outlineVariant),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.06),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: FittedBox(
                        fit: BoxFit.fitWidth,
                        child: RepaintBoundary(key: _cardKey, child: ReportCard(data)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    data.isEmpty
                        ? 'Nothing was recorded in ${_period.title}.'
                        : 'The image is this summary. The PDF adds every entry, '
                              '${data.rows.length} in all, and the income breakdown.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: ready && _busy == null ? _shareImage : null,
                  icon: _busy == 'image' ? const _Spinner() : const AppIcon(AppIcons.image, size: 20),
                  label: const Text('Share image'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: ready && _busy == null ? _sharePdf : null,
                  icon: _busy == 'pdf' ? const _Spinner() : const AppIcon(AppIcons.pdf, size: 20),
                  label: const Text('Share PDF'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2));
}
