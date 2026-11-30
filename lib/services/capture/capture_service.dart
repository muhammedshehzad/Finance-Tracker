import '../../data/finance_repository.dart';
import '../../data/models/captured_payment.dart';
import 'capture_channel.dart';
import 'notification_parser.dart';

/// Collects notifications from the listener, keeps the ones that are
/// payments, and sets aside those already recorded.
class CaptureService {
  CaptureService(this._repo, {this._channel = const CaptureChannel(), this._parser = const NotificationParser()});

  final FinanceRepository _repo;
  final CaptureChannel _channel;
  final NotificationParser _parser;

  /// How close two captures of the same amount must be to look like one
  /// payment seen twice (app notification and bank SMS).
  static const pairWindow = Duration(minutes: 10);

  /// How close the same text from the same app must be to count as the
  /// notification posted again rather than a second payment.
  static const repostWindow = Duration(minutes: 2);

  Future<int>? _running;

  /// Returns how many new payments are waiting for review. Captures are
  /// confirmed to the listener only once stored, so a failure here keeps
  /// them for the next sync. Calls that overlap share one run.
  Future<int> sync() => _running ??= _sync().whenComplete(() => _running = null);

  Future<int> _sync() async {
    final raw = await _channel.drain();
    if (raw.isEmpty) return 0;
    final added = await store(raw);
    await _channel.ack();
    return added;
  }

  /// Stores [raw] and returns how many are new and pending. Each capture is
  /// tried even if one before it fails; the first error is rethrown at the
  /// end so the batch is not confirmed.
  Future<int> store(List<RawNotification> raw) async {
    var added = 0;
    Object? error;
    StackTrace? trace;
    for (final n in raw) {
      try {
        if (await _storeOne(n)) added++;
      } catch (e, st) {
        error ??= e;
        trace ??= st;
      }
    }
    await _repo.pruneCaptured();
    if (error != null) Error.throwWithStackTrace(error, trace!);
    return added;
  }

  /// Returns whether [n] was stored as a new pending payment.
  Future<bool> _storeOne(RawNotification n) async {
    final source = PaymentSource.byPackage(n.package);
    final parsed = _parser.parse(n.title, n.text, sms: source?.sms ?? false);
    if (parsed == null) return false;

    var status = CaptureStatus.pending;
    if (parsed.upiRef != null && await _repo.findByUpiRef(parsed.upiRef!) != null) {
      status = CaptureStatus.duplicate;
    }

    final recent = await _repo.capturedPayments(since: n.postedAt.subtract(pairWindow));
    final repost = recent.any(
      (c) =>
          c.package == n.package &&
          c.title == n.title &&
          c.text == n.text &&
          c.postedAt.difference(n.postedAt).abs() <= repostWindow,
    );
    if (repost) return false;

    int? pairedWith;
    for (final c in recent) {
      if (c.amount != parsed.amount || c.direction != parsed.direction) continue;
      if (c.postedAt.difference(n.postedAt).abs() > pairWindow) continue;
      if (parsed.upiRef != null && c.upiRef == parsed.upiRef) {
        status = CaptureStatus.duplicate;
        pairedWith = c.id;
        break;
      }
      if (c.package != n.package) pairedWith ??= c.id;
    }

    final id = await _repo.insertCaptured(
      CapturedPayment(
        key: n.key,
        package: n.package,
        postedAt: n.postedAt,
        direction: parsed.direction,
        amount: parsed.amount,
        title: n.title,
        text: n.text,
        counterparty: parsed.counterparty,
        upiRef: parsed.upiRef,
        accountHint: parsed.accountHint,
        status: status,
        possibleDuplicateOf: pairedWith,
      ),
    );
    return id != null && status == CaptureStatus.pending;
  }
}
