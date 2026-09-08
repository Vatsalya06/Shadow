import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/features/safety/safety_service.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.databasePathOverride =
        Directory.systemTemp.createTempSync('shadow_safety_test').path;
  });

  setUp(() {
    SosService.instance.locationProvider = () async => null;
    SafetyService.instance.updateSettings(
      interval: const Duration(seconds: 30),
      gracePeriod: const Duration(seconds: 15),
    );
  });

  tearDown(() {
    SafetyService.instance.stopTravelingMode();
    SosService.instance.reset();
  });

  test('traveling mode -> missed check-in -> grace -> auto SOS', () {
    fakeAsync((async) {
      final safety = SafetyService.instance;

      safety.startTravelingMode();
      async.flushMicrotasks();

      expect(safety.travelingMode, isTrue);
      expect(safety.phase, CheckinPhase.waiting);

      // Interval expires without response -> check-in prompt.
      async.elapse(const Duration(seconds: 31));
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.checking);

      // Grace period expires -> warning phase.
      async.elapse(const Duration(seconds: 16));
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.graceExpired);

      // Short auto-SOS countdown completes -> auto SOS triggered.
      async.elapse(const Duration(seconds: 9));
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.autoSosTriggered);

      // Turning off traveling mode returns everything to idle.
      safety.stopTravelingMode();
      async.flushMicrotasks();
      expect(safety.travelingMode, isFalse);
      expect(safety.phase, CheckinPhase.idle);
    });
  });

  test('"I am Safe" response resets the check-in cycle', () {
    fakeAsync((async) {
      final safety = SafetyService.instance;

      safety.startTravelingMode();
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.waiting);

      // Miss first check-in.
      async.elapse(const Duration(seconds: 31));
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.checking);

      // User responds -> back to waiting, timer reset.
      safety.markSafe();
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.waiting);
      expect(safety.lastRespondedAt, isNotNull);

      // If the user keeps responding, status stays waiting across cycles.
      async.elapse(const Duration(seconds: 29));
      safety.markSafe();
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.waiting);

      safety.stopTravelingMode();
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.idle);
      expect(safety.travelingMode, isFalse);
    });
  });

  test('updateSettings applies new timings while idle', () {
    final safety = SafetyService.instance;
    safety.updateSettings(
      interval: const Duration(seconds: 60),
      gracePeriod: const Duration(seconds: 30),
    );
    expect(safety.interval, const Duration(seconds: 60));
    expect(safety.gracePeriod, const Duration(seconds: 30));
  });
}