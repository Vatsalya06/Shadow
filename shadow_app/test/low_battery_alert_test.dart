import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/data/models/user.dart';
import 'package:shadow_safety/features/sos/guardian_alert_service.dart';
import 'package:shadow_safety/features/sos/low_battery_alert.dart';

class _FakeDevice implements DeviceGateway {
  int battery = 100;

  @override
  Future<int> getBatteryLevel() async => battery;
}

class _FakeGuardianGateway implements GuardianAlertGateway {
  final List<(String phone, String message)> sms = [];
  final List<String> dials = [];
  bool smsResult = true;

  @override
  Future<bool> sendSms(String phone, String message) async {
    sms.add((phone, message));
    return smsResult;
  }

  @override
  Future<bool> sendRecording(String phone, String path) async => true;

  @override
  Future<bool> dial(String phone) async {
    dials.add(phone);
    return true;
  }
}

void main() {
  late Directory tempDir;
  late _FakeDevice device;
  late _FakeGuardianGateway gateway;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = Directory.systemTemp.createTempSync('shadow_lowbatt_test');
    DatabaseHelper.databasePathOverride = tempDir.path;
  });

  setUp(() async {
    await DatabaseHelper.instance.deleteDatabase();
    device = _FakeDevice()..battery = 100;
    gateway = _FakeGuardianGateway();
    GuardianAlertService.instance.gateway = gateway;
    GuardianAlertService.instance.resetForTest();
    LowBatteryAlert.instance.device = device;
    LowBatteryAlert.instance.resetForTest();
  });

  tearDown(() async {
    GuardianAlertService.instance.resetForTest();
    LowBatteryAlert.instance.resetForTest();
    await DatabaseHelper.instance.deleteDatabase();
  });

  group('estimateEtaMinutes', () {
    test('1000 m at 10 m/s is about 1.7 minutes', () {
      final eta = LowBatteryAlert.estimateEtaMinutes(
        fromLat: 0,
        fromLng: 0,
        destination: const DestinationPin(
          latitude: 0.0089832,
          longitude: 0,
        ),
        speedMps: 10,
      );
      expect(eta, closeTo(1.67, 0.2));
    });

    test('assumes walking speed when the device reports no velocity', () {
      final eta = LowBatteryAlert.estimateEtaMinutes(
        fromLat: 0,
        fromLng: 0,
        destination: const DestinationPin(
          latitude: 0.0089832,
          longitude: 0,
        ),
        speedMps: 0,
      );
      expect(eta, closeTo(1000 / 1.4 / 60, 0.5));
    });
  });

  group('buildMessage', () {
    test('includes battery + live location and no ETA without a pin', () {
      final body = LowBatteryAlert.buildMessage(
        battery: 5,
        latitude: 28.6139,
        longitude: 77.209,
      );
      expect(body, contains('Battery low (~5%)'));
      expect(body, contains('My location: 28.6139, 77.209'));
      expect(body, contains('maps.google.com/?q=28.6139,77.209'));
      expect(body, isNot(contains('ETA')));
    });

    test('adds an ETA line when a destination pin exists', () {
      final body = LowBatteryAlert.buildMessage(
        battery: 8,
        latitude: 0,
        longitude: 0,
        destination: const DestinationPin(
          latitude: 0.0089832,
          longitude: 0,
          label: 'Home',
        ),
        speedMps: 10,
      );
      expect(body, contains('ETA to Home'));
    });
  });

  group('destination cache', () {
    test('setDestination caches the pin and clearDestination drops it',
        () async {
      expect(LowBatteryAlert.instance.cachedDestination, isNull);

      await LowBatteryAlert.instance.setDestination(
        const DestinationPin(latitude: 28.6, longitude: 77.2, label: 'Home'),
      );
      expect(LowBatteryAlert.instance.cachedDestination?.label, 'Home');

      await LowBatteryAlert.instance.clearDestination();
      expect(LowBatteryAlert.instance.cachedDestination, isNull);
    });

    test('refreshDestinationCache loads a saved pin from the DB', () async {
      await LowBatteryAlert.instance.setDestination(
        const DestinationPin(
          latitude: 28.6,
          longitude: 77.2,
          label: 'Work',
        ),
      );
      LowBatteryAlert.instance.resetForTest();
      LowBatteryAlert.instance.cachedDestination; // keep analyzer happy

      await LowBatteryAlert.instance.refreshDestinationCache();
      expect(LowBatteryAlert.instance.cachedDestination?.label, 'Work');
      expect(LowBatteryAlert.instance.cachedDestination?.longitude, 77.2);
    });
  });

  group('poll', () {
    test('sends a low-battery alert to guardians once below threshold',
        () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));
      device.battery = 5;

      final sent = await LowBatteryAlert.instance.poll();

      expect(sent, isTrue);
      expect(gateway.sms.length, 1);
      expect(gateway.sms.single.$2, contains('Battery low (~5%)'));
      expect(gateway.dials, isEmpty, reason: 'informational, not SOS');
    });

    test('does not re-send within the same low-battery episode', () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));
      device.battery = 5;

      expect(await LowBatteryAlert.instance.poll(), isTrue);
      expect(await LowBatteryAlert.instance.poll(), isFalse);
      expect(gateway.sms.length, 1);
    });

    test('re-arms after charging and alerts again on the next drop', () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));

      device.battery = 5;
      await LowBatteryAlert.instance.poll();
      expect(gateway.sms.length, 1);

      device.battery = 100;
      await LowBatteryAlert.instance.poll();

      device.battery = 5;
      expect(await LowBatteryAlert.instance.poll(), isTrue);
      expect(gateway.sms.length, 2);
    });

    test('queues undelivered low-battery messages into the outbox', () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));
      gateway.smsResult = false;
      device.battery = 3;

      await LowBatteryAlert.instance.poll();

      expect(await DatabaseHelper.instance.getPendingOutboxCount(), 1);
      expect(GuardianAlertService.instance.pendingOutboxCount, 1);

      gateway.smsResult = true;
      await GuardianAlertService.instance.flushOutbox();
      expect(await DatabaseHelper.instance.getPendingOutboxCount(), 0,
          reason: 'auto-resend once signal returns');
    });
  });
}