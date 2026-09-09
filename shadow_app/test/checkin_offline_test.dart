import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/features/safety/safety_service.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';

// Phase 6 check-in offline flow, kept in its own file (plain tests only, no
// testWidgets) so the singleton services run in the same environment as
// safety_service_test.dart.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.databasePathOverride =
        Directory.systemTemp.createTempSync('shadow_checkin_offline').path;
  });

  setUp(() {
    SosService.instance.locationProvider = () async => null;
    SafetyService.instance.updateSettings(
      interval: const Duration(seconds: 10),
      gracePeriod: const Duration(seconds: 5),
    );
  });

  tearDown(() {
    SafetyService.instance.stopTravelingMode();
    SosService.instance.reset();
  });

  test('unanswered check-in escalates to auto SOS (offline)', () {
    fakeAsync((async) {
      final safety = SafetyService.instance;

      safety.startTravelingMode();
      async.flushMicrotasks();
      expect(safety.travelingMode, isTrue);
      expect(safety.phase, CheckinPhase.waiting);

      async.elapse(const Duration(seconds: 11)); // interval expires
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.checking);

      async.elapse(const Duration(seconds: 6)); // grace expires
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.graceExpired);

      async.elapse(const Duration(seconds: 9)); // auto-sos countdown
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.autoSosTriggered);
    });
  });

  test('answered check-in cancels the escalation', () {
    fakeAsync((async) {
      final safety = SafetyService.instance;

      safety.startTravelingMode();
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.waiting);

      async.elapse(const Duration(seconds: 11));
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.checking);

      safety.markSafe();
      async.flushMicrotasks();

      expect(safety.phase, CheckinPhase.waiting);
      expect(safety.autoSosAt, isNull);
    });
  });

  test('traveling mode OFF cancels timers and resets phase', () {
    fakeAsync((async) {
      final safety = SafetyService.instance;

      safety.startTravelingMode();
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.waiting);

      async.elapse(const Duration(seconds: 11));
      async.flushMicrotasks();
      expect(safety.phase, CheckinPhase.checking);

      safety.stopTravelingMode();
      async.flushMicrotasks();

      expect(safety.travelingMode, isFalse);
      expect(safety.phase, CheckinPhase.idle);
      expect(safety.checkInDueAt, isNull);
      expect(safety.autoSosAt, isNull);
    });
  });
}