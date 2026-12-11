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
///
/// Rich summary fields (average severity, max/dominant level, per-level
/// sample counts) ported from `feature/integrate-asmitha-data`
/// (`RouteSafetyScorer`/`RouteRiskSummary` in its `risk_data.dart`), driven
/// here by the shared [RiskDataStore] so the map, the route scorer and the
/// zone monitor all agree on risk levels.
class RouteRiskResult {
  const RouteRiskResult({
    required this.safetyScore,
    required this.hotspots,
    this.averageSeverity = 0,
    this.maxLevel,
    this.dominantLevel,
    this.levelCounts = const {},
    this.sampleCount = 0,
  });

  /// 0..100, higher = safer route. Severity-weighted: 100 minus the
  /// normalized average severity (Low=1 .. Critical=4.5) of sampled points.
  final double safetyScore;

  /// High/Critical segments along the route (empty when fully safe).
  final List<RouteHotspot> hotspots;

  /// Mean severity over sampled points (1..4.5); 0 when nothing sampled.
  final double averageSeverity;

  /// Highest canonical level index (0=Low..3=Critical) seen, if any.
  final int? maxLevel;

  /// Most common canonical level among samples (ties go to the more
  /// severe level), if any.
  final int? dominantLevel;

  /// Canonical level index -> number of sampled points at that level.
  final Map<int, int> levelCounts;

  /// Number of sampled points that had a risk reading.
  final int sampleCount;

  bool get isSafe => hotspots.isEmpty;

  String get maxLevelLabel =>
      maxLevel == null ? 'Unknown' : RiskSample.levelKeys[maxLevel!];

  String get dominantLevelLabel =>
      dominantLevel == null ? 'Unknown' : RiskSample.levelKeys[dominantLevel!];

  int countFor(int level) => levelCounts[level] ?? 0;
}

/// Backend safe-route check: samples a line (or a caller-supplied polyline)
/// every ~1 km, pushes each sample through [RiskDataStore.riskAt] and
/// aggregates the result into a 0-100 safety score + the risky segments.
class RouteRiskService {
  RouteRiskService({RiskDataStore? store}) : store = store ?? RiskDataStore();

  final RiskDataStore store;

  static const double _sampleMeters = 1000.0;

  /// Severity weight per canonical level (0=Low..3=Critical), from the
  /// integrate-asmitha-data route scorer.
  static const Map<int, double> severityByLevel = {
    0: 1.0,
    1: 2.0,
    2: 3.25,
    3: 4.5,
  };

  /// Score the straight line from A to B.
  Future<RouteRiskResult> scoreLine({
    required double fromLat,
    required double fromLng,
    required double toLat,
    required double toLng,
    DateTime? now,
  }) async {
    return scoreRoute([(fromLat, fromLng), (toLat, toLng)], now: now);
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
        samples.add((lat1 + (lat2 - lat1) * t, lng1 + (lng2 - lng1) * t));
      }
    }

    final hotspots = <RouteHotspot>[];
    final counts = <int, int>{
      for (var i = 0; i < RiskSample.levelKeys.length; i++) i: 0,
    };
    var sampled = 0;
    var severitySum = 0.0;
    int? maxLevel;
    for (final (lat, lng) in samples) {
      final sample = store.riskAt(lat, lng, now: now);
      if (sample == null) continue;
      sampled++;
      counts[sample.levelIndex] = (counts[sample.levelIndex] ?? 0) + 1;
      severitySum += severityByLevel[sample.levelIndex] ?? 1.0;
      if (maxLevel == null || sample.levelIndex > maxLevel) {
        maxLevel = sample.levelIndex;
      }
      if (sample.isHighRisk) {
        hotspots.add(
          RouteHotspot(
            latitude: lat,
            longitude: lng,
            levelKey: sample.levelKey,
          ),
        );
      }
    }

    final averageSeverity = sampled == 0 ? 0.0 : severitySum / sampled;
    final score = sampled == 0
        ? 100.0
        : 100.0 -
              (((averageSeverity - 1.0) / (4.5 - 1.0)).clamp(0.0, 1.0) * 100.0);

    int? dominant;
    var dominantCount = -1;
    counts.forEach((level, count) {
      if (count > dominantCount ||
          (count == dominantCount && level > (dominant ?? -1))) {
        dominant = level;
        dominantCount = count;
      }
    });
    if (dominantCount <= 0) dominant = null;

    return RouteRiskResult(
      safetyScore: score.clamp(0.0, 100.0),
      hotspots: hotspots,
      averageSeverity: averageSeverity,
      maxLevel: maxLevel,
      dominantLevel: dominant,
      levelCounts: counts,
      sampleCount: sampled,
    );
  }
}
