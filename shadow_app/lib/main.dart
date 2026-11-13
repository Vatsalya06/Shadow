import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/navigator_key.dart';
import 'core/session/session_service.dart';
import 'features/fake_call/fake_call_scheduler.dart';
import 'features/fake_call/fake_call_screen.dart';
import 'features/safety/anomaly/anomaly_service.dart';
import 'features/safety/monitor_service.dart';
import 'features/safety/notification_service.dart';
import 'features/sos/guardian_alert_service.dart';
import 'features/sos/low_battery_alert.dart';
import 'features/sos/recording_delivery_service.dart';
import 'features/sos/recording_service.dart';
import 'features/sos/sos_service.dart';

export 'app/app.dart' show ShadowApp;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ---- SOS module service wiring -----------------------------------------
  await NotificationService.instance.initialize();
  NotificationService.instance.onNotificationTap =
      FakeCallScheduler.instance.handleNotificationPayload;
  FakeCallScheduler.instance.onLaunchRequested = () {
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) return;
    navigator.push(
      MaterialPageRoute(builder: (_) => const FakeCallScreen(autostart: true)),
    );
  };
  // AnomalyService constructor already bridges engine -> notifications/SOS.
  AnomalyService.instance;
  // A saved SOS segment -> public gallery + cloud upload + signed SMS link to
  // guardians. Only fired for active SOS sessions, never for casual manual
  // recordings. Failures stay in the local delivery queue and are retried.
  Future<void> deliverSegment(
    String path, {
    bool allowCompleted = false,
  }) async {
    if (!allowCompleted && SosService.instance.phase != SosPhase.activated) {
      return;
    }
    final capture = RecordingService.instance.lastCompletedSegment;
    final matches = capture != null && capture.path == path;
    await RecordingDeliveryService.instance.deliverSegment(
      path,
      segmentNumber: matches ? capture.segmentNumber : null,
      startedAt: matches ? capture.startedAt : null,
      endedAt: matches ? capture.endedAt : null,
      allowCompleted: allowCompleted,
    );
  }

  SosService.instance
    ..onActivateAutoRecord = RecordingService.instance.startRecording
    ..onCompleteStopRecord = () async {
      final path = await RecordingService.instance.stopRecording();
      if (path != null && path.isNotEmpty) {
        await deliverSegment(path, allowCompleted: true);
      }
    }
    ..onCancelDiscardRecord = RecordingService.instance.cancelRecording
    ..onSosActivated = ({required message, latitude, longitude}) =>
        GuardianAlertService.instance.alert(
          message: message,
          latitude: latitude,
          longitude: longitude,
        );
  RecordingService.instance.onSegmentSaved = deliverSegment;
  // Background duties: outbox flush while the process is alive + on resume.
  MonitorService.instance.start();
  try {
    // Restart the foreground monitor service if location was already granted
    // in a previous session (the native side checks the actual permission).
    const MethodChannel('shadow/service')
        .invokeMethod('startMonitorService');
  } catch (_) {}
  await GuardianAlertService.instance.refreshPendingCount();
  await LowBatteryAlert.instance.refreshDestinationCache();
  await FakeCallScheduler.instance.initialize();
  try {
    await NotificationService.instance.ensurePermission();
  } catch (_) {}

  // ---- App shell entry ---------------------------------------------------
  final prefs = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [
        sessionServiceProvider.overrideWithValue(SessionService(prefs)),
      ],
      child: const ShadowApp(),
    ),
  );
}