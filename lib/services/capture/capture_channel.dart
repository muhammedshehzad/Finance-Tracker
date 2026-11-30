import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// A notification the Android listener kept, not yet parsed.
class RawNotification {
  factory RawNotification.fromJson(Map<String, Object?> j) => RawNotification(
    key: j['key'] as String,
    package: j['package'] as String,
    title: (j['title'] as String?) ?? '',
    text: (j['text'] as String?) ?? '',
    postedAt: DateTime.fromMillisecondsSinceEpoch((j['postedAt'] as num).toInt()),
  );

  const RawNotification({
    required this.key,
    required this.package,
    required this.title,
    required this.text,
    required this.postedAt,
  });

  final String key;
  final String package;
  final String title;
  final String text;
  final DateTime postedAt;
}

/// Whether Android lets the listener run, as capture settings shows it.
class ListenerStatus {
  factory ListenerStatus.fromMap(Map<Object?, Object?> m) => ListenerStatus(
    enabled: m['enabled'] == true,
    connected: m['connected'] == true,
    batteryUnrestricted: m['batteryUnrestricted'] == true,
  );

  const ListenerStatus({required this.enabled, required this.connected, required this.batteryUnrestricted});

  static const off = ListenerStatus(enabled: false, connected: false, batteryUnrestricted: false);

  /// Notification access is switched on.
  final bool enabled;

  /// Android has the listener running right now. Access can be on while it
  /// is not, after the phone stopped the app to save battery.
  final bool connected;

  /// The app is exempt from battery optimisation, so Android is far less
  /// likely to stop the listener.
  final bool batteryUnrestricted;
}

/// Talks to the native notification listener. Android only.
class CaptureChannel {
  const CaptureChannel();

  static const _channel = MethodChannel('finance_tracker/capture');

  /// Whether this build includes the listener. The lite build leaves it out
  /// so Play Protect lets it install from a file manager or chat app.
  bool get included => appFlavor != 'lite';

  bool get supported => Platform.isAndroid && included;

  Future<bool> isEnabled() async => supported && (await _channel.invokeMethod<bool>('isEnabled') ?? false);

  Future<void> openSettings() => _channel.invokeMethod<void>('openSettings');

  Future<ListenerStatus> status() async {
    if (!supported) return ListenerStatus.off;
    final m = await _channel.invokeMapMethod<Object?, Object?>('status');
    return m == null ? ListenerStatus.off : ListenerStatus.fromMap(m);
  }

  /// Asks Android to start the listener again.
  Future<void> rebind() => _channel.invokeMethod<void>('rebind');

  Future<void> openBatterySettings() => _channel.invokeMethod<void>('openBatterySettings');

  Future<void> openAppInfo() => _channel.invokeMethod<void>('openAppInfo');

  /// Calls [onCaptured] whenever the listener keeps a payment while the app
  /// is open.
  void listen(void Function() onCaptured) {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'captured') onCaptured();
    });
  }

  /// Everything the listener kept that is not yet confirmed with [ack].
  /// The same lines come back until then, so nothing is lost if storing
  /// them fails. Lines that fail to decode are skipped.
  Future<List<RawNotification>> drain() async {
    if (!supported) return const [];
    final lines = await _channel.invokeListMethod<String>('drain') ?? const [];
    return [for (final l in lines) ?_decode(l)];
  }

  /// Confirms that everything the last [drain] returned is stored.
  Future<void> ack() async {
    if (supported) await _channel.invokeMethod<void>('ack');
  }

  static RawNotification? _decode(String line) {
    try {
      return RawNotification.fromJson(jsonDecode(line) as Map<String, Object?>);
    } catch (_) {
      return null;
    }
  }

  /// Null until the user has chosen sources once.
  Future<Set<String>?> packages() async {
    if (!supported) return null;
    final list = await _channel.invokeListMethod<String>('getPackages');
    return list?.toSet();
  }

  Future<void> setPackages(Set<String> packages) =>
      _channel.invokeMethod<void>('setPackages', {'packages': packages.toList()});
}
