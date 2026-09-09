import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/data/models/user.dart';
import 'package:shadow_safety/data/models/sos_log.dart';
import 'package:shadow_safety/data/models/activity_log.dart';
import 'package:shadow_safety/data/models/cached_risk_data.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.databasePathOverride =
        Directory.systemTemp.createTempSync('shadow_db_test').path;
  });

  tearDown(() async {
    await DatabaseHelper.instance.deleteDatabase();
  });

  test('CRUD + persistence across restart for all four tables', () async {
    final helper = DatabaseHelper.instance;

    final vatsalyaId = await helper.insertUser(
      User(name: 'Vatsalya', phone: '9876543210', email: 'v@shadow.app'),
    );
    await helper.insertUser(
      User(name: 'Tanu', phone: '1234567890'),
    );

    final sosId = await helper.insertSosLog(
      SosLog(
        timestamp: DateTime.now(),
        latitude: 28.6139,
        longitude: 77.2090,
        message: 'test sos',
        status: SosStatus.activated,
      ),
    );

    await helper.insertActivityLog(
      ActivityLog(type: 'check_in', detail: 'user responded SAFE'),
    );
    await helper.insertActivityLog(
      ActivityLog(type: 'sos', detail: 'so activated'),
    );

    final riskId = await helper.insertCachedRiskData(
      CachedRiskData(
        latitude: 28.6139,
        longitude: 77.2090,
        riskScore: 0.75,
        riskLevel: 'HIGH',
      ),
    );

    // Read back
    expect((await helper.getAllUsers()).length, 2);
    expect((await helper.getAllSosLogs()).length, 1);
    expect((await helper.getAllActivityLogs()).length, 2);
    expect((await helper.getAllCachedRiskData()).length, 1);

    final sosLog = await helper.getSosLog(sosId);
    expect(sosLog, isNotNull);
    expect(sosLog!.status, SosStatus.activated);
    expect(sosLog.latitude, 28.6139);

    final risk = await helper.getCachedRiskDataById(riskId);
    expect(risk, isNotNull);
    expect(risk!.riskLevel, 'HIGH');
    expect(risk.riskScore, 0.75);

    // Simulate app restart: close the database completely.
    await helper.close();

    // Re-open fresh — data must still be there.
    final reopened = await helper.database;
    expect(reopened.isOpen, isTrue);
    expect((await helper.getAllUsers()).length, 2);
    expect((await helper.getAllSosLogs()).length, 1);

    final user = await helper.getUser(vatsalyaId);
    expect(user!.name, 'Vatsalya');

    // Update flows
    final updatedStatus = (sosLog.copyWith(status: SosStatus.completed));
    final updateCount = await DatabaseHelper.instance.updateSosLog(updatedStatus);
    expect(updateCount, 1);
    expect(
      (await helper.getSosLog(sosId))!.status,
      SosStatus.completed,
    );

    // Delete flows
    expect(await helper.deleteUser(user.id!), 1);
    expect((await helper.getAllUsers()).length, 1);
  });

  test('risk data near-lookup filters by approximate radius', () async {
    final helper = DatabaseHelper.instance;
    // Around India Gate: 28.6129, 77.2295
    await helper.insertCachedRiskData(
      CachedRiskData(
          latitude: 28.613000, longitude: 77.229000, riskLevel: 'MED'),
    );
    await helper.insertCachedRiskData(
      CachedRiskData(
          latitude: 29.000000, longitude: 77.229000, riskLevel: 'FAR'),
    );

    final near = await helper.getCachedRiskDataNear(28.6129, 77.2295, 2000);
    expect(near.length, 1);
    expect(near.first.riskLevel, 'MED');
  });

  test('upsertManyCachedRiskData inserts new rows and keeps existing ones',
      () async {
    final helper = DatabaseHelper.instance;
    await helper.insertCachedRiskData(
      CachedRiskData(latitude: 28.6139, longitude: 77.2090, riskLevel: 'LOW'),
    );

    await helper.upsertManyCachedRiskData([
      CachedRiskData(latitude: 12.9716, longitude: 77.5946, riskLevel: 'HIGH'),
      CachedRiskData(latitude: 13.0827, longitude: 80.2707, riskLevel: 'MED'),
    ]);

    final all = await helper.getAllCachedRiskData();
    expect(all.length, 3);
    expect(all.any((r) => r.riskLevel == 'HIGH'), isTrue);
    expect(all.where((r) => r.riskLevel == 'LOW'), hasLength(1),
        reason: 'existing rows are preserved');
  });

  test('sos status filter returns only matching statuses', () async {
    final helper = DatabaseHelper.instance;
    await helper.insertSosLog(
      SosLog(timestamp: DateTime.now(), status: SosStatus.activated),
    );
    await helper.insertSosLog(
      SosLog(timestamp: DateTime.now(), status: SosStatus.completed),
    );

    final active = await helper.getSosLogsByStatus(SosStatus.activated);
    expect(active.length, 1);
    expect(active.first.status, SosStatus.activated);
  });
}