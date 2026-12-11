import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../data/database/database_helper.dart';
import '../../data/models/activity_log.dart';
import '../sos/sos_service.dart';
import 'notification_service.dart';

enum CheckinPhase {
  idle,
  waiting,
  checking,
  graceExpired,
  autoSosTriggered,
}

class SafetyService extends ChangeNotifier {
  SafetyService._privateConstructor();
  static final SafetyService instance = SafetyService._privateConstructor();

  Duration _interval = const Duration(seconds: 30);
  Duration _gracePeriod = const Duration(seconds: 15);

  bool _travelingMode = false;
  CheckinPhase _phase = CheckinPhase.idle;
  Timer? _intervalTimer;
  Timer? _graceTimer;
  DateTime? _startedAt;
  DateTime? _lastRespondedAt;
  DateTime? _checkInDueAt;
  DateTime? _autoSosAt;

  bool get travelingMode => _travelingMode;
  CheckinPhase get phase => _phase;
  Duration get interval => _interval;
  Duration get gracePeriod => _gracePeriod;
  DateTime? get startedAt => _startedAt;
  DateTime? get lastRespondedAt => _lastRespondedAt;
  DateTime? get checkInDueAt => _checkInDueAt;
  DateTime? get autoSosAt => _autoSosAt;

  void updateSettings({
    Duration? interval,
    Duration? gracePeriod,
  }) {
    if (interval != null && interval >= const Duration(seconds: 5)) {
      _interval = interval;
    }
    if (gracePeriod != null && gracePeriod >= const Duration(seconds: 3)) {
      _gracePeriod = gracePeriod;
    }
    if (_travelingMode && _phase == CheckinPhase.waiting) {
      _armCheckIn();
    }
    notifyListeners();
  }

  Future<void> startTravelingMode() async {
    if (_travelingMode) return;

    try {
      await NotificationService.instance.ensurePermission();
    } catch (_) {}
    // Background monitoring needs "all the time" location; ask when the
    // feature that uses it turns on, not at cold start.
    try {
      final loc = await Permission.location.request();
      if (loc.isGranted) {
        await Permission.locationAlways.request();
        await _startMonitorService();
      }
    } catch (_) {}
    _travelingMode = true;
    _startedAt = DateTime.now();
    _logActivity('safety', 'Traveling mode ON');
    await _armCheckIn();
    notifyListeners();
  }

  Future<void> stopTravelingMode() async {
    if (!_travelingMode) return;

    _cancelTimers();
    _travelingMode = false;
    _phase = CheckinPhase.idle;
    _checkInDueAt = null;
    _autoSosAt = null;
    try {
      await NotificationService.instance.cancelAll();
    } catch (_) {}
    _logActivity('safety', 'Traveling mode OFF');
    notifyListeners();
  }

  /// Starts the native foreground service that keeps monitoring alive in the
  /// background. Requires location permission to be already granted.
  static const _serviceChannel = MethodChannel('shadow/service');

  Future<void> _startMonitorService() async {
    try {
      await _serviceChannel.invokeMethod('startMonitorService');
    } catch (_) {}
  }

  Future<void> markSafe() async {
    if (!_travelingMode || _phase == CheckinPhase.idle) return;

    _lastRespondedAt = DateTime.now();
    _logActivity('safety',
        'Check-in answered SAFE at ${_lastRespondedAt!.toIso8601String()}');
    await _armCheckIn();
    try {
      await NotificationService.instance.cancelAll();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _armCheckIn() async {
    _cancelTimers();
    _phase = CheckinPhase.waiting;
    _checkInDueAt = DateTime.now().add(_interval);
    _intervalTimer = Timer(_interval, _onIntervalElapsed);
    notifyListeners();
  }

  Future<void> _onIntervalElapsed() async {
    _phase = CheckinPhase.checking;
    _checkInDueAt = null;
    _logActivity('safety', 'Check-in timer expired, prompt sent');
    try {
      await NotificationService.instance.showCheckIn();
    } catch (_) {}
    _graceTimer = Timer(_gracePeriod, _onGraceExpired);
    notifyListeners();
  }

  Future<void> _onGraceExpired() async {
    _phase = CheckinPhase.graceExpired;
    _logActivity('safety', 'Grace period expired without response');
    try {
      await NotificationService.instance.showWarning();
    } catch (_) {}
    _autoSosAt = DateTime.now().add(const Duration(seconds: 8));
    _graceTimer = Timer(const Duration(seconds: 8), _triggerAutoSos);
    notifyListeners();
  }

  Future<void> _triggerAutoSos() async {
    if (!_travelingMode) return;
    _phase = CheckinPhase.autoSosTriggered;
    _autoSosAt = DateTime.now();
    _logActivity('safety', 'AUTO SOS triggered from missed check-in');

    await SosService.instance.activateSOS(
      message: 'Auto SOS (check-in missed)',
      quickEvidence: true,
    );

    notifyListeners();
  }

  void _cancelTimers() {
    _intervalTimer?.cancel();
    _intervalTimer = null;
    _graceTimer?.cancel();
    _graceTimer = null;
  }

  Future<void> _logActivity(String type, String detail) async {
    await DatabaseHelper.instance
        .insertActivityLog(ActivityLog(type: type, detail: detail));
  }

  @override
  void dispose() {
    _cancelTimers();
    super.dispose();
  }
}