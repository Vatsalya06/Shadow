import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../../../data/database/database_helper.dart';
import '../../../data/models/activity_log.dart';
import '../../sos/guardian_alert_service.dart';
import '../../sos/low_battery_alert.dart';
import 'risk_data_store.dart';
import 'safe_route_service.dart';

/// When the user is inside a High/Critical risk cell ([RiskSample.isHighRisk])
/// the monitor texts every guardian once per episode: the zone label, the
/// live location and the ETA to the destination pin when one is set. The
/// message uses the same outbox as SOS / low battery so it retries offline.
///
/// Mirrors [LowBatteryAlert]'s re-arm discipline: one alert per episode,
/// re-armed only after the reading drops back below the threshold.
class HighRiskZoneMonitor extends ChangeNotifier {
  HighRiskZoneMonitor._privateConstructor();
  static final HighRiskZoneMonitor instance = HighRiskZoneMonitor._privateConstructor();

  static const String settingKeyEnabled = 'heat_risk_enabled';
  static const String settingKeySent = 'heat_risk_sent';
  static const String settingKeyRouteWarned = 'heat_route_warned';

  /// Location source, injectable so unit tests run without a device.
  Future<Position?> Function() positionProvider = _defaultPosition;

  RiskDataStore store = RiskDataStore();

  String? _lastError;
  bool _checking = false;
  RiskSample? _lastSample;
  RouteRiskResult? _lastRouteRisk;
  DateTime? _lastCheckedAt;

  String? get lastError => _lastError;
  bool get checking => _checking;
  RiskSample? get lastSample => _lastSample;
  RouteRiskResult? get lastRouteRisk => _lastRouteRisk;
  DateTime? get lastCheckedAt => _lastCheckedAt;

  Future<bool> get enabled async {
    return (await DatabaseHelper.instance.getSetting(settingKeyEnabled)) !=
        'false';
  }

  Future<void> setEnabled(bool value) async {
    await DatabaseHelper.instance
        .setSetting(settingKeyEnabled, value.toString());
    notifyListeners();
  }

  /// One monitoring tick (and on app resume): checks the current risk zone
  /// and sends a guardian alert once per episode. Returns true when an alert
  /// was sent.
  Future<bool> poll() async {
    if (_checking) return false;
    if (!await enabled) return false;

    final position = await positionProvider();
    if (position == null) return false;

    _checking = true;
    try {
      await store.ensureLoaded();
      final now = DateTime.now();
      final sample = store.riskAt(position.latitude, position.longitude,
          now: now);
      _lastCheckedAt = now;
      _lastSample = sample;
      _lastError = sample == null
          ? 'No risk data near this location'
          : null;

      var alerted = false;
      if (sample != null && sample.isHighRisk) {
        alerted = await _alertIfNotSent(position, sample);
      } else {
        // Safe or outside all modeled areas — re-arm for the next episode.
        await _reArmIfLeft();
      }

      await _checkRouteRisk(position, sample, now);
      notifyListeners();
      return alerted;
    } finally {
      _checking = false;
    }
  }

  Future<bool> _alertIfNotSent(Position position, RiskSample sample) async {
    final db = DatabaseHelper.instance;
    final sentAt = await db.getSetting(settingKeySent);
    if (sentAt != null && sentAt.isNotEmpty) return false;

    final pin = await LowBatteryAlert.instance.destination;
    final body = buildMessage(
      sample: sample,
      latitude: position.latitude,
      longitude: position.longitude,
      destination: pin,
    );
    await GuardianAlertService.instance.sendMessageToGuardians(body);
    await db.setSetting(settingKeySent, DateTime.now().toIso8601String());
    await db.insertActivityLog(ActivityLog(
      type: 'safety',
      detail: 'High-risk zone alert (${sample.levelKey}) sent to guardians',
    ));
    return true;
  }

  /// Clear the sent marker + route warning once the reading is safe again.
  Future<void> _reArmIfLeft() async {
    final db = DatabaseHelper.instance;
    await db.setSetting(settingKeySent, '');
    await db.setSetting(settingKeyRouteWarned, '');
  }

  /// When a destination is set, score the straight-line route and warn once a
  /// journey unless it is already cleared by leaving / arriving in a safe zone.
  Future<void> _checkRouteRisk(
      Position position, RiskSample? sample, DateTime now) async {
    final pin = await LowBatteryAlert.instance.destination;
    if (pin == null) return;

    final router = RouteRiskService(store: store);
    final risk = await router.scoreLine(
      fromLat: position.latitude,
      fromLng: position.longitude,
      toLat: pin.latitude,
      toLng: pin.longitude,
      now: now,
    );
    _lastRouteRisk = risk;
    final db = DatabaseHelper.instance;
    if (risk.hotspots.isNotEmpty) {
      final warned = await db.getSetting(settingKeyRouteWarned);
      if (warned == null || warned.isEmpty) {
        await db.setSetting(settingKeyRouteWarned, '1');
        await db.insertActivityLog(ActivityLog(
          type: 'safety',
          detail:
              'Route to ${pin.label ?? 'destination'} passes through '
              '${risk.hotspots.length} high-risk area(s)',
        ));
      }
    } else {
      final warned = await db.getSetting(settingKeyRouteWarned);
      if (warned != null && warned.isNotEmpty) {
        await db.setSetting(settingKeyRouteWarned, '');
      }
    }
  }

  /// Compose the guardian message for a high-risk zone reading.
  static String buildMessage({
    required RiskSample sample,
    required double latitude,
    required double longitude,
    DestinationPin? destination,
  }) {
    final buffer = StringBuffer(
      'SHADOW: you are in a ${sample.levelKey} risk area'
      '${sample.city == null ? '' : ' (${sample.city})'}.',
    );
    if (destination != null) {
      buffer.write('\nNEAR destination: ${destination.label ?? 'destination'}');
    }
    buffer
      ..write('\n\nMy location: $latitude, $longitude')
      ..write('\nhttps://maps.google.com/?q=$latitude,$longitude')
      ..write('\n\n${GuardianAlertService.smsFooter}');
    return buffer.toString();
  }

  static Future<Position?> _defaultPosition() async {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return null;
    }
    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.medium,
        timeLimit: Duration(seconds: 5),
      ),
    );
  }

  @visibleForTesting
  void resetForTest() {
    _lastError = null;
    _checking = false;
    _lastSample = null;
    _lastRouteRisk = null;
    _lastCheckedAt = null;
    store.resetForTest();
  }
}