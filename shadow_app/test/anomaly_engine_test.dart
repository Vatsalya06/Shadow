import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadow_safety/features/safety/anomaly/anomaly_engine.dart';
import 'package:shadow_safety/features/safety/anomaly/anomaly_models.dart';

const _testConfig = AnomalyConfig(
  cautionThreshold: 0.30,
  highRiskThreshold: 0.55,
  criticalThreshold: 0.85,
  minConfirmations: 3,
  verificationTimeout: Duration(seconds: 5),
);

LocationObservation _severeDeviation() => const LocationObservation(
      offRouteMeters: 1200,
      speedMps: 12,
      moving: true,
      headingWanderDeg: 150,
    );

void main() {
  group('AnomalyEngine sequential elimination', () {
    test('normal travelling keeps the engine Safe', () {
      final engine = AnomalyEngine(config: _testConfig);
      for (var i = 0; i < 10; i++) {
        engine.ingest(const LocationObservation(
          offRouteMeters: 60,
          speedMps: 14,
          moving: true,
          headingWanderDeg: 8,
        ));
      }
      expect(engine.level, SafetyLevel.safe);
      expect(engine.explanations.every((e) => e.eliminated), isFalse);
    });

    test('standstill alone is ambiguous and stays out of escalation', () {
      final engine = AnomalyEngine(config: _testConfig);
      for (var i = 0; i < 12; i++) {
        engine.ingest(const StationaryObservation(stationarySeconds: 500));
      }
      // A stop can be normal (traffic), so it never crosses the thresholds.
      expect(engine.level, SafetyLevel.safe);
    });

    test('deviation repeated beyond commitment gate asks for verification', () {
      final engine = AnomalyEngine(config: _testConfig);
      ExplanationId? askedFor;
      SafetyLevel? askedFrom;
      engine.onVerificationRequired = (from, why) async {
        askedFrom = from;
        askedFor = why;
      };

      for (var i = 0; i < 2; i++) {
        engine.ingest(_severeDeviation());
      }
      expect(engine.verifying, isFalse,
          reason: '2 marks < minConfirmations gate');

      engine.ingest(_severeDeviation());
      expect(engine.verifying, isTrue);
      expect(engine.verifyingFor, ExplanationId.routeDeviation);
      expect(askedFor, ExplanationId.routeDeviation);
      expect(askedFrom, SafetyLevel.safe);
    });

    test('unsafe verification escalates and reaches the SOS callback', () async {
      final engine = AnomalyEngine(config: _testConfig);
      final firedIds = <ExplanationId>[];
      engine.onCriticalSos = (why) async {
        firedIds.add(why);
      };

      for (var i = 0; i < 3; i++) {
        engine.ingest(_severeDeviation());
      }
      expect(engine.verifying, isTrue);

      await engine.resolveVerification(confirmedSafe: false);
      expect(engine.level, SafetyLevel.critical);
      expect(firedIds, [ExplanationId.routeDeviation]);
      // No double fire from the same incident.
      await engine.resolveVerification(confirmedSafe: false);
      expect(firedIds, [ExplanationId.routeDeviation]);
    });

    test('safe verification de-escalates but does NOT eliminate the danger', () async {
      final engine = AnomalyEngine(config: _testConfig);
      for (var i = 0; i < 3; i++) {
        engine.ingest(_severeDeviation());
      }
      await engine.resolveVerification(confirmedSafe: true);

      expect(engine.level, SafetyLevel.safe);
      final routeDeviation =
          engine.explanationFor(ExplanationId.routeDeviation);
      expect(routeDeviation.eliminated, isFalse,
          reason: 'the same observation could be coerced');

      // Repeating the evidence re-engages the ladder instead of being stuck.
      for (var i = 0; i < 3; i++) {
        engine.ingest(_severeDeviation());
      }
      expect(engine.verifying, isTrue);
    });

    test('a forced "I`m safe" cannot eliminate or refute a danger explanation',
        () {
      final engine = AnomalyEngine(config: _testConfig);
      for (var i = 0; i < 3; i++) {
        engine.ingest(_severeDeviation());
      }
      final rdBefore =
          engine.explanationFor(ExplanationId.routeDeviation);
      expect(rdBefore.confirmed, 3);

      // Coercible observation: an attacker can force this answer.
      engine.ingest(const CheckInObservation(
          answeredOnTime: true, confirmedSafe: true));

      final routeDeviation =
          engine.explanationFor(ExplanationId.routeDeviation);
      expect(routeDeviation.eliminated, isFalse,
          reason: 'coercible evidence must not hard-eliminate danger');
      expect(routeDeviation.commitment, greaterThan(0));
      expect(routeDeviation.refuted, 0,
          reason: 'a forced answer must not count as a refutation');
      expect(routeDeviation.confirmed, 3,
          reason: 'a forced answer must not erode commitment history');
    });

    test('manual override hides escalation but explicit SOS still fires', () async {
      final engine = AnomalyEngine(config: _testConfig);
      final firedIds = <ExplanationId>[];
      engine.onCriticalSos = (why) async {
        firedIds.add(why);
      };

      engine.setManualOverride(true);
      for (var i = 0; i < 3; i++) {
        engine.ingest(_severeDeviation());
      }
      // Would have escalated, but override keeps it silent.
      expect(engine.verifying, isFalse);
      expect(firedIds, isEmpty);
      expect(engine.manualOverride, isTrue);

      // Explicit SOS bypasses the override and fires immediately.
      engine.ingest(const ExplicitSosObservation(reason: 'panic button'));
      expect(engine.level, SafetyLevel.critical);
      expect(firedIds, [ExplanationId.explicitSos]);
    });

    test('verification timeout without an answer escalates', () {
      fakeAsync((async) {
        final engine =
            AnomalyEngine(config: const AnomalyConfig(
              cautionThreshold: 0.20,
              criticalThreshold: 0.35,
              minConfirmations: 1,
              verificationTimeout: Duration(seconds: 4),
            ));
        ExplanationId? fired;
        engine.onCriticalSos = (why) async {
          fired = why;
        };
        engine.ingest(_severeDeviation());
        expect(engine.verifying, isTrue);
        expect(engine.verifyingTarget, SafetyLevel.critical);
        async.elapse(const Duration(seconds: 4));
        expect(engine.level, SafetyLevel.critical);
        expect(fired, ExplanationId.routeDeviation);
      });
    });
  });
}