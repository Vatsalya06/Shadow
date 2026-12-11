import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> readJson(String relPath) =>
    json.decode(File(relPath).readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('risk_interpolator.json is valid and complete', () {
    final data = readJson('assets/risk_interpolator.json');
    expect(data['method'], 'IDW');

    final cells = data['cells'] as List<dynamic>;
    expect(cells.length, greaterThanOrEqualTo(29));
    expect(cells.length, greaterThan(100));

    final cities = cells
        .map((c) => (c as Map<String, dynamic>)['city'] as String)
        .toSet();
    expect(
      cities,
      containsAll({'Bangalore', 'Mysuru', 'Mangaluru', 'Hubballi', 'Delhi',
          'Mumbai', 'Kolkata'}),
    );

    for (final cell in cells) {
      final c = cell as Map<String, dynamic>;
      expect(c['city'], isA<String>());
      expect(c['lat'], isA<num>());
      expect(c['lon'], isA<num>());

      final scores = c['scores'] as List<dynamic>;
      final levels = c['levels'] as List<dynamic>;
      expect(scores, hasLength(168));
      expect(levels, hasLength(168));

      for (final s in scores) {
        expect(s, isA<num>());
      }
      var validLevels = 0;
      for (final lvl in levels) {
        expect(lvl, inInclusiveRange(-1, 3));
        if ((lvl as num) >= 0) validLevels++;
      }
      expect(validLevels, greaterThan(0));
    }
  });

  test('risk_grid.json covers the same cells with 24x7 data', () {
    final data = readJson('assets/risk_grid.json');
    final cells = data['cells'] as Map<String, dynamic>;
    expect(cells, hasLength(29));

    cells.forEach((key, cell) {
      final c = cell as Map<String, dynamic>;
      expect(key, contains('_'));
      expect(c['lat'], isA<num>());
      expect(c['lon'], isA<num>());
      expect(c['city'], isA<String>());
      expect(c['modal_level'], isA<num>());

      final byTime = c['by_time'] as List<dynamic>;
      expect(byTime, hasLength(24));
      for (final slot in byTime) {
        final s = slot as Map<String, dynamic>;
        expect(s['hour'], inInclusiveRange(0, 23));
        expect(s['levels'], hasLength(7));
        expect(s['probs'], isA<List<dynamic>>());
      }
    });
  });

  test('historical_risk_grid.json is the updated NCRB 2017-2022 grid', () {
    final data = readJson('assets/historical_risk_grid.json');
    expect(data['format_version'], 2);
    expect(data['generated'], '2026-09-08');
    expect(data['purpose'] as String, contains('2017-2022'));

    final cells = data['cells'] as Map<String, dynamic>;
    expect(cells, hasLength(34));

    final states = <String>{};
    for (final cell in cells.values) {
      final c = cell as Map<String, dynamic>;
      states.add(c['state'] as String);
      expect(c['lat'], isA<num>());
      expect(c['lon'], isA<num>());
      expect(c['years'], 6);
      expect(c['historical_risk_score'], isA<num>());
      expect(
        c['risk_level'],
        isIn(['Low', 'Medium', 'High', 'Critical']),
      );
    }
    expect(states, containsAll(['Karnataka', 'Ladakh', 'Punjab']));
  });

  test('labels.json and feature_names.json parse with expected shape', () {
    final labels = readJson('assets/labels.json');
    expect(labels['classes'], isA<List<dynamic>>());
    expect(labels['class_to_level'], isA<Map<String, dynamic>>());

    final features =
        json.decode(File('assets/feature_names.json').readAsStringSync());
    expect(features, isA<List<dynamic>>());
    expect(features, hasLength(37));
  });
}