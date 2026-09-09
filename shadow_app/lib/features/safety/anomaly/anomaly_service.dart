import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../data/database/database_helper.dart';
import '../../../data/models/activity_log.dart';
import '../notification_service.dart';
import '../../sos/sos_service.dart';
import 'anomaly_engine.dart';
import 'anomaly_models.dart';
import 'location_monitor.dart';

/// Owns the [LocationMonitor] + [AnomalyEngine] pair for one monitoring
/// session and bridges engine events to the rest of the app:
///   verification prompt  -> notification
///   critical / explicit  -> [SosService.activateSOS]
/// Engine events are fire-and-forget async (never awaited from listeners).
class AnomalyService extends ChangeNotifier {
  AnomalyService._privateConstructor() {
    _engine.onVerificationRequired = _onVerificationRequired;
    _engine.onCriticalSos = _onCriticalSos;
  }

  static final AnomalyService instance = AnomalyService._privateConstructor();

  final AnomalyEngine _engine = AnomalyEngine();
  final LocationMonitor _monitor = LocationMonitor();

  bool _monitoring = false;
  DateTime? _startedAt;
  double? _destinationLat;
  double? _destinationLng;

  bool get monitoring => _monitoring;
  DateTime? get startedAt => _startedAt;
  double? get destinationLatitude => _destinationLat;
  double? get destinationLongitude => _destinationLng;

  AnomalyEngine get engine => _engine;
  LocationMonitor get monitor => _monitor;

  Future<void> startMonitoring({
    double? destinationLatitude,
    double? destinationLongitude,
  }) async {
    if (_monitoring) return;

    _destinationLat = destinationLatitude;
    _destinationLng = destinationLongitude;

    _engine.reset();
    _engine.addListener(_notify);

    _monitor
      ..setDestination(destinationLatitude, destinationLongitude)
      ..onObservation = _onObservation
      ..start();

    _monitoring = true;
    _startedAt = DateTime.now();
    await _logActivity(
        'anomaly', 'Anomaly monitoring ON (GPS foreground polling)');
    notifyListeners();
  }

  Future<void> stopMonitoring() async {
    if (!_monitoring) return;
    await _monitor.stop();
    _monitor.onObservation = null;
    _engine.removeListener(_notify);
    _engine.reset();
    _monitoring = false;
    _startedAt = null;
    await _logActivity('anomaly', 'Anomaly monitoring OFF');
    notifyListeners();
  }

  void setDestination(double? latitude, double? longitude) {
    _destinationLat = latitude;
    _destinationLng = longitude;
    _monitor.setDestination(latitude, longitude);
  }

  void _onObservation(AnomalyObservation observation) {
    _logObservation(observation);
    _engine.ingest(observation);
  }

  void _notify() {
    notifyListeners();
  }

  /// Feed in the result of a safety check-in performed inside the app.
  void ingestCheckIn({required bool confirmedSafe}) {
    _engine.ingest(CheckInObservation(
      answeredOnTime: true,
      confirmedSafe: confirmedSafe,
    ));
  }

  /// Explicit SOS from the panic button or voice safe word.
  void ingestExplicitSos({required String reason}) {
    _engine.ingest(ExplicitSosObservation(reason: reason));
  }

  void setManualOverride(bool enabled) {
    _engine.setManualOverride(enabled);
  }

  void resolveVerification({required bool confirmedSafe}) {
    _engine.resolveVerification(confirmedSafe: confirmedSafe);
  }

  Future<void> _onVerificationRequired(SafetyLevel from, ExplanationId why) async {
    await _logActivity(
        'anomaly',
        'Verification required before $from (${why.label})');
    try {
      await NotificationService.instance.ensurePermission();
      await NotificationService.instance.showAnomalyVerification(why.label);
    } catch (_) {}
  }

  Future<void> _onCriticalSos(ExplanationId why) async {
    await _logActivity('anomaly', 'CRITICAL triggered by ${why.label}');
    try {
      await SosService.instance.activateSOS(
        message: 'Anomaly critical — ${why.label}',
      );
    } catch (_) {}
  }

  void _logObservation(AnomalyObservation observation) {
    final detail = switch (observation) {
      LocationObservation(:final offRouteMeters, :final moving, :final headingWanderDeg) =>
        'GPS ${moving ? 'moving' : 'stopped'} '
            'offRoute=${offRouteMeters.toStringAsFixed(0)}m '
            'wander=${headingWanderDeg.toStringAsFixed(0)}°',
      StationaryObservation(:final stationarySeconds) =>
        'Stationary ${stationarySeconds}s (stop detection)',
      CheckInObservation(:final confirmedSafe) =>
        'Check-in ${confirmedSafe ? 'confirmed safe' : 'needs help'}',
      ExplicitSosObservation(:final reason) =>
        'Explicit SOS: $reason',
    };
    // Fire-and-forget; a slow DB write must never block the reasoning loop.
    unawaited(DatabaseHelper.instance.insertActivityLog(ActivityLog(
      type: 'anomaly',
      detail: detail,
    )));
  }

  Future<void> _logActivity(String type, String detail) async {
    await DatabaseHelper.instance
        .insertActivityLog(ActivityLog(type: type, detail: detail));
  }
}