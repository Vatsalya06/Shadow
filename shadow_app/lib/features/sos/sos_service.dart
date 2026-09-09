import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../../data/database/database_helper.dart';
import '../../data/models/activity_log.dart';
import '../../data/models/sos_log.dart';

enum SosPhase { inactive, activated, completed }

class SosService extends ChangeNotifier {
  SosService._privateConstructor();
  static final SosService instance = SosService._privateConstructor();

  SosPhase _phase = SosPhase.inactive;
  SosLog? _activeLog;
  double? _lastLatitude;
  double? _lastLongitude;

  Future<Position?> Function() _locationProvider = _defaultLocation;

  @visibleForTesting
  set locationProvider(Future<Position?> Function() provider) {
    _locationProvider = provider;
  }

  // Production hooks wired from main(). Kept as injectable fields so unit
  // tests can run SosService without a camera/microphone stack.
  Future<void> Function()? onActivateAutoRecord;

  Future<void> Function()? onCompleteStopRecord;

  Future<void> Function()? onCancelDiscardRecord;

  /// Fired right after SOS activation; main() wires this to the offline
  /// guardian-alert service (SMS to contacts + auto-dial).
  Future<void> Function({
    required String message,
    required double? latitude,
    required double? longitude,
  })?
  onSosActivated;

  Future<void> _safeRun(Future<void> Function()? action) async {
    if (action == null) return;
    try {
      await action();
    } catch (_) {}
  }

  SosPhase get phase => _phase;
  SosLog? get activeLog => _activeLog;
  double? get lastLatitude => _lastLatitude;
  double? get lastLongitude => _lastLongitude;

  static Future<Position?> _defaultLocation() async {
    return Future<Position?>.sync(() async {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return null;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }

      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 5),
        ),
      );
    }).timeout(const Duration(seconds: 8), onTimeout: () => null);
  }

  Future<bool> activateSOS({String? message}) async {
    if (_phase == SosPhase.activated) return false;

    final timestamp = DateTime.now();
    final position = await _locationProvider();
    _lastLatitude = position?.latitude;
    _lastLongitude = position?.longitude;

    final log = SosLog(
      timestamp: timestamp,
      latitude: position?.latitude,
      longitude: position?.longitude,
      message: message,
      status: SosStatus.activated,
    );

    final db = DatabaseHelper.instance;
    final id = await db.insertSosLog(log);
    _activeLog = log.copyWith(id: id);
    _phase = SosPhase.activated;

    await _logActivity(
      'sos',
      'SOS activated at ${log.timestamp.toIso8601String()}',
    );
    notifyListeners();
    await _safeRun(() {
      final alert = onSosActivated;
      if (alert == null) return Future<void>.value();
      return alert(
        message: message ?? 'SOS activated',
        latitude: position?.latitude,
        longitude: position?.longitude,
      );
    });
    await _safeRun(onActivateAutoRecord);
    return true;
  }

  Future<bool> completeSOS() async {
    if (_phase != SosPhase.activated || _activeLog == null) return false;

    final updated = _activeLog!.copyWith(status: SosStatus.completed);
    await DatabaseHelper.instance.updateSosLog(updated);
    _activeLog = updated;
    _phase = SosPhase.completed;

    await _logActivity('sos', 'SOS completed');
    notifyListeners();
    await _safeRun(onCompleteStopRecord);
    return true;
  }

  Future<bool> cancelSOS() async {
    if (_phase != SosPhase.activated || _activeLog == null) return false;

    final updated = _activeLog!.copyWith(status: SosStatus.cancelled);
    await DatabaseHelper.instance.updateSosLog(updated);
    _activeLog = updated;
    _phase = SosPhase.completed;

    await _logActivity('sos', 'SOS cancelled by user');
    notifyListeners();
    await _safeRun(onCancelDiscardRecord);
    return true;
  }

  Future<void> _logActivity(String type, String detail) async {
    await DatabaseHelper.instance.insertActivityLog(
      ActivityLog(type: type, detail: detail),
    );
  }

  Future<void> setRecordingPath(String path) async {
    if (_activeLog == null || _phase != SosPhase.activated) return;

    final updated = _activeLog!.copyWith(recordingPath: path);
    await DatabaseHelper.instance.updateSosLog(updated);
    _activeLog = updated;
    notifyListeners();
  }

  Future<List<SosLog>> getAllSosLogs() async {
    return DatabaseHelper.instance.getAllSosLogs();
  }

  void reset() {
    _phase = SosPhase.inactive;
    _activeLog = null;
    notifyListeners();
  }
}
