import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/data/models/activity_log.dart';
import 'package:shadow_safety/data/models/sos_log.dart';
import 'package:shadow_safety/data/models/user.dart';
import 'package:shadow_safety/features/fake_call/fake_call_screen.dart';
import 'package:shadow_safety/features/guardians/guardian_screen.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';
import 'package:shadow_safety/features/sos/sos_screen.dart';

// Phase 6 offline test suite.
// Device-level cases (real airplane mode, real camera/mic) require a physical
// device; the cases below prove that all the SOS / check-in / SQLite logic is
// fully local and requires no network. sqflite_common_ffi gives us a real
// SQLite engine on the host, so persistence is genuinely tested.
//
// The check-in / auto-SOS flow is covered in test/checkin_offline_test.dart
// (kept free of widget tests) because mixing testWidgets and fakeAsync in one
// file changes the environment under which fakeAsync timers run.

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.databasePathOverride = Directory.systemTemp
        .createTempSync('shadow_offline_test')
        .path;
  });

  tearDown(() async {
    await DatabaseHelper.instance.deleteDatabase();
    SosService.instance.reset();
  });

  group('Airplane mode -> SOS works (no network needed)', () {
    test('SOS activation persists a log solely via local SQLite', () async {
      // No network: geolocator is stubbed to null and everything is local.
      SosService.instance.locationProvider = () async => null;

      final ok = await SosService.instance.activateSOS(message: 'offline test');
      expect(ok, isTrue);
      expect(SosService.instance.phase, SosPhase.activated);

      final logs = await DatabaseHelper.instance.getAllSosLogs();
      expect(logs.length, 1);
      expect(logs.first.message, 'offline test');
      expect(logs.first.status, SosStatus.activated);
    });

    test('activating SOS writes an activity entry', () async {
      SosService.instance.locationProvider = () async => null;
      await SosService.instance.activateSOS();

      final activities = await DatabaseHelper.instance.getActivityLogsByType(
        'sos',
      );
      expect(activities, isNotEmpty);
    });
  });

  group('Airplane mode -> recording path is stored offline', () {
    test('setRecordingPath attaches to the active SOS log locally', () async {
      SosService.instance.locationProvider = () async => null;
      await SosService.instance.activateSOS();

      await SosService.instance.setRecordingPath(
        '/local/records/sos_evidence.mp4',
      );

      final logs = await DatabaseHelper.instance.getAllSosLogs();
      expect(logs.single.recordingPath, '/local/records/sos_evidence.mp4');
    });
  });

  group('Airplane mode -> SQLite saves data', () {
    test('activity + sos data saved without any backend', () async {
      SosService.instance.locationProvider = () async => null;
      await SosService.instance.activateSOS();
      await DatabaseHelper.instance.insertActivityLog(
        ActivityLog(type: 'test', detail: 'offline'),
      );

      expect((await DatabaseHelper.instance.getAllSosLogs()).length, 1);
      expect(
        (await DatabaseHelper.instance.getAllActivityLogs()).length,
        greaterThanOrEqualTo(1),
      );
    });
  });

  group('Restart app -> data remains', () {
    test('closing and reopening the DB retains all rows', () async {
      SosService.instance.locationProvider = () async => null;
      await SosService.instance.activateSOS();
      await DatabaseHelper.instance.insertUser(
        User(name: 'Guardian', phone: '1122334455'),
      );

      // Simulate app restart: close the database completely.
      await DatabaseHelper.instance.close();

      // Re-open fresh.
      final reopened = await DatabaseHelper.instance.database;
      expect(reopened.isOpen, isTrue);
      expect((await DatabaseHelper.instance.getAllSosLogs()).length, 1);
      expect((await DatabaseHelper.instance.getAllUsers()).length, 1);
    });
  });

  group('SOS state machine (status UI states)', () {
    test(
      'inactive -> activated -> cancelled persists cancelled status',
      () async {
        SosService.instance.locationProvider = () async => null;

        await SosService.instance.activateSOS();
        final id = SosService.instance.activeLog!.id;

        await SosService.instance.cancelSOS();
        expect(SosService.instance.phase, SosPhase.completed);

        expect(
          (await DatabaseHelper.instance.getSosLog(id!))!.status,
          SosStatus.cancelled,
        );
      },
    );
  });

  group('Guardian contacts UI renders', () {
    testWidgets('shows empty state and add button', (tester) async {
      await tester.runAsync(() async {
        // Prime the database connection so the screen's initState query is
        // never left in flight across test teardown (which closes + deletes
        // the file); settle on the real event loop, not the fake clock.
        await DatabaseHelper.instance.database;
        await tester.pumpWidget(const MaterialApp(home: GuardianScreen()));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await tester.pump();
      });

      expect(find.text('Guardian Contacts'), findsOneWidget);
      expect(find.text('Add guardian'), findsWidgets);
      expect(find.text('No guardians added yet.'), findsOneWidget);
    });
  });

  group('Fake call screen renders', () {
    testWidgets('shows trigger UI', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: FakeCallScreen()));
      await tester.pump();

      expect(find.text('Fake Call'), findsOneWidget);
      expect(find.text('Start fake call'), findsOneWidget);
    });
  });

  group('SOS screen status states', () {
    testWidgets('shows all three status banners through the lifecycle', (
      tester,
    ) async {
      // The record plugin's AudioRecorder() posts a "create" method call on
      // first use; mock the channel so it does not throw in the test harness.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.record/messages'),
        (call) async => null,
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.record/messages'),
          null,
        );
      });

      SosService.instance.locationProvider = () async => null;

      await tester.runAsync(() async {
        // Prime the DB connection before the widget's initState / SOS writes.
        await DatabaseHelper.instance.database;
        await tester.pumpWidget(const MaterialApp(home: SosScreen()));
      });
      await tester.pump();
      expect(find.text('SOS Inactive'), findsOneWidget);

      // SOS activation writes to SQLite; run on the real event loop.
      await tester.runAsync(() => SosService.instance.activateSOS());
      await tester.pump();
      expect(find.text('SOS Activated'), findsOneWidget);

      await tester.runAsync(() => SosService.instance.completeSOS());
      await tester.pump();
      expect(find.text('SOS Resolved'), findsOneWidget);
    });
  });
}
