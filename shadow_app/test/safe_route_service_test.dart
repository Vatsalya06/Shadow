import 'package:flutter_test/flutter_test.dart';

import 'package:shadow_safety/features/safety/risk/risk_data_store.dart';
import 'package:shadow_safety/features/safety/risk/safe_route_service.dart';

List<num> _fill(double value) => List.filled(168, value);

/// Two cells far apart: Bangalore (High -> scores 3.5) and Chennai
/// (Low -> scores 1.0). Thresholds: 2.0 / 2.6 / 3.1.
String _twoCityJson() {
  final bangaloreScores = _fill(3.5);
  final bangaloreLevels = _fill(2);
  final chennaiScores = _fill(1.0);
  final chennaiLevels = _fill(0);
  return '''
  {
    "format_version": 1,
    "method": "IDW",
    "power": 2,
    "n_neighbors": 8,
    "max_radius_km": 900.0,
    "level_keys": ["Low", "Medium", "High", "Critical"],
    "level_thresholds": {"q25": 2.0, "q50": 2.6, "q75": 3.1},
    "cells": [
      {"grid_cell": "12.97_77.59", "city": "Bangalore", "lat": 12.9716,
       "lon": 77.5946,
       "scores": ${bangaloreScores.toString()},
       "levels": ${bangaloreLevels.toString()}},
      {"grid_cell": "13.08_80.27", "city": "Chennai", "lat": 13.0827,
       "lon": 80.2707,
       "scores": ${chennaiScores.toString()},
       "levels": ${chennaiLevels.toString()}}
    ]
  }
  ''';
}

void main() {
  late RiskDataStore store;

  setUp(() {
    store = RiskDataStore();
    store.ingestDatasetJson(_twoCityJson());
  });

  group('scoreRoute', () {
    test(
      'a short route inside a safe cell scores 100 with no hotspots',
      () async {
        final service = RouteRiskService(store: store);
        // Chennai — Low.
        final result = await service.scoreRoute([
          (13.0700, 80.2600),
          (13.0800, 80.2700),
        ]);
        expect(result.safetyScore, 100);
        expect(result.hotspots, isEmpty);
        expect(result.isSafe, isTrue);
      },
    );

    test(
      'a route crossing a High cell reports hotspots and a lower score',
      () async {
        final service = RouteRiskService(store: store);
        // From Chennai (Low) toward Bangalore (High). The ~290 km line ends in
        // the High cell so sampling must detect its core.
        final result = await service.scoreRoute([
          (13.0800, 80.2700),
          (12.9716, 77.5946),
        ]);
        expect(result.hotspots, isNotEmpty);
        expect(result.safetyScore, lessThan(100));
      },
    );

    test(
      'rich summary: severity score, max/dominant level and counts',
      () async {
        final service = RouteRiskService(store: store);
        // Short hop at the Bangalore cell centre: IDW score ~3.5 bands to
        // Critical (level 3) at every sample.
        final result = await service.scoreRoute([
          (12.9716, 77.5946),
          (12.9800, 77.6000),
        ]);
        expect(result.sampleCount, greaterThan(0));
        expect(result.maxLevel, 3);
        expect(result.maxLevelLabel, 'Critical');
        expect(result.dominantLevel, 3);
        expect(result.dominantLevelLabel, 'Critical');
        expect(result.countFor(3), result.sampleCount);
        expect(
          result.levelCounts.values.fold<int>(0, (a, b) => a + b),
          result.sampleCount,
        );
        expect(result.averageSeverity, closeTo(4.5, 0.01));
        expect(result.safetyScore, closeTo(0, 0.5));
        expect(result.hotspots, isNotEmpty);
      },
    );

    test('samples long lines every ~1 km (no ~300 km blind gap)', () async {
      final service = RouteRiskService(store: store);
      final result = await service.scoreLine(
        fromLat: 13.0800,
        fromLng: 80.2700,
        toLat: 12.9716,
        toLng: 77.5946,
      );
      expect(result.safetyScore, lessThan(100));
    });
  });
}
