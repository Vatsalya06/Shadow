import 'dart:math' as math;

import '../anomaly/location_monitor.dart';
import 'risk_data_store.dart';

/// One risky segment a route passes through.
class RouteHotspot {
  const RouteHotspot({
    required this.latitude,
    required this.longitude,
    required this.levelKey,
  });

  final double latitude;
  final double longitude;
  final String levelKey;
}

/// Result of scoring a polyline against the risk grid.
class RouteRiskResult {
  const RouteRiskResult({required this.safetyScore, required this.hotspots});

  /// 0..100, higher = safer route.
  final double safetyScore;

  /// High/Critical segments along the route (empty when fully safe).
  final List<RouteHotspot> hotspots;

  bool get isSafe => hotspots.isEmpty;
}

/// Backend safe-route check: samples a line (or a caller-supplied polyline)
/// every ~1 km, pushes each sample through [RiskDataStore.riskAt] and
/// aggregates the result into a 0-100 safety score + the risky segments.
class RouteRiskService {
  RouteRiskService({RiskDataStore? store}) : store = store ?? RiskDataStore();

  final RiskDataStore store;

  static const double _sampleMeters = 1000.0;

  /// Score the straight line from A to B.
  Future<RouteRiskResult> scoreLine({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    DateTime? now,
  }) async {
    return scoreRoute([
      (fromLat, fromLng),
      (toLat, toLng),
    ], now: now);
  }

  /// Score an arbitrary polyline. Extra points are interpolated so no gap
  /// longer than ~1 km is left un-scored.
  Future<RouteRiskResult> scoreRoute(
    List<(double lat, double lng)> points, {
    DateTime? now,
  }) async {
    await store.ensureLoaded();
    final samples = <(double, double)>[];
    for (var i = 0; i < points.length - 1; i++) {
      final (lat1, lng1) = points[i];
      final (lat2, lng2) = points[i + 1];
      final meters = Geo.haversineMeters(lat1, lng1, lat2, lng2);
      final steps = math.max(1, (meters / _sampleMeters).ceil());
      for (var s = 0; s <= steps; s++) {
        final t = s / steps;
        samples.add((
          lat1 + (lat2 - lat1) * t,
          lng1 + (lng2 - lng1) * t,
        ));
      }
    }

    final hotspots = <RouteHotspot>[];
    var dangerPoints = 0;
    for (final (lat, lng) in samples) {
      final sample = store.riskAt(lat, lng, now: now);
      if (sample == null) continue;
      if (sample.isHighRisk) {
        dangerPoints++;
        hotspots.add(RouteHotspot(
          latitude: lat,
          longitude: lng,
          levelKey: sample.levelKey,
        ));
      }
    }

    final score = dangerPoints == 0
        ? 100.0
        : (100.0 * (1 - dangerPoints / samples.length)).clamp(0.0, 100.0);
    return RouteRiskResult(safetyScore: score, hotspots: hotspots);
  }
}