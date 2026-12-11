import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  /// Duress mode: the UI shows a fake "SOS off" screen while the real SOS
  /// (phase/recordings/delivery) continues in the background. Persisted so
  /// the fake screen survives navigation; cleared only by the safe password
  /// (via complete/cancel) — never by the duress password.
  static const String _keyDuressFakeOff = 'sos_duress_fake_off';
  bool _duressFakeOff = false;
  bool get duressFakeOff => _duressFakeOff;

  Future<void> loadDuressFakeOff() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _duressFakeOff = prefs.getBool(_keyDuressFakeOff) ?? false;
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setDuressFakeOff(bool value) async {
    _duressFakeOff = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyDuressFakeOff, value);
    } catch (_) {}
  }

  /// Reconciles in-memory state with persisted state on a cold reopen.
  ///
  /// [_phase]/[_activeLog] are memory-only, so if the app was killed
  /// mid-SOS the DB still holds an `activated` log while the UI would
  /// otherwise restart at inactive (and a persisted duress flag would make
  /// the banner falsely claim the SOS was resolved). Restores the latest
  /// activated log if one exists; otherwise clears a stale duress flag.
  /// No-ops silently when the DB is unavailable (e.g. in tests).
  Future<void> restoreActiveSos() async {
    await loadDuressFakeOff();
    try {
      final logs = await DatabaseHelper.instance.getAllSosLogs();
      SosLog? latestActivated;
      for (final log in logs) {
        if (log.status != SosStatus.activated) continue;
        if (latestActivated == null ||
            log.timestamp.isAfter(latestActivated.timestamp)) {
          latestActivated = log;
        }
      }
      if (latestActivated != null) {
        if (_phase != SosPhase.activated ||
            _activeLog?.id != latestActivated.id) {
          _activeLog = latestActivated;
          _phase = SosPhase.activated;
          notifyListeners();
        }
        return;
      }
    } catch (_) {
      return;
    }
    if (_duressFakeOff) {
      await setDuressFakeOff(false);
    }
  }

  Future<Position?> Function() _locationProvider = _defaultLocation;

  @visibleForTesting
  set locationProvider(Future<Position?> Function() provider) {
    _locationProvider = provider;
  }

  // Production hooks wired from main(). Kept as injectable fields so unit
  // tests can run SosService without a camera/microphone stack.
  Future<void> Function()? onActivateAutoRecord;

  /// Fired before [onActivateAutoRecord] when the caller wants a very short
  /// first recording segment, so guardians receive the video link within
  /// seconds instead of waiting for a full 10-minute segment.
  Future<void> Function()? onRequestQuickEvidence;

  /// Fired before [onActivateAutoRecord] to request a timed first segment
  /// (default 5 minutes) so the cloud link SMS is sent while SOS continues.
  Future<void> Function()? onRequestTimedFirstSegment;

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

  /// Refreshes the cached fix without changing SOS state, so follow-up
  /// guardian messages carry the most recent (live) location.
  Future<void> refreshLocation() async {
    try {
      final position = await _locationProvider();
      if (position == null) return;
      _lastLatitude = position.latitude;
      _lastLongitude = position.longitude;
      notifyListeners();
    } catch (_) {}
  }

  /// Requests location access while the app is foregrounded, before a
  /// background voice-SOS event may need to include a location in its alert.
  Future<bool> requestLocationAccess() async {
    if (!await Geolocator.isLocationServiceEnabled()) return false;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    return permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse;
  }

  static Future<Position?> _defaultLocation() async {
    return Future<Position?>.sync(() async {
      try {
        if (!await Geolocator.isLocationServiceEnabled()) {
          return await Geolocator.getLastKnownPosition();
        }

        var permission = await Geolocator.checkPermission();
        if (permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        if (permission == LocationPermission.denied ||
            permission == LocationPermission.deniedForever) {
          return await Geolocator.getLastKnownPosition();
        }

        try {
          return await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.medium,
              timeLimit: Duration(seconds: 5),
            ),
          );
        } catch (_) {
          // A fresh fix can fail indoors or on a weak signal; a slightly stale
          // fix is far better than sending the SOS with no location at all.
          return await Geolocator.getLastKnownPosition();
        }
      } catch (_) {
        return null;
      }
    }).timeout(const Duration(seconds: 8), onTimeout: () => null);
  }

  /// [quickEvidence] makes the recorder finalize a short first segment so the
  /// guardian video link goes out within seconds (used by missed check-in and
  /// voice-triggered SOS). Normal SOS uses a 5-minute first segment so the
  /// cloud-link SMS goes out automatically while recording continues.
  Future<bool> activateSOS({
    String? message,
    bool quickEvidence = false,
  }) async {
    if (_phase == SosPhase.activated) return false;

    final timestamp = DateTime.now();
    Position? position;
    try {
      position = await _locationProvider();
    } catch (_) {
      position = null;
    }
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
    if (quickEvidence) {
      await _safeRun(onRequestQuickEvidence);
    } else {
      await _safeRun(onRequestTimedFirstSegment);
    }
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
    await setDuressFakeOff(false);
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
    await setDuressFakeOff(false);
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
    _duressFakeOff = false;
    notifyListeners();
  }
}
