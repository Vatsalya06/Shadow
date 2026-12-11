import 'dart:async';

import 'package:flutter/widgets.dart';

import '../sos/guardian_alert_service.dart';
import '../sos/low_battery_alert.dart';
import '../sos/recording_delivery_service.dart';
import '../sos/sos_service.dart';
import 'risk/high_risk_zone_monitor.dart';

/// Background duties that must tick while the process is alive:
///  1. Flush the guardian outbox regularly so queued SOS SMS/recordings go
///     out automatically once signal returns.
///  2. Low-battery guardian status once per low-battery episode (with ETA).
///  3. Crime-risk heatmap check: guardian alert once per High/Critical zone
///     episode + safe-route warning while a destination is set.
///  4. Run all of the above again immediately on app foreground.
/// The Android foreground service (ShadowMonitorService) keeps the process
/// resident so these timers keep running while other apps are in use.
class MonitorService with WidgetsBindingObserver {
  MonitorService._privateConstructor();
  static final MonitorService instance = MonitorService._privateConstructor();

  static const Duration flushInterval = Duration(seconds: 30);

  Timer? _timer;
  bool _started = false;

  /// Called on every app-foreground transition (used to resume background
  /// voice-SOS listening if the user had it enabled).
  VoidCallback? onResumed;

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
      await RecordingDeliveryService.instance.flushPending();
    } catch (_) {}
    try {
      await LowBatteryAlert.instance.poll();
    } catch (_) {}
    try {
      await HighRiskZoneMonitor.instance.poll();
    } catch (_) {}
    // Keep the cached fix fresh while an SOS is live so the next guardian
    // message (e.g. a recording link) carries the current location.
    if (SosService.instance.phase == SosPhase.activated) {
      try {
        await SosService.instance.refreshLocation();
      } catch (_) {}
    }
  }

  @override
  Future<void> didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state == AppLifecycleState.resumed) {
      await tick();
      try {
        onResumed?.call();
      } catch (_) {}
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