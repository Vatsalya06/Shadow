import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/navigator_key.dart';
import 'core/auth/auth_service.dart';
import 'core/session/session_service.dart';
import 'features/fake_call/fake_call_scheduler.dart';
import 'features/fake_call/fake_call_screen.dart';
import 'features/safety/anomaly/anomaly_service.dart';
import 'features/safety/monitor_service.dart';
import 'features/safety/notification_service.dart';
import 'features/settings/cloud_recordings_screen.dart';
import 'features/sos/cloud_account_service.dart';
import 'data/database/database_helper.dart';
import 'features/sos/cloud_config_service.dart';
import 'features/sos/guardian_alert_service.dart';
import 'features/sos/low_battery_alert.dart';
import 'features/sos/recording_delivery_service.dart';
import 'features/sos/recording_service.dart';
import 'features/sos/sos_service.dart';
import 'features/sos/voiceprint/voiceprint_service.dart';

export 'app/app.dart' show ShadowApp;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ---- SOS module service wiring -----------------------------------------
  // Load runtime-editable cloud settings before any delivery can happen.
  await AuthService.instance.initialize();
  await SosService.instance.loadDuressFakeOff();
  await CloudConfigService.instance.initialize();
  await CloudAccountService.instance.initialize();
  RecordingDeliveryService.instance.applyCloudConfig();
  // One-time cleanup of the removed email-recordings feature: drop any
  // queued 'email' outbox rows and its stored SMTP preferences.
  try {
    await DatabaseHelper.instance.purgeEmailOutbox();
    final prefs = await SharedPreferences.getInstance();
    for (final key in const [
      'email_smtp_host', 'email_smtp_port', 'email_smtp_ssl',
      'email_smtp_username', 'email_from', 'email_to',
    ]) {
      await prefs.remove(key);
    }
  } catch (_) {}
  await NotificationService.instance.initialize();
  NotificationService.instance.onNotificationTap = (payload) {
    if (payload == 'cloud_storage_full') {
      final navigator = appNavigatorKey.currentState;
      navigator?.push(
        MaterialPageRoute(builder: (_) => const CloudRecordingsScreen()),
      );
      return;
    }
    FakeCallScheduler.instance.handleNotificationPayload(payload);
  };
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
    ..onRequestQuickEvidence = () async {
      RecordingService.instance.requestQuickFirstSegment();
    }
    ..onRequestTimedFirstSegment = () async {
      // 1st segment finalizes after 5 min -> upload + signed-link SMS (2nd SMS).
      RecordingService.instance.requestTimedFirstSegment(
        duration: const Duration(minutes: 5),
      );
    }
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
  // Guardian call ended (either side hung up) or started: re-assert SOS
  // recording so a call ending never leaves the SOS without evidence.
  const MethodChannel('shadow/service').setMethodCallHandler((call) async {
    if (call.method == 'onCallEnded') {
      await RecordingService.instance.ensureSosRecording();
    }
  });
  // Background duties: outbox flush while the process is alive + on resume.
  await VoiceprintService.instance.initialize();
  MonitorService.instance.start();
  MonitorService.instance.onResumed = () {
    VoiceprintService.instance.resumeIfEnabled();
    RecordingService.instance.ensureSosRecording();
  };
  // Deliver any native SOS segments left behind by a previous session
  // (app was closed mid-SOS); runs in the background, never blocks launch.
  RecordingService.instance.scanNativeSegmentsOnLaunch();
  // Resume background voice-SOS listening if it was enabled in a prior
  // session (the native mic foreground service keeps it alive off-screen).
  await VoiceprintService.instance.resumeIfEnabled();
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
