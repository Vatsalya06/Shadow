import 'dart:math' as math;

import 'risk_data_store.dart';

/// Kinds of corridor/geofence alerts emitted by [CorridorMonitor].
enum CorridorMonitorAlertKind { corridorExit, highRiskZone, criticalRiskZone }

/// Result of one corridor evaluation at the user's current position.
class CorridorMonitorStatus {
  const CorridorMonitorStatus({
    required this.isOnRoute,
    required this.distanceFromRouteMeters,
    required this.currentRiskLevel,
    required this.alertKind,
    required this.message,
  });

  /// True when the user is within the configured corridor radius.
  final bool isOnRoute;

  /// Shortest distance from the position to the route polyline, in metres.
  final double distanceFromRouteMeters;

  /// Canonical risk level index (0=Low..3=Critical) at the position,
  /// or null when no risk data is available there.
  final int? currentRiskLevel;

  /// Alert to surface now, or null when no (new) alert should fire.
  final CorridorMonitorAlertKind? alertKind;

  final String message;

  static const CorridorMonitorStatus unknown = CorridorMonitorStatus(
    isOnRoute: true,
    distanceFromRouteMeters: 0,
    currentRiskLevel: null,
    alertKind: null,
    message: 'Monitoring inactive',
  );

  bool get hasAlert => alertKind != null;

  String get riskLabel => currentRiskLevel == null
      ? 'Unknown'
      : RiskSample.levelKeys[currentRiskLevel!];
}

class CorridorMonitorConfig {
  const CorridorMonitorConfig({
    this.corridorRadiusMeters = 120,
    this.alertCooldown = const Duration(seconds: 20),
  });

  /// Distance from the planned route beyond which the user is "off route".
  final double corridorRadiusMeters;

  /// Minimum gap between repeated alerts of the same kind.
  final Duration alertCooldown;
}

/// Corridor/geofence monitor ported from `feature/integrate-asmitha-data`
/// (`CorridorMonitor` in its `risk_data.dart`), adapted to drive off the
/// shared [RiskDataStore] instead of a standalone scorer so levels agree
/// with the map heatmap and the high-risk zone monitor.
///
/// Feed it GPS ticks while a route is active: it reports when the user
/// leaves the safe corridor around the route, or enters a High/Critical
/// risk zone, with a per-kind cooldown so alerts do not spam.
class CorridorMonitor {
  CorridorMonitor({this.config = const CorridorMonitorConfig()});

  final CorridorMonitorConfig config;
  DateTime? _lastAlertAt;
  CorridorMonitorAlertKind? _lastAlertKind;

  CorridorMonitorStatus evaluate({
    required double lat,
    required double lon,
    required List<(double lat, double lng)> route,
    RiskDataStore? store,
    DateTime? when,
  }) {
    if (route.length < 2) {
      _lastAlertKind = null;
      return const CorridorMonitorStatus(
        isOnRoute: true,
        distanceFromRouteMeters: 0,
        currentRiskLevel: null,
        alertKind: null,
        message: 'No active route to monitor',
      );
    }

    final distance = _minDistanceToRouteMeters(lat, lon, route);
    final isOnRoute = distance <= config.corridorRadiusMeters;
    final riskLevel = store?.riskAt(lat, lon, now: when)?.levelIndex;

    CorridorMonitorAlertKind? kind;
    String message;
    if (!isOnRoute) {
      kind = CorridorMonitorAlertKind.corridorExit;
      message =
          'Off safe corridor (${distance.toStringAsFixed(0)} m from route)';
    } else if (riskLevel != null && riskLevel >= 3) {
      kind = CorridorMonitorAlertKind.criticalRiskZone;
      message = 'Entered Critical risk zone';
    } else if (riskLevel == 2) {
      kind = CorridorMonitorAlertKind.highRiskZone;
      message = 'Entered High risk zone';
    } else {
      message = 'Inside safe corridor';
    }

    final now = when ?? DateTime.now();
    final shouldEmit =
        kind != null &&
        (kind != _lastAlertKind ||
            _lastAlertAt == null ||
            now.difference(_lastAlertAt!) >= config.alertCooldown);
    if (kind != null && shouldEmit) {
      _lastAlertAt = now;
      _lastAlertKind = kind;
    } else if (kind == null) {
      _lastAlertKind = null;
    }

    return CorridorMonitorStatus(
      isOnRoute: isOnRoute,
      distanceFromRouteMeters: distance,
      currentRiskLevel: riskLevel,
      alertKind: shouldEmit ? kind : null,
      message: message,
    );
  }

  void reset() {
    _lastAlertAt = null;
    _lastAlertKind = null;
  }

  static double _minDistanceToRouteMeters(
    double lat,
    double lon,
    List<(double lat, double lng)> route,
  ) {
    var minDist = double.infinity;
    for (var i = 0; i < route.length - 1; i++) {
      final d = _distancePointToSegmentMeters(
        lat,
        lon,
        route[i].$1,
        route[i].$2,
        route[i + 1].$1,
        route[i + 1].$2,
      );
      if (d < minDist) minDist = d;
    }
    return minDist.isFinite ? minDist : 0.0;
  }

  static double _distancePointToSegmentMeters(
    double plat,
    double plon,
    double alat,
    double alon,
    double blat,
    double blon,
  ) {
    // Equirectangular projection around the point for small distances.
    final latRad = plat * math.pi / 180.0;
    final kx = 111320.0 * math.cos(latRad);
    const ky = 110540.0;
    final px = (plon - alon) * kx;
    final py = (plat - alat) * ky;
    final bx = (blon - alon) * kx;
    final by = (blat - alat) * ky;
    final len2 = bx * bx + by * by;
    if (len2 == 0) return math.sqrt(px * px + py * py);
    var t = ((px * bx) + (py * by)) / len2;
    t = t.clamp(0.0, 1.0);
    final dx = px - bx * t;
    final dy = py - by * t;
    return math.sqrt(dx * dx + dy * dy);
  }
}
