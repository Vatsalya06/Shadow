import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:shadow_safety/features/safety/risk/risk_data_store.dart';

/// Builds a minimal IDW interpolator dataset. Each cell's scores step by
/// 1/168 per time index so the hour*dow axis is visible in the assertions.
String _interpolatorJson({
  double q25 = 2.0,
  double q50 = 2.5,
  double q75 = 3.0,
  double maxRadiusKm = 900.0,
}) {
  final cells = <Map<String, dynamic>>[];
  void addCell(String key, double lat, double lon, String city,
      double baseScore) {
    cells.add({
      'grid_cell': key,
      'city': city,
      'lat': lat,
      'lon': lon,
      'scores': [for (var i = 0; i < 168; i++) baseScore + (i / 168)],
      'levels': [for (var i = 0; i < 168; i++) 0],
    });
  }

  addCell('12.97_77.59', 12.9716, 77.5946, 'Bangalore', 3.0);
  addCell('13.08_80.27', 13.0827, 80.2707, 'Chennai', 1.0);

  return '''
  {
    "format_version": 1,
    "method": "IDW",
    "power": 2,
    "n_neighbors": 8,
    "max_radius_km": $maxRadiusKm,
    "level_keys": ["Low", "Medium", "High", "Critical"],
    "level_thresholds": {"q25": $q25, "q50": $q50, "q75": $q75},
    "cells": ${jsonEncode(cells)}
  }
  ''';
}

String _gridJson() {
  // Raw class index: 0=Critical, 1=High, 2=Low, 3=Medium.
  return '''
  {
    "format_version": 1,
    "classes": ["Critical", "High", "Low", "Medium"],
    "cells": {
      "12.97_77.59": {
        "lat": 12.9716, "lon": 77.5946, "city": "Bangalore",
        "modal_level": 0,
        "by_time": [
          {"hour": 10, "levels": [3, 3, 1, 2, 0, 1, 2], "probs": []}
        ]
      }
    }
  }
  ''';
}

void main() {
  group('interpolator dataset', () {
    test('riskAt at a cell center returns that cell value with full confidence',
        () {
      final store = RiskDataStore();
      store.ingestDatasetJson(_interpolatorJson());

      // Tuesday → dow 1; score index = 10*7 + 1.
      final now = DateTime(2026, 9, 8, 10, 0);
      final sample = store.riskAt(12.9716, 77.5946, now: now);
      expect(sample, isNotNull);
      expect(sample!.score, closeTo(3.0 + (10 * 7 + 1) / 168, 1e-6));
      expect(sample.confidence, closeTo(1.0, 1e-6));
      expect(sample.city, 'Bangalore');
    });

    test('interpolates midpoints between cells (IDW weights)', () {
      final store = RiskDataStore();
      store.ingestDatasetJson(_interpolatorJson());

      // Fairly close to Bangalore but ~150 km from it (weights decay with
      // distance squared), so the score reflects both cells.
      final now = DateTime(2026, 9, 8, 12, 0);
      final sample = store.riskAt(12.90, 78.93, now: now);
      expect(sample, isNotNull);
      expect(sample!.score, greaterThan(1.0));
      expect(sample.score, lessThan(3.2));
      expect(sample.confidence, lessThan(0.05));
    });

    test('confidence hits 0 beyond 150 km from every cell but still scores',
        () {
      final store = RiskDataStore();
      store.ingestDatasetJson(_interpolatorJson());

      // ~570 km from Bangalore, ~590 km from Chennai: >150 km (no confidence)
      // but within the 900 km lookup radius (still scored).
      final sample = store.riskAt(18.0, 78.0);
      expect(sample, isNotNull);
      expect(sample!.confidence, closeTo(0.0, 0.05));
    });

    test('level banding follows the documented thresholds', () {
      final store = RiskDataStore();
      store.ingestDatasetJson(_interpolatorJson(
        q25: 2.1972,
        q50: 2.8332,
        q75: 3.5553,
      ));
      // Fixed time keeps the score deterministic: index = 10*7+1 → score
      // ≈ 3.42, between q50 and q75 → High.
      final now = DateTime(2026, 9, 8, 10, 0);
      final sample = store.riskAt(12.9716, 77.5946, now: now);
      expect(sample!.levelKey, 'High');
      expect(sample.levelIndex, 2);
    });

    test('returns null when every cell is beyond the lookup radius', () {
      final store = RiskDataStore();
      store.ingestDatasetJson(_interpolatorJson(maxRadiusKm: 1.0));
      expect(store.riskAt(12.0, 77.0), isNull);
    });
  });

  group('per-city grid dataset', () {
    test('reads the hour/dow band and falls back to modal_level', () {
      final store = RiskDataStore();
      store.ingestDatasetJson(_gridJson());

      // hour 10, Monday (dow 0) → levels[0] == 3 (Medium) → canonical 1.
      var sample = store.riskAt(12.9716, 77.5946,
          now: DateTime(2026, 9, 7, 10, 0));
      expect(sample, isNotNull);
      expect(sample!.levelIndex, 1);
      expect(sample.confidence, closeTo(1.0, 1e-6));

      // Thursday (dow 3) at hour 10 → levels[3] == 2 (Low) → canonical 0.
      sample = store.riskAt(12.9716, 77.5946,
          now: DateTime(2026, 9, 10, 10, 0));
      expect(sample!.levelIndex, 0);

      // Hour with no band → modal_level 0 = Critical → canonical 3.
      sample = store.riskAt(12.9716, 77.5946,
          now: DateTime(2026, 9, 7, 23, 0));
      expect(sample!.levelIndex, 3);
    });
  });

  group('empty / missing data', () {
    test('returns null when nothing is loaded', () {
      final store = RiskDataStore();
      expect(store.riskAt(12.0, 77.0), isNull);
    });
  });
}