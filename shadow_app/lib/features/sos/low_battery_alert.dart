import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../../data/database/database_helper.dart';
import '../../data/models/activity_log.dart';
import '../safety/anomaly/location_monitor.dart';
import 'guardian_alert_service.dart';

/// Bridges small device queries (battery %) to the native gateway.
/// Injectable so unit tests run without a device.
abstract class DeviceGateway {
  Future<int> getBatteryLevel();
}

class AndroidDeviceGateway implements DeviceGateway {
  static const MethodChannel _channel = MethodChannel('shadow/device');

  @override
  Future<int> getBatteryLevel() async {
    try {
      return await _channel.invokeMethod<int>('getBatteryLevel') ?? -1;
    } catch (_) {
      return -1;
    }
  }
}

/// A lightweight destination pin for ETA ("estimated time to reach").
@immutable
class DestinationPin {
  const DestinationPin({
    required this.latitude,
    required this.longitude,
    this.label,
  });

  final double latitude;
  final double longitude;
  final String? label;
}

/// When the battery drops to [LowBatteryAlert.threshold] the app texts every
/// guardian once per low-battery episode: battery %, ETA to the destination
/// pin (haversine distance / travel speed) and the live location. The message
/// goes through the same outbox as SOS so it is retried automatically.
class LowBatteryAlert extends ChangeNotifier {
  LowBatteryAlert._privateConstructor();
  static final LowBatteryAlert instance = LowBatteryAlert._privateConstructor();

  static const String settingKeyThreshold = 'low_battery_threshold';
  static const String settingKeyEnabled = 'low_battery_enabled';
  static const String settingKeySent = 'low_battery_sent';
  static const String settingKeyDestLat = 'dest_lat';
  static const String settingKeyDestLng = 'dest_lng';
  static const String settingKeyDestLabel = 'dest_label';

  static const int defaultThresholdPct = 15;

  /// Guards against re-sending on every 30s tick within the same low-battery
  /// episode.
  static const int _rearmBatteryPct = defaultThresholdPct;

  DeviceGateway device = AndroidDeviceGateway();

  String? _lastError;
  bool _checking = false;
  DestinationPin? _cachedDestination;

  String? get lastError => _lastError;
  bool get checking => _checking;

  int get thresholdPct => defaultThresholdPct;

  /// In-memory copy of the destination, safe to read synchronously from the UI
  /// without touching the DB. Populated at app boot ([refreshDestinationCache])
  /// and on every set/clear.
  DestinationPin? get cachedDestination => _cachedDestination;

  /// Load the destination from the DB once at startup so the SOS card can
  /// render it without an async lookup.
  Future<void> refreshDestinationCache() async {
    await destination;
  }

  /// The destination the ETA is computed against (null = not set yet).
  Future<DestinationPin?> get destination async {
    final db = DatabaseHelper.instance;
    final lat = await db.getSetting(settingKeyDestLat);
    final lng = await db.getSetting(settingKeyDestLng);
    final label = await db.getSetting(settingKeyDestLabel);
    if (lat == null || lng == null || lng.isEmpty) {
      _cachedDestination = null;
      return null;
    }
    final pin = DestinationPin(
      latitude: double.tryParse(lat) ?? 0,
      longitude: double.tryParse(lng) ?? 0,
      label: (label == null || label.isEmpty) ? null : label,
    );
    _cachedDestination = pin;
    return pin;
  }

  Future<bool> get enabled async {
    return (await DatabaseHelper.instance.getSetting(settingKeyEnabled)) !=
        'false';
  }

  Future<void> setDestination(DestinationPin pin) async {
    final db = DatabaseHelper.instance;
    await db.setSetting(settingKeyDestLat, pin.latitude.toString());
    await db.setSetting(settingKeyDestLng, pin.longitude.toString());
    if (pin.label != null && pin.label!.trim().isNotEmpty) {
      await db.setSetting(settingKeyDestLabel, pin.label!.trim());
    } else {
      await db.setSetting(settingKeyDestLabel, 'destination');
    }
    _cachedDestination = pin;
    notifyListeners();
  }

  Future<void> clearDestination() async {
    final db = DatabaseHelper.instance;
    await db.setSetting(settingKeyDestLat, '');
    await db.setSetting(settingKeyDestLng, '');
    await db.setSetting(settingKeyDestLabel, '');
    _cachedDestination = null;
    notifyListeners();
  }

  /// Called every monitoring tick (and on app resume). Reads the battery and
  /// texts guardians when it is at/below the threshold. Returns true when an
  /// alert was sent.
  Future<bool> poll() async {
    if (_checking) return false;
    if (!await enabled) return false;

    final battery = await device.getBatteryLevel();
    if (battery < 0) return false;

    _checking = true;
    try {
      final db = DatabaseHelper.instance;
      final sentAt = await db.getSetting(settingKeySent);
      if (battery <= thresholdPct) {
        // Already alerted during this low-battery episode?
        if (sentAt != null && sentAt.isNotEmpty) return false;

        final position = await _currentPosition();
        final pin = await destination;
        final body = buildMessage(
          battery: battery,
          latitude: position?.latitude,
          longitude: position?.longitude,
          destination: pin,
        );

        await GuardianAlertService.instance.sendMessageToGuardians(body);
        await db.setSetting(settingKeySent, DateTime.now().toIso8601String());
        await db.insertActivityLog(
          ActivityLog(
            type: 'safety',
            detail: 'Low battery ($battery%) alert sent to guardians',
          ),
        );
        notifyListeners();
        return true;
      }

      // Charged again — re-arm so the next dip alerts once more.
      if (battery >= _rearmBatteryPct && sentAt != null) {
        await db.setSetting(settingKeySent, '');
      }
      return false;
    } finally {
      _checking = false;
    }
  }

  Future<Position?> _currentPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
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
    } catch (_) {
      return null;
    }
  }

  /// ETA minutes to the destination, walking/riding speed assumed when the
  /// device reports no velocity.
  static double estimateEtaMinutes({
    required double fromLat,
    required double fromLng,
    required DestinationPin destination,
    double? speedMps,
  }) {
    final meters = Geo.haversineMeters(
      fromLat,
      fromLng,
      destination.latitude,
      destination.longitude,
    );
    final effectiveSpeed =
        (speedMps == null || speedMps < 1.0) ? 1.4 : speedMps;
    return meters / effectiveSpeed / 60.0;
  }

  /// Compose the guardian message. ETA only when a destination pin exists.
  static String buildMessage({
    required int battery,
    required double? latitude,
    required double? longitude,
    DestinationPin? destination,
    double? speedMps,
  }) {
    final buffer = StringBuffer(
      'Battery low (~$battery%) — SHADOW',
    );
    if (destination != null && latitude != null && longitude != null) {
      final eta = estimateEtaMinutes(
        fromLat: latitude,
        fromLng: longitude,
        destination: destination,
        speedMps: speedMps,
      );
      final mins = eta.round().clamp(1, 9999);
      buffer.write(
        '\nETA to ${destination.label ?? 'destination'}: ~$mins min',
      );
    }
    if (latitude != null && longitude != null) {
      buffer
        ..write('\n\nMy location: $latitude, $longitude')
        ..write('\nhttps://maps.google.com/?q=$latitude,$longitude');
    }
    buffer.write('\n\n${GuardianAlertService.smsFooter}');
    return buffer.toString();
  }

  @visibleForTesting
  void resetForTest() {
    _lastError = null;
    _checking = false;
  }
}