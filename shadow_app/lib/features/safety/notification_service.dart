import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  NotificationService._privateConstructor();
  static final NotificationService instance =
      NotificationService._privateConstructor();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  static const String channelId = 'shadow_checkin';
  static const String channelName = 'Safety check-ins';
  static const String channelDesc = 'Periodic safety check-in prompts';

  static const String fakeCallChannelId = 'shadow_fakecall';
  static const String fakeCallChannelName = 'Fake calls';
  static const String fakeCallChannelDesc =
      'Scheduled simulated incoming calls';

  void Function(String payload)? onNotificationTap;

  Future<void> initialize() async {
    if (_initialized) return;

    tzdata.initializeTimeZones();
    try {
      await _loadLocalTimezone();
    } catch (_) {}

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    final initSettings = InitializationSettings(android: androidInit);
    await _plugin.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (details) {
        final payload = details.payload;
        if (payload != null) onNotificationTap?.call(payload);
      },
    );

    // If the scheduled fake call surfaced the app, fire the payload once.
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true) {
      final payload = launch?.notificationResponse?.payload;
      if (payload != null) onNotificationTap?.call(payload);
    }
    _initialized = true;
  }

  /// IANA zone name provider; overridable in tests (plugin returns null on
  /// non-Android or on failure).
  Future<String?> Function() tzLocationProvider =
      _defaultTzLocationProvider;

  Future<void> _loadLocalTimezone() async {
    try {
      final name = await tzLocationProvider();
      if (name != null && name.isNotEmpty) {
        tz.setLocalLocation(tz.getLocation(name));
      }
    } catch (_) {
      // Fall back to tz.local (defaults to UTC).
    }
  }

  static Future<String?> _defaultTzLocationProvider() async {
    final info = await FlutterTimezone.getLocalTimezone();
    return info.identifier;
  }

  Future<bool> ensurePermission() async {
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      final status = await ph.Permission.notification.status;
      if (!status.isGranted) {
        final req = await ph.Permission.notification.request();
        return req.isGranted;
      }
    }
    return true;
  }

  Future<void> showCheckIn() async {
    const androidDetails = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDesc,
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
      playSound: true,
      enableVibration: true,
      styleInformation: BigTextStyleInformation(
        'SHADOW safety: tap "I\'m Safe" in the app to confirm you are okay.',
      ),
    );
    const details = NotificationDetails(android: androidDetails);
    await _plugin.show(
      1,
      'Safety check-in',
      'Are you safe? Confirm "I\'m Safe" in the SHADOW app.',
      details,
    );
  }

Future<void> showWarning() async {
    final androidDetails = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDesc,
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.alarm,
      color: Color(0xFFD32F2F),
      playSound: true,
      enableVibration: true,
      fullScreenIntent: true,
    );
    final details = NotificationDetails(android: androidDetails);
    await _plugin.show(
      2,
      'SHADOW — No response received',
      'Auto SOS will trigger soon unless you confirm you are safe.',
      details,
    );
  }

  /// Verification prompt fired by the anomaly engine before it escalates a
  /// safety state (route deviation / abnormal stop / missed check-in).
  Future<void> showAnomalyVerification(String reasonLabel) async {
    final androidDetails = AndroidNotificationDetails(
      'shadow_anomaly',
      'Anomaly verification',
      channelDescription: 'Ask the user to confirm safety before escalating',
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.reminder,
      color: Color(0xFFFF9800),
      playSound: true,
      enableVibration: true,
      styleInformation: BigTextStyleInformation(
        'SHADOW detected "$reasonLabel". Open the app and confirm you are '
        'safe — otherwise this will escalate.',
      ),
    );
    final details = NotificationDetails(android: androidDetails);
    await _plugin.show(
      3,
      'SHADOW — verify you are safe',
      'Detected "$reasonLabel". Tap Open and confirm "I\'m safe".',
      details,
    );
  }

  Future<void> showCloudStorageFull() async {
    final androidDetails = AndroidNotificationDetails(
      'shadow_cloud',
      'Cloud backup',
      channelDescription: 'Cloud backup status and storage alerts',
      importance: Importance.max,
      priority: Priority.high,
      category: AndroidNotificationCategory.status,
      color: Color(0xFFD32F2F),
      playSound: true,
      enableVibration: true,
      styleInformation: BigTextStyleInformation(
        'Supabase cloud storage is full. Delete old recordings in your bucket to resume automatic SOS uploads and guardian links.',
      ),
    );
    final details = NotificationDetails(android: androidDetails);
    await _plugin.show(
      4,
      'SHADOW cloud storage full',
      'Tap to view stored cloud recordings and delete some to free storage.',
      details,
      payload: 'cloud_storage_full',
    );
  }

  Future<void> cancelAll() async {
    await _plugin.cancelAll();
  }

  // ==============================
  // FAKE-CALL SCHEDULING
  // ==============================

  /// Payload format: `fake_call:<notificationId>:<callerName>`. The scheduler
  /// derives the schedule id from the notification id (baseId offset).
  static String fakeCallPayload(int notificationId, String callerName) =>
      'fake_call:$notificationId:$callerName';

  /// Whether exact alarms are currently granted (Android 12+).
  Future<bool> canScheduleExact() async {
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await android?.canScheduleExactNotifications() ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system exact-alarm settings page (returns null if the
  /// platform/plugin cannot handle the request).
  Future<bool?> requestExactAlarms() async {
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await android?.requestExactAlarmsPermission();
    } catch (_) {
      return null;
    }
  }

  Future<void> scheduleFakeCall({
    required int id,
    required String callerName,
    required DateTime fireAt,
    bool repeatDaily = false,
  }) async {
    // Exact alarms fire on time; inexact ones can be batched/delayed by
    // minutes under Doze, which read as "scheduling is broken".
    final exact = await canScheduleExact();
    await _plugin.zonedSchedule(
      id,
      'Incoming call',
      '$callerName is calling…',
      tz.TZDateTime.from(fireAt, tz.local),
      _fakeCallDetails,
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: repeatDaily ? DateTimeComponents.time : null,
      payload: fakeCallPayload(id, callerName),
    );
  }

  Future<void> cancelFakeCall(int id) async {
    await _plugin.cancel(id);
  }

  static const NotificationDetails _fakeCallDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      fakeCallChannelId,
      fakeCallChannelName,
      channelDescription: fakeCallChannelDesc,
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.call,
      fullScreenIntent: true,
      playSound: true,
      enableVibration: true,
      color: Color(0xFF2E7D32),
    ),
  );
}