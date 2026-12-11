import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../../../data/database/database_helper.dart';

/// One interpolated / looked-up risk reading at a point in time.
///
/// [levelIndex] is canonical: 0 = Low, 1 = Medium, 2 = High, 3 = Critical,
/// regardless of which source dataset (interpolator or per-city grid) the
/// reading came from.
class RiskSample {
  const RiskSample({
    required this.score,
    required this.levelIndex,
    required this.levelKey,
    required this.confidence,
    this.city,
  });

  final double score;
  final int levelIndex;
  final String levelKey;
  final double confidence;
  final String? city;

  /// High and critical zones are the monitor's alert band.
  bool get isHighRisk => levelIndex >= 2;

  static const List<String> levelKeys = [
    'Low',
    'Medium',
    'High',
    'Critical',
  ];
}

/// A single grid cell in either dataset shape.
class _RiskCell {
  _RiskCell({
    required this.lat,
    required this.lon,
    this.city,
    this.scores,
    this.levels,
    this.modalLevel,
    this.byTimeLevels,
  });

  final double lat;
  final double lon;
  final String? city;

  /// IDW dataset: flattened [hour*7 + dow] risk scores (168 values).
  final List<double>? scores;

  /// IDW dataset: flattened [hour*7 + dow] canonical levels (168 values).
  final List<int>? levels;

  /// Per-city grid: canonical level fallback when no time band matches.
  final int? modalLevel;

  /// Per-city grid: hour -> 7 canonical levels (dow 0=Monday..6=Sunday).
  final Map<int, List<int>>? byTimeLevels;
}

/// In-memory crime-risk backend used by the monitor and the safe-route
/// scorer.
///
/// Accepts either of the team's handoff shapes at runtime so nothing depends
/// on a specific file being bundled:
///
///  * **IDW interpolator** (`risk_interpolator.json`): `cells` is a list,
///    each with `scores`/`levels` flat `hour*7 + dow` arrays, plus IDW
///    parameters (`power`, `n_neighbors`, `max_radius_km`,
///    `level_thresholds`). Handles *any* coordinate via inverse-distance
///    weighting.
///  * **Per-city grid** (`risk_grid.json`): `cells` is a map keyed by
///    `"lat_lon"`, each with `modal_level` and `by_time[{hour, levels[7]}]`.
///    Lookup is nearest-cell with a time band.
///
/// When no dataset is loaded, `riskAt` falls back to the latest rows in the
/// `cached_risk_data` table (teammates can push points through
/// `upsertManyCachedRiskData`).
class RiskDataStore {
  /// Bundled IDW interpolator asset (see pubspec `assets:`). This is the
  /// same file the map screen ingests, so the background monitor and the
  /// standalone route scorer load the updated risk grid in-app even before
  /// the map tab is opened.
  String assetPath = 'assets/risk_interpolator.json';

  bool _loaded = false;
  bool _hasInterpolator = false;

  List<_RiskCell> _cells = const [];

  // IDW parameters (interpolator dataset only).
  double _power = 2;
  int _nNeighbors = 8;
  double _maxRadiusKm = 900.0;
  double? _q25;
  double? _q50;
  double? _q75;

  bool get loaded => _loaded;
  int get cellCount => _cells.length;

