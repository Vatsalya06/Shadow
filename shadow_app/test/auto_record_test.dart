import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/features/sos/recording_service.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';

// Auto-record: when SOS activates the app automatically starts recording,
// stops & saves on complete, and discards on cancel. Also covers the
// front/back camera preference toggle.
//
// The hooks are injected on SosService so no camera/mic plugin is touched here.

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // RecordingService.instance builds an AudioRecorder() whose constructor
    // calls the record plugin's channel; mock it so the test harness can
    // instantiate the singleton without a real device.
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.record/messages'),
      (call) async => null,
    );
    TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '${Directory.systemTemp.path}/naig/shadower',
    );
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.databasePathOverride =
        Directory.systemTemp.createTempSync('shadow_auto_record').path;
  });

  tearDown(() async {
    await RecordingService.instance.resetSessionForTest();
    RecordingService.instance.debugSessionOverride = false;
    RecordingService.instance.testSegmentDuration = null;
    RecordingService.instance.onSegmentSaved = null;
    await DatabaseHelper.instance.deleteDatabase();
    SosService.instance.reset();
    SosService.instance.onActivateAutoRecord = null;
    SosService.instance.onCompleteStopRecord = null;
    SosService.instance.onCancelDiscardRecord = null;
  });

  group('Auto-record on SOS', () {
    test('activateSOS starts recording', () async {
      var started = 0;
      SosService.instance.locationProvider = () async => null;
      SosService.instance.onActivateAutoRecord = () async => started++;

      await SosService.instance.activateSOS();
      expect(started, 1);
    });

    test('completeSOS stops & saves recording', () async {
      var started = 0;
      var stopped = 0;
      SosService.instance.locationProvider = () async => null;
      SosService.instance.onActivateAutoRecord = () async => started++;
      SosService.instance.onCompleteStopRecord = () async => stopped++;

      await SosService.instance.activateSOS();
      await SosService.instance.completeSOS();

      expect(started, 1);
      expect(stopped, 1);
      expect(stopped >= started, isTrue);
    });

    test('cancelSOS discards the recording instead of saving', () async {
      var saved = 0;
      var cancelled = 0;
      SosService.instance.locationProvider = () async => null;
      SosService.instance.onCompleteStopRecord = () async => saved++;
      SosService.instance.onCancelDiscardRecord = () async => cancelled++;

      await SosService.instance.activateSOS();
      await SosService.instance.cancelSOS();

      expect(saved, 0);
      expect(cancelled, 1);
    });

    test('sos service without hooks does not throw', () async {
      SosService.instance.locationProvider = () async => null;
      await SosService.instance.activateSOS();
      await SosService.instance.completeSOS();
      SosService.instance.reset();
      await SosService.instance.activateSOS();
      await SosService.instance.cancelSOS();
    });

    test('a failing recorder never breaks the SOS state machine', () async {
      var failRecords = 0;
      SosService.instance.locationProvider = () async => null;
      SosService.instance.onActivateAutoRecord = () async {
        failRecords++;
        throw Exception('no camera');
      };

      final ok = await SosService.instance.activateSOS();
      expect(ok, isTrue);
      expect(SosService.instance.phase, SosPhase.activated);
      expect(failRecords, 1);
    });
  });

  group('Camera preference toggle', () {
    test('flips between front and back when idle', () async {
      final service = RecordingService.instance;
      expect(service.preferredLens.name, 'front');

      await service.flipCamera();
      expect(service.preferredLens.name, 'back');

      await service.flipCamera();
      expect(service.preferredLens.name, 'front');
    });
  });

  group('Auto-segmentation rollover', () {
    test('saves the segment, notifies, and restarts a fresh one while SOS '
        'is active', () async {
      final service = RecordingService.instance;
      service.debugSessionOverride = true;
      service.testSegmentDuration = const Duration(milliseconds: 50);
      final savedPaths = <String>[];
      service.onSegmentSaved = (path) async => savedPaths.add(path);

      SosService.instance.locationProvider = () async => null;
      SosService.instance.onActivateAutoRecord = service.startRecording;
      await SosService.instance.activateSOS();
      expect(service.isRecording, isTrue);
      expect(service.segmentNumber, 1);

      await _until(() => service.segmentNumber >= 2);

      expect(savedPaths.length, 1);
      expect(savedPaths.single, contains('sos_recording'));
      expect(service.isRecording, isTrue,
          reason: 'the next segment starts automatically');

      await _until(() => service.segmentNumber >= 3);
      expect(savedPaths.length, 2);
    });

    test('rollover during idle SOS stops and does not restart', () async {
      final service = RecordingService.instance;
      service.debugSessionOverride = true;
      service.testSegmentDuration = const Duration(milliseconds: 50);
      final savedPaths = <String>[];
      service.onSegmentSaved = (path) async => savedPaths.add(path);

      await service.startRecording();
      await Future<void>.delayed(const Duration(milliseconds: 130));

      expect(savedPaths.length, 1);
      expect(service.segmentNumber, 1,
          reason: 'no auto-restart outside an active SOS');
      expect(service.isRecording, isFalse);
    });

    test('stopRecording cancels the segment timer', () async {
      final service = RecordingService.instance;
      service.debugSessionOverride = true;
      service.testSegmentDuration = const Duration(milliseconds: 50);
      final savedPaths = <String>[];
      service.onSegmentSaved = (path) async => savedPaths.add(path);

      await service.startRecording();
      await service.stopRecording();

      await Future<void>.delayed(const Duration(milliseconds: 130));
      expect(savedPaths, isEmpty);
      expect(service.isRecording, isFalse);
      expect(service.segmentNumber, 1);
    });
  });
}

/// Polls until [condition] holds or [timeout] elapses; tolerates real-timer
/// jitter so rollover assertions don't depend on exact 50ms boundaries.
Future<void> _until(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) break;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}