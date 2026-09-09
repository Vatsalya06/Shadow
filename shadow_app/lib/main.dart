import 'package:flutter/material.dart';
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
  // A saved SOS recording segment -> guardian delivery (MMS). Only fired for
  // active SOS sessions, never for casual manual recordings.
  Future<void> deliverToGuardians(String path) async {
    if (SosService.instance.phase != SosPhase.activated) return;
    await GuardianAlertService.instance.sendRecordingToGuardians(path);
  }

  SosService.instance
    ..onActivateAutoRecord = RecordingService.instance.startRecording
    ..onCompleteStopRecord = () async {
      final path = await RecordingService.instance.stopRecording();
      if (path != null && path.isNotEmpty) {
        await deliverToGuardians(path);
      }
    }
    ..onCancelDiscardRecord = RecordingService.instance.cancelRecording
    ..onSosActivated = ({required message, latitude, longitude}) =>
        GuardianAlertService.instance.alert(
          message: message,
          latitude: latitude,
          longitude: longitude,
        );
  RecordingService.instance.onSegmentSaved = deliverToGuardians;
  // Background duties: outbox flush while the process is alive + on resume.
  MonitorService.instance.start();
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