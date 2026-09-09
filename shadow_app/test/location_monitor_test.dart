import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shadow_safety/features/safety/anomaly/anomaly_models.dart';
import 'package:shadow_safety/features/safety/anomaly/location_monitor.dart';

// Along the road outline, roughly NE from start. Kept small enough that the
// great-circle approximation is fine for the assertions below.
const startLat = 28.6139;
const startLng = 77.2090;

void main() {
  group('Geo corridor math', () {
    test('haversine returns a sane Delhi -> Varanasi distance', () {
      final d = Geo.haversineMeters(28.6139, 77.2090, 25.3176, 82.9739);
      expect(d, greaterThan(500000));
      expect(d, lessThan(800000));
    });

    test('cross-track distance is zero on the direct path', () {
      final farLat = 29.0;
      final farLng = 78.0;
      final midLat = (startLat + farLat) / 2;
      final midLng = (startLng + farLng) / 2;
      final mid = Geo.crossTrackMeters(
          startLat, startLng, farLat, farLng, midLat, midLng);
      expect(mid.abs(), lessThan(100));
    });

    test('an off-path point reports a large cross-track distance', () {
      final x =
          Geo.crossTrackMeters(startLat, startLng, 29.0, 78.0, 28.8, 77.4);
      expect(x.abs(), greaterThan(5000));
    });

    test('bearing returns 0 north and ~90 east', () {
      expect(Geo.bearingDeg(0, 0, 1, 0), closeTo(0, 0.1));
      expect(Geo.bearingDeg(0, 0, 0, 1), closeTo(90, 0.1));
    });
  });

  group('LocationMonitor observation stream', () {
    test('moving on-corridor fixes produce LocationObservations', () async {
      List<AnomalyObservation> seen = [];
      var index = 0;
      final monitor = LocationMonitor(
        locationProvider: () async {
          final step = index++;
          return _position(
            startLat + step * 0.002, // ~220m north each poll
            startLng,
            speed: 4,
          );
        },
        stopThreshold: Duration.zero,
      )
        ..setDestination(startLat + 0.02, startLng)
        ..onObservation = (o) {
          seen.add(o);
        };

      monitor.start();
      await monitor.poll();
      await monitor.poll();
      await monitor.poll();
      await monitor.stop();

      expect(seen.whereType<LocationObservation>().length, 3);
      final first = seen.first as LocationObservation;
      expect(first.moving, isTrue);
      expect(first.offRouteMeters, lessThan(50),
          reason: 'travel along corridor keeps off-route near zero');
      expect(seen.whereType<StationaryObservation>(), isEmpty);
    });

    test('stopping past the threshold emits a StationaryObservation', () async {
      List<AnomalyObservation> seen = [];
      final monitor = LocationMonitor(
        locationProvider: () async => _position(startLat, startLng, speed: 0),
        stopThreshold: Duration.zero,
      )..onObservation = (o) {
          seen.add(o);
        };

      monitor.start();
      await monitor.poll();
      await monitor.poll();
      await monitor.stop();

      expect(seen.whereType<StationaryObservation>().length, 1);
    });

    test('a wandering path is reported through headingWanderDeg', () async {
      final history = <LocationObservation>[];
      // Zig-zag: east, then north, east, north…
      var index = 0;
      final monitor = LocationMonitor(
        locationProvider: () async {
          final i = index++;
          final headingAlternator = i.isEven;
          return _position(
            startLat + (headingAlternator ? 0.0 : 0.002),
            startLng + (headingAlternator ? 0.002 : 0.0),
            speed: 5,
          );
        },
      )..onObservation = (o) {
          if (o is LocationObservation) history.add(o);
        };

      monitor.start();
      await monitor.poll();
      for (var i = 0; i < 4; i++) {
        await monitor.poll();
      }
      await monitor.stop();

      expect(history.length, 5);
      final wanders = history.skip(1).map((o) => o.headingWanderDeg).toList();
      expect(wanders.any((w) => w > 30), isTrue,
          reason: 'heading swaps between legs must register as wandering');
    });

    test('null fixes are skipped silently (no deadlock on GPS blips)', () async {
      var calls = 0;
      final monitor = LocationMonitor(
        locationProvider: () async {
          calls++;
          return null;
        },
      );
      var observations = 0;
      monitor.onObservation = (o) {
        observations++;
      };
      monitor.start();
      await monitor.poll();
      await monitor.stop();
      expect(observations, 0);
      expect(calls, 1);
    });
  });
}

Position _position(double lat, double lng, {required double speed}) =>
    Position(
      latitude: lat,
      longitude: lng,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speedAccuracy: 0,
      speed: speed,
      timestamp: DateTime.now(),
      accuracy: 10,
    );