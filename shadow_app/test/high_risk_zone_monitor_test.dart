import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/data/models/user.dart';
import 'package:shadow_safety/features/safety/risk/high_risk_zone_monitor.dart';
import 'package:shadow_safety/features/safety/risk/risk_data_store.dart';
import 'package:shadow_safety/features/sos/guardian_alert_service.dart';
import 'package:shadow_safety/features/sos/low_battery_alert.dart';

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

Position _position(double lat, double lng) => Position(
      latitude: lat,
      longitude: lng,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speedAccuracy: 0,
      speed: 0,
      timestamp: DateTime.now(),
      accuracy: 10,
    );

/// A single city marker. Bangalore at (12.9716, 77.5946) with a critical
/// modal risk; everything else is outside the 150 km grid.
String _bangaloreCriticalJson() => '''
  {
    "format_version": 1,
    "classes": ["Critical", "High", "Low", "Medium"],
    "cells": {
      "12.97_77.59": {
        "lat": 12.9716, "lon": 77.5946, "city": "Bangalore",
        "modal_level": 0,
        "by_time": []
      }
    }
  }
  ''';

void main() {
  late Directory tempDir;
  late _FakeGuardianGateway gateway;
  late HighRiskZoneMonitor monitor;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = Directory.systemTemp.createTempSync('shadow_heatrisk_test');
    DatabaseHelper.databasePathOverride = tempDir.path;
  });

  setUp(() async {
    await DatabaseHelper.instance.deleteDatabase();
    gateway = _FakeGuardianGateway();
    GuardianAlertService.instance.gateway = gateway;
    GuardianAlertService.instance.resetForTest();
    LowBatteryAlert.instance.resetForTest();

    monitor = HighRiskZoneMonitor.instance;
    monitor.resetForTest();
    final store = RiskDataStore()..ingestDatasetJson(_bangaloreCriticalJson());
    monitor.store = store;
    await monitor.setEnabled(true);
  });

  tearDown(() async {
    GuardianAlertService.instance.resetForTest();
    LowBatteryAlert.instance.resetForTest();
    monitor.resetForTest();
    await DatabaseHelper.instance.deleteDatabase();
  });

  group('poll — high-risk zone detection', () {
    test('sends a guardian alert once inside a High/Critical cell', () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));
      monitor.positionProvider = () async => _position(12.9716, 77.5946);

      final sent = await monitor.poll();

      expect(sent, isTrue);
      expect(gateway.sms.length, 1);
      expect(gateway.sms.single.$2, contains('Critical risk'));
      expect(gateway.sms.single.$2, contains('Bangalore'));
      expect(gateway.sms.single.$2, contains('maps.google.com'));
      expect(gateway.dials, isEmpty, reason: 'informational, not SOS');
    });

    test('does not re-send within the same high-risk episode', () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));
      monitor.positionProvider = () async => _position(12.9716, 77.5946);

      expect(await monitor.poll(), isTrue);
      expect(await monitor.poll(), isFalse);
      expect(gateway.sms.length, 1);
    });

    test('re-arms after leaving the zone and alerts again on re-entry',
        () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));

      var lat = 12.9716;
      monitor.positionProvider = () async => _position(lat, 77.5946);

      expect(await monitor.poll(), isTrue);
      expect(gateway.sms.length, 1);

      // Safely away (Delhi) — re-arms.
      lat = 28.6139;
      await monitor.poll();
      expect(gateway.sms.length, 1);

      // Back inside.
      lat = 12.9716;
      expect(await monitor.poll(), isTrue);
      expect(gateway.sms.length, 2);
    });

    test('does nothing when the feature is disabled', () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));
      await monitor.setEnabled(false);
      monitor.positionProvider = () async => _position(12.9716, 77.5946);

      final sent = await monitor.poll();

      expect(sent, isFalse);
      expect(gateway.sms, isEmpty);
    });

    test('is silent outside a modeled city (no risk data nearby)', () async {
      await DatabaseHelper.instance
          .insertUser(User(name: 'Ma', phone: '9876543210'));
      monitor.positionProvider = () async => _position(28.6139, 77.209);

      final sent = await monitor.poll();

      expect(sent, isFalse);
      expect(gateway.sms, isEmpty);
    });
  });

  group('poll — safe-route warning', () {
    test('logs one route warning when a set destination crosses a hot zone',
        () async {
      monitor.positionProvider = () async => _position(12.9716, 77.5946);
      await LowBatteryAlert.instance.setDestination(const DestinationPin(
        latitude: 12.9716,
        longitude: 77.5946,
        label: 'Bangalore',
      ));

      await monitor.poll();
      await monitor.poll();

      final logs = await DatabaseHelper.instance
          .getActivityLogsByType('safety');
      final warnings = logs
          .where((l) => l.detail.contains('passes through'))
          .toList();
      expect(warnings, hasLength(1), reason: 'warn once per journey');
    });

    test('clears the route warning when the destination is safe again',
        () async {
      monitor.positionProvider = () async => _position(12.9716, 77.5946);
      await LowBatteryAlert.instance.setDestination(const DestinationPin(
        latitude: 12.9716,
        longitude: 77.5946,
        label: 'Bangalore',
      ));
      await monitor.poll();
      expect(
        await DatabaseHelper.instance.getSetting(
            HighRiskZoneMonitor.settingKeyRouteWarned),
        '1',
      );

      // Move far outside the modeled grid (Delhi) with a destination there —
      // neither the current point nor the route hits any hot zone.
      monitor.positionProvider = () async => _position(28.6139, 77.209);
      await LowBatteryAlert.instance.setDestination(const DestinationPin(
        latitude: 28.6139,
        longitude: 77.209,
        label: 'Delhi',
      ));
      await monitor.poll();
      expect(
        await DatabaseHelper.instance.getSetting(
            HighRiskZoneMonitor.settingKeyRouteWarned),
        '',
      );
    });
  });
}