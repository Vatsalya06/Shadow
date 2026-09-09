import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/data/models/alert_outbox_item.dart';
import 'package:shadow_safety/data/models/user.dart';
import 'package:shadow_safety/features/sos/guardian_alert_service.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';

class _RecordingGateway implements GuardianAlertGateway {
  final List<(String phone, String message)> sms = [];
  final List<String> dials = [];
  final List<(String phone, String path)> videos = [];
  bool smsResult = true;
  bool videoResult = true;

  @override
  Future<bool> sendSms(String phone, String message) async {
    sms.add((phone, message));
    return smsResult;
  }

  @override
  Future<bool> sendRecording(String phone, String path) async {
    videos.add((phone, path));
    return videoResult;
  }

  @override
  Future<bool> dial(String phone) async {
    dials.add(phone);
    return true;
  }
}

void main() {
  late Directory tempDir;
  late _RecordingGateway gateway;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = Directory.systemTemp.createTempSync('shadow_guardian_test');
    DatabaseHelper.databasePathOverride = tempDir.path;
  });

  setUp(() async {
    await DatabaseHelper.instance.deleteDatabase();
    gateway = _RecordingGateway();
    GuardianAlertService.instance.gateway = gateway;
    GuardianAlertService.instance.resetForTest();
  });

  tearDown(() async {
    GuardianAlertService.instance.resetForTest();
    SosService.instance.reset();
    await DatabaseHelper.instance.deleteDatabase();
  });

  group('buildMessage', () {
    test('embeds the live location and a maps link when available', () {
      final body = GuardianAlertService.buildMessage(
        message: 'Come home',
        latitude: 28.6139,
        longitude: 77.2090,
      );
      expect(body, contains('Come home'));
      expect(body, contains('My location: 28.6139, 77.209'));
      expect(body, contains('https://maps.google.com/?q=28.6139,77.209'));
      expect(body, contains('SHADOW safety app'));
    });

    test(
      'falls back to a generic SOS line and omits location when missing',
      () {
        final body = GuardianAlertService.buildMessage(
          message: '',
          latitude: null,
          longitude: null,
        );
        expect(body, isNot(contains('maps.google.com')));
      },
    );

    test('normalizes phone numbers', () {
      expect(
        GuardianAlertService.normalizePhone('+91 98765 43210'),
        '+919876543210',
      );
      expect(GuardianAlertService.normalizePhone(' 112-aa '), '112');
    });
  });

  group('alert', () {
    test('does nothing when there are no guardians', () async {
      await GuardianAlertService.instance.alert(
        message: 'help',
        latitude: null,
        longitude: null,
      );
      expect(gateway.sms, isEmpty);
      expect(gateway.dials, isEmpty);
    });

    test('texts every guardian and auto-dials the first', () async {
      final db = DatabaseHelper.instance;
      await db.insertUser(User(name: 'Mom', phone: '+91 98765 43210'));
      await db.insertUser(User(name: 'Dad', phone: '123-456-7890'));

      await GuardianAlertService.instance.alert(
        message: 'Help me',
        latitude: 28.6,
        longitude: 77.2,
      );

      expect(gateway.sms.map((s) => s.$1).toSet(), {
        '1234567890',
        '+919876543210',
      });
      for (final (_, message) in gateway.sms) {
        expect(message, contains('Help me'));
        expect(message, contains('maps.google.com/?q=28.6,77.2'));
      }
      expect(gateway.dials, ['1234567890'],
          reason: 'auto-dial the first (most recently added) guardian');
      expect(GuardianAlertService.instance.recipients.length, 2);
      expect(GuardianAlertService.instance.anyFailed, isFalse);
    });

    test('adds 112 only when the "text 112" toggle is enabled', () async {
      final db = DatabaseHelper.instance;
      await db.insertUser(User(name: 'Mom', phone: '9876543210'));

      await GuardianAlertService.instance.alert(
        message: 'test',
        latitude: null,
        longitude: null,
      );
      expect(gateway.sms.map((s) => s.$1), ['9876543210']);

      await GuardianAlertService.instance.setText112(true);
      gateway.sms.clear();
      gateway.dials.clear();
      await GuardianAlertService.instance.alert(
        message: 'test',
        latitude: null,
        longitude: null,
      );
      expect(gateway.sms.map((s) => s.$1), ['9876543210', '112']);
      expect(gateway.dials, ['9876543210'], reason: '112 is never auto-dialed');
    });

    test('records a failed SMS so the UI can offer a retry', () async {
      await DatabaseHelper.instance.insertUser(
        User(name: 'Mom', phone: '9876543210'),
      );
      gateway.smsResult = false;

      await GuardianAlertService.instance.alert(
        message: 'help',
        latitude: null,
        longitude: null,
      );

      expect(GuardianAlertService.instance.recipients.single.sent, isFalse);
      expect(GuardianAlertService.instance.anyFailed, isTrue);
    });
  });

  group('recording send', () {
    test('sends the recording to every guardian without auto-dialing', () async {
      final db = DatabaseHelper.instance;
      await db.insertUser(User(name: 'Papa', phone: '+91 98765 43210'));
      await db.insertUser(User(name: 'Ma', phone: '1234567890'));

      await GuardianAlertService.instance.sendRecordingToGuardians(
        '/data/user/0/com.shadow.shadow_safety/app_flutter/sos_video.mp4',
      );

      expect(gateway.dials, isEmpty);
      expect(gateway.videos.map((v) => v.$1).toSet(), {
        '1234567890',
        '+919876543210',
      });
      for (final (_, path) in gateway.videos) {
        expect(path, contains('sos_video.mp4'));
      }
      expect(GuardianAlertService.instance.recordingSendFailed, isFalse);
    });

    test('a failed MMS is queued and surfaced for auto-resend', () async {
      await DatabaseHelper.instance.insertUser(
        User(name: 'Ma', phone: '9876543210'),
      );
      gateway.videoResult = false;

      await GuardianAlertService.instance
          .sendRecordingToGuardians('/tmp/a.mp4');

      expect(GuardianAlertService.instance.recordingSendFailed, isTrue);
      expect(
        GuardianAlertService.instance.lastRecordingNote,
        contains('queued'),
      );
      expect(GuardianAlertService.instance.pendingOutboxCount, 1);

      gateway.videoResult = true;
      await GuardianAlertService.instance.resendLastRecording();
      expect(GuardianAlertService.instance.recordingSendFailed, isFalse);
      expect(gateway.videos.map((v) => v.$2), ['/tmp/a.mp4', '/tmp/a.mp4']);
    });

    test('does nothing without guardians, keeping lastRecordingNote null', () async {
      await GuardianAlertService.instance.sendRecordingToGuardians('/tmp/a.mp4');
      expect(gateway.videos, isEmpty);
      expect(GuardianAlertService.instance.lastRecordingNote, isNull);
    });
  });

  group('offline outbox', () {
    test('failed SMS alerts are queued for auto-resend', () async {
      final db = DatabaseHelper.instance;
      await db.insertUser(User(name: 'Papa', phone: '+91 98765 43210'));
      await db.insertUser(User(name: 'Ma', phone: '1234567890'));
      gateway.smsResult = false;

      await GuardianAlertService.instance.alert(
        message: 'help',
        latitude: null,
        longitude: null,
      );

      expect(GuardianAlertService.instance.pendingOutboxCount, 2);
      expect(await db.getPendingOutboxCount(), 2);
      final items = await db.getUndeliveredOutboxItems();
      expect(items.map((i) => i.phone).toSet(), {
        '1234567890',
        '+919876543210',
      });
      for (final item in items) {
        expect(item.kind, 'sms');
        expect(item.payload, contains('help'));
      }
    });

    test('flushOutbox retries and marks delivered once signal returns',
        () async {
      final db = DatabaseHelper.instance;
      await db.insertUser(User(name: 'Ma', phone: '9876543210'));
      gateway.smsResult = false;

      await GuardianAlertService.instance.alert(
        message: 'come home',
        latitude: 28.6,
        longitude: 77.2,
      );
      expect(await db.getPendingOutboxCount(), 1);

      // Still offline: stays queued, attempt count grows.
      final remain = await GuardianAlertService.instance.flushOutbox();
      expect(remain, 1);
      expect(await db.getPendingOutboxCount(), 1);
      expect(
        (await db.getUndeliveredOutboxItems()).single.attempts,
        1,
      );

      // Signal returns: next flush delivers.
      gateway.smsResult = true;
      final remainAfter = await GuardianAlertService.instance.flushOutbox();
      expect(remainAfter, 0);
      expect(await db.getPendingOutboxCount(), 0);
      expect(
        await db.getUndeliveredOutboxItems(),
        isEmpty,
      );
      final sent = gateway.sms.where((s) => s.$1 == '9876543210');
      expect(sent.length, 3,
          reason: 'original + failed-flush retry + successful automatic retry');
    });

    test('flushOutbox is re-entrancy safe', () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));
      gateway.smsResult = false;
      await GuardianAlertService.instance.alert(
        message: 'help',
        latitude: null,
        longitude: null,
      );

      final results = await Future.wait([
        GuardianAlertService.instance.flushOutbox(),
        GuardianAlertService.instance.flushOutbox(),
      ]);
      expect(results[0], results[1]);
      expect(await DatabaseHelper.instance.getPendingOutboxCount(), 1);
    });

    test('refreshPendingCount restores the queued count from DB', () async {
      GuardianAlertService.instance.resetForTest();
      await DatabaseHelper.instance.insertOutboxItem(
        (AlertOutboxItem(
          kind: 'sms',
          phone: '9876543210',
          payload: 'SOS — I need help!',
          recipientName: 'Ma',
          createdAt: DateTime.now(),
        )),
      );

      await GuardianAlertService.instance.refreshPendingCount();
      expect(GuardianAlertService.instance.pendingOutboxCount, 1);
    });
  });

  group('SosService integration', () {
    test('activation invokes the guardian-alert hook with location', () async {
      final calls = <({String message, double? lat, double? lng})>[];
      SosService.instance.onSosActivated =
          ({required message, required latitude, required longitude}) async {
            calls.add((message: message, lat: latitude, lng: longitude));
          };
      SosService.instance.locationProvider = () async => Position(
        latitude: 11.5,
        longitude: 76.9,
        timestamp: DateTime.now(),
        accuracy: 5,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );

      await SosService.instance.activateSOS(message: 'panic');

      expect(calls.length, 1);
      expect(calls.single.message, 'panic');
      expect(calls.single.lat, 11.5);
      expect(calls.single.lng, 76.9);
      expect(calls.single.lat, isNotNull);
      expect(calls.single.lng, isNotNull);
    });

    test('a failing hook never breaks SOS activation', () async {
      SosService.instance.onSosActivated =
          ({required message, required latitude, required longitude}) async {
            throw StateError('network down');
          };
      SosService.instance.locationProvider = () async => null;

      final ok = await SosService.instance.activateSOS();
      expect(ok, isTrue);
      expect(SosService.instance.phase, SosPhase.activated);
    });
  });
}
