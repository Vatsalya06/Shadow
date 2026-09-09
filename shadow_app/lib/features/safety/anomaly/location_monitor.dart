import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';

import 'anomaly_models.dart';

/// Pure geo helpers (Haversine, bearing, cross-track). Kept public so tests
/// can exercise the corridor math without a device.
class Geo {
  const Geo._();

  static const double _earthRadiusM = 6371000.0;

  static double haversineMeters(
      double lat1, double lng1, double lat2, double lng2) {
    final dLat = _rad(lat2 - lat1);
    final dLng = _rad(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_rad(lat1)) *
            math.cos(_rad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * _earthRadiusM * math.asin(math.sqrt(a));
  }

  /// Initial great-circle bearing from A to B in degrees [0, 360).
  static double bearingDeg(
      double lat1, double lng1, double lat2, double lng2) {
    final y = math.sin(_rad(lng2 - lng1)) * math.cos(_rad(lat2));
    final x = math.cos(_rad(lat1)) * math.sin(_rad(lat2)) -
        math.sin(_rad(lat1)) *
            math.cos(_rad(lat2)) *
            math.cos(_rad(lng2 - lng1));
    final bearing = math.atan2(y, x);
    return (_deg(bearing) + 360) % 360;
  }

  /// Signed cross-track distance (meters) of [point] from the great-circle
  /// path [from] -> [to]. Negative = left of the path.
  static double crossTrackMeters(
    double fromLat,
    double fromLng,
    double toLat,
    double toLng,
    double pointLat,
    double pointLng,
  ) {
    final course12 = _rad(bearingDeg(fromLat, fromLng, toLat, toLng));
    final course13 = _rad(bearingDeg(fromLat, fromLng, pointLat, pointLng));
    final dist13 = haversineMeters(fromLat, fromLng, pointLat, pointLng);
    final delta = course13 - course12;
    final signed = math.asin(
        math.sin(dist13 / _earthRadiusM) * math.sin(delta));
    return signed * _earthRadiusM;
  }

  static double _rad(double deg) => deg * math.pi / 180;
  static double _deg(double rad) => rad * 180 / math.pi;
}

/// Produces [LocationObservation] / [StationaryObservation] from periodic
/// foreground GPS fixes along a start -> destination corridor.
///
/// The location provider is injected so the monitor runs in unit tests and on
/// the device alike; when a fix is unavailable the poll is skipped silently
/// (no observation -> no evidence).
class LocationMonitor {
  LocationMonitor({
    Future<Position?> Function()? locationProvider,
    this.pollInterval = const Duration(seconds: 20),
    this.stopThreshold = const Duration(seconds: 300),
    this.corridorHalfWidthMeters = 350,
    this.movingSpeedMps = 1.5,
    this.severelyOffRouteMeters = 1200,
  }) : _locationProvider = locationProvider ?? _defaultLocation;

  final Future<Position?> Function() _locationProvider;
  final Duration pollInterval;
  final Duration stopThreshold;
  final double corridorHalfWidthMeters;
  final double movingSpeedMps;
  final double severelyOffRouteMeters;

  void Function(AnomalyObservation observation)? onObservation;

  Timer? _timer;
  double? _originLat;
  double? _originLng;
  double? _destLat;
  double? _destLng;
  double? _heading;
  double? _prevLat;
  double? _prevLng;
  DateTime? _stationarySince;
  bool _running = false;

  bool get running => _running;

  void setDestination(double? latitude, double? longitude) {
    _destLat = latitude;
    _destLng = longitude;
  }

  void start() {
    if (_running) return;
    _running = true;
    _originLat = null;
    _originLng = null;
    _heading = null;
    _prevLat = null;
    _prevLng = null;
    _stationarySince = null;
    _timer = Timer.periodic(pollInterval, (_) => poll());
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _running = false;
  }

  /// Samples one fix and emits observations (if evidence was found).
  Future<void> poll() async {
    if (!_running) return;
    final Position? fix;
    try {
      fix = await _locationProvider();
    } catch (_) {
      return;
    }
    if (fix == null) return;

    final now = DateTime.now();
    final speed = fix.speed.clamp(0.0, 90.0);
    final moving = speed > movingSpeedMps;
    final lat = fix.latitude;
    final lng = fix.longitude;

    _originLat ??= lat;
    _originLng ??= lng;

    // Corridor: only meaningful once a destination is set and we have moved
    // far enough that the straight-line path is defined.
    double offRoute = 0;
    if (_destLat != null && _destLng != null && _originLat != null) {
      final segmentLength =
          Geo.haversineMeters(_originLat!, _originLng!, _destLat!, _destLng!);
      if (segmentLength > 50) {
        final cross =
            Geo.crossTrackMeters(
                _originLat!, _originLng!, _destLat!, _destLng!, lat, lng);
        offRoute = cross.abs();
      }
    }

    // Wandering = how far the current heading has swung from the previous fix.
    double wander = 0;
    if (_prevLat != null && _prevLng != null) {
      final headingNow =
          Geo.bearingDeg(_prevLat!, _prevLng!, lat, lng);
      if (_heading != null) {
        var delta = (headingNow - _heading!).abs() % 360;
        if (delta > 180) delta = 360 - delta;
        wander = delta;
      }
      _heading = headingNow;
    }
    _prevLat = lat;
    _prevLng = lng;

    onObservation?.call(LocationObservation(
      offRouteMeters: offRoute,
      speedMps: speed,
      moving: moving,
      headingWanderDeg: wander,
    ));

    if (moving) {
      _stationarySince = null;
    } else {
      // Only report a stop once it has persisted across at least one earlier
      // stationary fix, so a single poll never fabricates a "long stop".
      final alreadyStopped = _stationarySince != null;
      _stationarySince ??= now;
      if (alreadyStopped) {
        final duration = now.difference(_stationarySince!);
        if (duration >= stopThreshold) {
          onObservation?.call(
              StationaryObservation(stationarySeconds: duration.inSeconds));
        }
      }
    }
  }

  static Future<Position?> _defaultLocation() async {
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
}