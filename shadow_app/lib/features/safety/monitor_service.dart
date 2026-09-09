import 'dart:async';

import 'package:flutter/widgets.dart';

import '../sos/guardian_alert_service.dart';
import '../sos/low_battery_alert.dart';

/// Background duties that must tick while the process is alive:
///  1. Flush the guardian outbox regularly so queued SOS SMS/recordings go
///     out automatically once signal returns.
///  2. Low-battery guardian status once per low-battery episode (with ETA).
///  3. Run both again immediately when the app returns to the foreground.
/// The Android foreground service (ShadowMonitorService) keeps the process
/// resident so these timers keep running while other apps are in use.
class MonitorService with WidgetsBindingObserver {
  MonitorService._privateConstructor();
  static final MonitorService instance = MonitorService._privateConstructor();

  static const Duration flushInterval = Duration(seconds: 30);

  Timer? _timer;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(flushInterval, (_) => tick());
  }

  /// One monitoring pass; failures never escape into the UI/timer.
  Future<void> tick() async {
    try {
      await GuardianAlertService.instance.flushOutbox();
    } catch (_) {}
    try {
      await LowBatteryAlert.instance.poll();
    } catch (_) {}
  }

  @override
  Future<void> didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state == AppLifecycleState.resumed) {
      await tick();
    }
  }

  void dispose() {
    if (!_started) return;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _timer = null;
    _started = false;
  }
}