  /// Loads the bundled asset (if present) and the DB cache exactly once.
  /// Safe to call on every monitor tick.
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    await loadAsset();
    await loadFromDatabase();
    _loaded = true;
  }

  /// Reads the optional bundled `assets/risk_interpolator.json`. A missing
  /// or unregistered file is silently ignored (the DB cache still works).
  Future<void> loadAsset() async {
    try {
      final raw = await rootBundle.loadString(assetPath);
      ingestDatasetJson(raw);
    } catch (_) {
      // Asset not bundled yet — DB cache remains the fallback.
    }
  }

  /// Pulls the latest `cached_risk_data` rows as fallback cells.
  Future<void> loadFromDatabase() async {
    try {
      final rows = await DatabaseHelper.instance.getAllCachedRiskData();
      if (rows.isEmpty) return;
      _cells = [
        ..._cells,
        for (final r in rows)
          _RiskCell(
            lat: r.latitude,
            lon: r.longitude,
            city: r.riskLevel,
            modalLevel: _canonicalFromName(r.riskLevel),
          ),
      ];
    } catch (_) {
      // DB may not be ready (e.g. cold widget test) — never crash a tick.
    }
  }

  /// Parses one dataset JSON string. Detectsthe shape from the `cells` type
  /// (list = IDW interpolator, map = per-city grid) so the same store works
  /// with either handoff file.
  void ingestDatasetJson(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final cells = decoded['cells'];

    if (cells is List) {
      _ingestInterpolator(decoded, cells);
    } else if (cells is Map) {
      _ingestGrid(cells);
    }
    _loaded = true;
  }

  void _ingestInterpolator(
      Map<String, dynamic> root, List<dynamic> cells) {
    final thresholds = root['level_thresholds'] as Map<String, dynamic>?;
    _q25 = (thresholds?['q25'] as num?)?.toDouble();
    _q50 = (thresholds?['q50'] as num?)?.toDouble();
    _q75 = (thresholds?['q75'] as num?)?.toDouble();
    _power = (root['power'] as num?)?.toDouble() ?? 2;
    _nNeighbors = (root['n_neighbors'] as num?)?.toInt() ?? 8;
    _maxRadiusKm = (root['max_radius_km'] as num?)?.toDouble() ?? 900.0;

    final parsed = <_RiskCell>[];
    for (final c in cells) {
      final map = c as Map<String, dynamic>;
      parsed.add(_RiskCell(
        lat: (map['lat'] as num).toDouble(),
        lon: (map['lon'] as num).toDouble(),
        city: map['city'] as String?,
        scores: _numList(map['scores']),
        levels: _intList(map['levels']),
      ));
    }
    _cells = parsed;
    _hasInterpolator = parsed.isNotEmpty && _q25 != null && _q50 != null;
  }

  void _ingestGrid(Map<dynamic, dynamic> cells) {
    final parsed = <_RiskCell>[];
    for (final v in cells.values) {
      final map = v as Map<String, dynamic>;
      final modalRaw = map['modal_level'];
      final byTimeRaw = map['by_time'] as List<dynamic>?;
      final byTime = <int, List<int>>{};
      if (byTimeRaw != null) {
        for (final t in byTimeRaw) {
          final tm = t as Map<String, dynamic>;
          final hour = (tm['hour'] as num).toInt();
          byTime[hour] = _canonicalList(tm['levels']) ?? const [];
        }
      }
      parsed.add(_RiskCell(
        lat: (map['lat'] as num).toDouble(),
        lon: (map['lon'] as num).toDouble(),
        city: map['city'] as String?,
        modalLevel: _canonicalFromRaw(modalRaw),
        byTimeLevels: byTime,
      ));
    }
    _cells = parsed;
    _hasInterpolator = false;
  }

  /// Canonical risk at [lat],[lng] for [now], or null when no data is loaded
  /// and nothing is within [maxRadiusKm].
  RiskSample? riskAt(double lat, double lng, {DateTime? now}) {
    final time = now ?? DateTime.now();
    if (_hasInterpolator) return _interpolate(lat, lng, time);
    if (_cells.isNotEmpty) return _nearestCell(lat, lng, time);
    return null;
  }

  RiskSample? _interpolate(double lat, double lng, DateTime time) {
    final idx = _timeIndex(time);
    final ranked = <(_RiskCell, double)>[];
    for (final cell in _cells) {
      final distKm = _haversineKm(lat, lng, cell.lat, cell.lon);
      if (distKm > _maxRadiusKm) continue;
      ranked.add((cell, distKm));
    }
    if (ranked.isEmpty) return null;
    ranked.sort((a, b) => a.$2.compareTo(b.$2));

    final nearest = ranked.take(_nNeighbors).toList();
    final nearestKm = nearest.first.$2;
    final confidence =
        (1.0 - (nearestKm / 150.0)).clamp(0.0, 1.0).toDouble();

    var num = 0.0;
    var den = 0.0;
    for (final (cell, distKm) in nearest) {
      final w = 1.0 / (math.pow(distKm, _power) + 1e-3);
      final score = (cell.scores != null && idx < cell.scores!.length)
          ? cell.scores![idx]
          : _levelScore(_canonicalLevelFor(cell, idx));
      num += w * score;
      den += w;
    }
    final score = den == 0 ? 0.0 : num / den;
    final level = _band(score);
    return RiskSample(
      score: score,
      levelIndex: level,
      levelKey: RiskSample.levelKeys[level],
      confidence: confidence,
      city: nearest.first.$1.city,
    );
  }

  RiskSample? _nearestCell(double lat, double lng, DateTime time) {
    _RiskCell? best;
    var bestDist = double.infinity;
    for (final cell in _cells) {
      final d = _haversineKm(lat, lng, cell.lat, cell.lon);
      if (d < bestDist) {
        bestDist = d;
        best = cell;
      }
    }
    if (best == null) return null;
    if (bestDist > _maxRadiusKm) return null;
    final idx = _timeIndex(time);
    final level = _canonicalLevelFor(best, idx);
    final confidence = (1.0 - (bestDist / 150.0)).clamp(0.0, 1.0).toDouble();
    return RiskSample(
      score: _levelScore(level),
      levelIndex: level,
      levelKey: RiskSample.levelKeys[level],
      confidence: confidence,
      city: best.city,
    );
  }

  int _canonicalLevelFor(_RiskCell cell, int idx) {
    if (cell.byTimeLevels case final byTime?) {
      final hour = idx ~/ 7;
      final dow = idx % 7;
      final band = byTime[hour];
      if (band != null && dow < band.length) return band[dow];
      return cell.modalLevel ?? 0;
    }
    if (cell.levels != null && idx < cell.levels!.length) {
      return cell.levels![idx];
    }
    return cell.modalLevel ?? 0;
  }

  /// Band a raw score into a canonical level using the dataset thresholds,
  /// falling back to Medium for single-score fallback cells.
  int _band(double score) {
    if (_q25 != null && _q50 != null && _q75 != null) {
      if (score < _q25!) return 0;
      if (score < _q50!) return 1;
      if (score < _q75!) return 2;
      return 3;
    }
    return 1;
  }

  /// 0 = Monday .. 6 = Sunday, flattened with hour: hour*7 + dow.
  static int _timeIndex(DateTime t) => t.hour * 7 + (t.weekday - 1);

  static double _levelScore(int level) => switch (level) {
        0 => 1.0,
        1 => 2.0,
        2 => 3.0,
        _ => 4.0,
      };

  /// Canonical level from a raw grid index. Raw per-city grids use the
  /// labels convention 0=Critical, 1=High, 2=Low, 3=Medium.
  static int _canonicalFromRaw(Object? raw) {
    final v = raw is num ? raw.toInt() : 0;
    return switch (v) {
      0 => 3,
      1 => 2,
      2 => 0,
      3 => 1,
      _ => 0,
    };
  }

  /// Canonical level from a textual level name (DB rows use "HIGH"/"MED").
  static int _canonicalFromName(String? name) {
    final n = (name ?? '').toUpperCase();
    if (n.contains('CRIT')) return 3;
    if (n.contains('HIGH')) return 2;
    if (n.contains('MED')) return 1;
    return 0;
  }

  static List<double>? _numList(Object? v) {
    if (v is! List) return null;
    return [for (final e in v) (e as num).toDouble()];
  }

  static List<int>? _intList(Object? v) {
    if (v is! List) return null;
    return [for (final e in v) (e as num).toInt()];
  }

  static List<int>? _canonicalList(Object? v) {
    final raw = _intList(v);
    if (raw == null) return null;
    // Raw values in per-city grids are class indices -> canonical.
    return [for (final r in raw) _canonicalFromRaw(r)];
  }

  /// Haversine distance in km (radius 6371 km, matching the handoff math).
  static double _haversineKm(
      double lat1, double lng1, double lat2, double lng2) {
    const rKm = 6371.0;
    final dLat = _rad(lat2 - lat1);
    final dLng = _rad(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_rad(lat1)) * math.cos(_rad(lat2)) * math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * rKm * math.asin(math.sqrt(a));
  }

  static double _rad(double deg) => deg * math.pi / 180;

  /// Resets all parsed state so a fresh dataset can be ingested (used when
  /// swapping data sources and in tests).
  void resetForTest() {
    _loaded = false;
    _hasInterpolator = false;
    _cells = const [];
    _q25 = null;
    _q50 = null;
    _q75 = null;
  }
}