import 'package:flutter_test/flutter_test.dart';

import 'package:shadow_safety/features/safety/risk/corridor_monitor.dart';
import 'package:shadow_safety/features/safety/risk/risk_data_store.dart';

/// Store stub returning a fixed canonical level (or null = no data), so the
/// corridor logic can be tested without assets/DB. Adapted from
/// feature/integrate-asmitha-data's corridor_monitor_test.dart.
class _FakeLevelStore extends RiskDataStore {
  _FakeLevelStore(this.level);

  final int? level;

  @override
  RiskSample? riskAt(double lat, double lng, {DateTime? now}) {
    final level = this.level;
    if (level == null) return null;
    return RiskSample(
      score: 0,
      levelIndex: level,
      levelKey: RiskSample.levelKeys[level],
      confidence: 1,
    );
  }
}

void main() {
  final route = <(double, double)>[(12.9300, 77.6850), (12.9310, 77.6950)];
  final when = DateTime(2026, 1, 6, 12); // Tue

  test('detects corridor exit when position is far from route', () {
    final monitor = CorridorMonitor(
      config: const CorridorMonitorConfig(corridorRadiusMeters: 120),
    );
    final status = monitor.evaluate(
      lat: 12.9400,
      lon: 77.6850,
      route: route,
      when: when,
    );

    expect(status.isOnRoute, isFalse);
    expect(status.alertKind, CorridorMonitorAlertKind.corridorExit);
    expect(status.message, contains('Off safe corridor'));
  });

  test('reports on-route status when position is near route', () {
    final monitor = CorridorMonitor();
    final status = monitor.evaluate(
      lat: 12.9305,
      lon: 77.6900,
      route: route,
      when: when,
    );

    expect(status.isOnRoute, isTrue);
    expect(status.alertKind, isNull);
    expect(status.message, 'Inside safe corridor');
  });

  test('detects High and Critical risk zone entry on active corridor', () {
    final highMonitor = CorridorMonitor();
    final high = highMonitor.evaluate(
      lat: 12.9302,
      lon: 77.6865,
      route: route,
      store: _FakeLevelStore(2),
      when: when,
    );
    expect(high.isOnRoute, isTrue);
    expect(high.currentRiskLevel, 2);
    expect(high.alertKind, CorridorMonitorAlertKind.highRiskZone);

    final criticalMonitor = CorridorMonitor();
    final critical = criticalMonitor.evaluate(
      lat: 12.9302,
      lon: 77.6865,
      route: route,
      store: _FakeLevelStore(3),
      when: when,
    );
    expect(critical.currentRiskLevel, 3);
    expect(critical.alertKind, CorridorMonitorAlertKind.criticalRiskZone);
  });

  test('dedupes repeated alerts within cooldown', () {
    final monitor = CorridorMonitor(
      config: const CorridorMonitorConfig(alertCooldown: Duration(seconds: 30)),
    );
    final store = _FakeLevelStore(2);
    final first = monitor.evaluate(
      lat: 12.9302,
      lon: 77.6865,
      route: route,
      store: store,
      when: when,
    );
    final second = monitor.evaluate(
      lat: 12.9302,
      lon: 77.6866,
      route: route,
      store: store,
      when: when.add(const Duration(seconds: 5)),
    );

    expect(first.alertKind, CorridorMonitorAlertKind.highRiskZone);
    expect(second.alertKind, isNull);
    expect(second.message, 'Entered High risk zone');
  });
}
