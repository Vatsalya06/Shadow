import 'package:flutter/foundation.dart';

import '../../data/database/database_helper.dart';
import '../../data/models/activity_log.dart';
import '../safety/notification_service.dart';
import 'fake_call_schedule.dart';

/// Thin seam around the notification plugin so scheduler logic is unit
/// testable without a platform.
abstract class FakeCallBackend {
  Future<void> schedule({
    required int id,
    required String callerName,
    required DateTime fireAt,
    bool repeatDaily = false,
  });

  Future<void> cancel(int id);
  Future<void> cancelAll();
}

class NotificationBackend implements FakeCallBackend {
  @override
  Future<void> schedule({
    required int id,
    required String callerName,
    required DateTime fireAt,
    bool repeatDaily = false,
  }) {
    return NotificationService.instance.scheduleFakeCall(
      id: id,
      callerName: callerName,
      fireAt: fireAt,
      repeatDaily: repeatDaily,
    );
  }

  @override
  Future<void> cancel(int id) {
    return NotificationService.instance.cancelFakeCall(id);
  }

  @override
  Future<void> cancelAll() async {
    final schedules = await DatabaseHelper.instance.getAllFakeCallSchedules();
    for (final s in schedules) {
      final id = s.id;
      if (id == null) continue;
      await NotificationService.instance.cancelFakeCall(
        FakeCallScheduler.baseId + id,
      );
    }
  }
}

/// Manages on-device fake-call schedules and their OS notifications.
class FakeCallScheduler extends ChangeNotifier {
  FakeCallScheduler._privateConstructor();
  static final FakeCallScheduler instance =
      FakeCallScheduler._privateConstructor();

  static const int baseId = 500;

  FakeCallBackend backend = NotificationBackend();
  List<FakeCallSchedule> _schedules = [];
  bool _ready = false;
  String? _pendingCaller;

  /// Set by main() to navigate to the fake-call screen when a scheduled call
  /// fires (full-screen intent opens the app).
  VoidCallback? onLaunchRequested;

  List<FakeCallSchedule> get schedules => List.unmodifiable(_schedules);
  bool get ready => _ready;

  /// Clears in-memory state (tests only; the OS alarms are handled by
  /// [rescheduleAll]).
  @visibleForTesting
  void resetForTest() {
    _schedules = [];
    _pendingCaller = null;
    _ready = false;
  }

  /// Loads persisted schedules and re-arms the OS alarms.
  Future<void> initialize() async {
    _schedules = await DatabaseHelper.instance.getAllFakeCallSchedules();
    _ready = true;
    await rescheduleAll();
    notifyListeners();
  }

  Future<void> addSchedule(FakeCallSchedule schedule) async {
    final id = await DatabaseHelper.instance.insertFakeCallSchedule(schedule);
    _schedules = [
      schedule.copyWith(id: id),
      ..._schedules.where((s) => s.id != id),
    ];
    await _logActivity('fake_call', 'Schedule added: ${schedule.describe}');
    await rescheduleAll();
    notifyListeners();
  }

  Future<void> updateSchedule(FakeCallSchedule schedule) async {
    await DatabaseHelper.instance.updateFakeCallSchedule(schedule);
    _schedules = [
      for (final s in _schedules) s.id == schedule.id ? schedule : s,
    ];
    await _logActivity('fake_call', 'Schedule updated: ${schedule.describe}');
    await rescheduleAll();
    notifyListeners();
  }

  Future<void> removeSchedule(int id) async {
    await DatabaseHelper.instance.deleteFakeCallSchedule(id);
    _schedules = _schedules.where((s) => s.id != id).toList();
    await backend.cancel(baseId + id);
    await _logActivity('fake_call', 'Schedule removed (id $id)');
    await rescheduleAll();
    notifyListeners();
  }

  Future<void> toggleSchedule(FakeCallSchedule schedule, bool enabled) async {
    // Re-enabling a fired "once" schedule must clear lastTriggeredAt, or
    // nextFireTime stays null forever and the call never rings again.
    await updateSchedule(schedule.copyWith(
      enabled: enabled,
      clearLastTriggered: enabled && schedule.mode == FakeCallMode.once,
    ));
  }

  /// Marks a fired call: records when it rang, disables "once" schedules,
  /// and re-arms the next occurrence for interval schedules.
  Future<void> markTriggered(int id) async {
    final index = _schedules.indexWhere((s) => s.id == id);
    if (index < 0) return;
    final fired = _schedules[index];
    final isOnce = fired.mode == FakeCallMode.once;
    final updated = fired.copyWith(
      lastTriggeredAt: DateTime.now(),
      enabled: isOnce ? false : fired.enabled,
    );
    _schedules = [..._schedules]..[index] = updated;
    await DatabaseHelper.instance.updateFakeCallSchedule(updated);
    await _logActivity(
      'fake_call',
      isOnce
          ? 'Once-off fake call delivered (id $id)'
          : 'Fake call rang (id $id), next scheduled',
    );
    await rescheduleAll();
    notifyListeners();
  }

  /// Recomputes every enabled schedule and re-arms the OS alarms.
  Future<void> rescheduleAll() async {
    await backend.cancelAll();
    final now = DateTime.now();
    for (final schedule in _schedules) {
      if (!schedule.enabled) continue;
      final id = schedule.id;
      if (id == null) continue;
      final next = FakeCallSchedule.nextFireTime(schedule: schedule, now: now);
      if (next == null) continue; // a "once" call that already fired
      await backend.schedule(
        id: baseId + id,
        callerName: schedule.callerName,
        fireAt: next,
        repeatDaily: schedule.mode == FakeCallMode.daily,
      );
    }
  }

  /// Called by the notification tap handler for payload
  /// `fake_call:<notificationId>:<callerName>`.
  Future<void> handleNotificationPayload(String payload) async {
    final parts = payload.split(':');
    if (parts.length < 3 || parts[0] != 'fake_call') return;
    final notificationId = int.tryParse(parts[1]);
    final scheduleId = notificationId == null ? null : notificationId - baseId;
    final caller = parts.sublist(2).join(':');
    if (scheduleId != null) await markTriggered(scheduleId);
    _pendingCaller = caller;
    onLaunchRequested?.call();
  }

  /// Consumed by FakeCallScreen on entry to auto-start an incoming call.
  String? takePendingCaller() {
    final caller = _pendingCaller;
    _pendingCaller = null;
    return caller;
  }

  Future<void> _logActivity(String type, String detail) async {
    await DatabaseHelper.instance.insertActivityLog(
      ActivityLog(type: type, detail: detail),
    );
  }
}
