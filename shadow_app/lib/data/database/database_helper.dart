import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

import '../models/user.dart';
import '../models/sos_log.dart';
import '../models/activity_log.dart';
import '../models/cached_risk_data.dart';
import '../models/voice_print.dart';
import '../../features/fake_call/fake_call_schedule.dart';
import '../models/emergency_contact.dart';
import '../models/alert_outbox_item.dart';
import '../models/recording_segment.dart';

class DatabaseHelper {
  DatabaseHelper._privateConstructor();
  static final DatabaseHelper instance = DatabaseHelper._privateConstructor();

  static const String dbName = 'shadow_safety.db';
  static const int dbVersion = 6;

  static const String tableUsers = 'users';
  static const String tableSosLogs = 'sos_logs';
  static const String tableActivityLogs = 'activity_logs';
  static const String tableCachedRiskData = 'cached_risk_data';
  static const String tableVoicePrints = 'voice_prints';
  static const String tableFakeCallSchedules = 'fake_call_schedules';
  static const String tableEmergencyContacts = 'emergency_contacts';
  static const String tableSettings = 'settings';
  static const String tableAlertOutbox = 'alert_outbox';
  static const String tableRecordingSegments = 'recording_segments';

  Database? _database;

  @visibleForTesting
  static String? databasePathOverride;

  Future<Database> get database async {
    _database ??= await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final databasesPath = databasePathOverride ?? await getDatabasesPath();
    final path = join(databasesPath, dbName);
    return openDatabase(
      path,
      version: dbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
    );
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableVoicePrints (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          safe_word TEXT NOT NULL,
          wav_path TEXT NOT NULL,
          fingerprint_json TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
    }
    if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableFakeCallSchedules (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          caller_name TEXT NOT NULL,
          mode TEXT NOT NULL,
          hour INTEGER NOT NULL DEFAULT 0,
          minute INTEGER NOT NULL DEFAULT 0,
          interval_minutes INTEGER NOT NULL DEFAULT 30,
          enabled INTEGER NOT NULL DEFAULT 1,
          created_at TEXT NOT NULL,
          last_triggered_at TEXT
        )
      ''');
    }
    if (oldVersion < 4) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableEmergencyContacts (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          phone TEXT NOT NULL,
          deletable INTEGER NOT NULL DEFAULT 1,
          sort_order INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableSettings (
          key TEXT PRIMARY KEY,
          value TEXT
        )
      ''');
      await seedEmergencyContacts(db);
    }
    if (oldVersion < 5) {
      await db.execute(_createAlertOutbox);
    }
    if (oldVersion < 6) {
      await db.execute(_createRecordingSegments);
    }
  }

  static const String _createAlertOutbox = '''
    CREATE TABLE IF NOT EXISTS $tableAlertOutbox (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      kind TEXT NOT NULL,
      phone TEXT NOT NULL,
      payload TEXT NOT NULL,
      recipient_name TEXT,
      attempts INTEGER NOT NULL DEFAULT 0,
      delivered INTEGER NOT NULL DEFAULT 0,
      last_attempt_at TEXT,
      created_at TEXT NOT NULL
    )
  ''';

  static const String _createRecordingSegments = '''
    CREATE TABLE IF NOT EXISTS $tableRecordingSegments (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      sos_log_id INTEGER,
      segment_number INTEGER NOT NULL DEFAULT 1,
      started_at TEXT NOT NULL,
      ended_at TEXT,
      gallery_uri TEXT,
      staging_path TEXT,
      size_bytes INTEGER,
      cloud_object_key TEXT,
      cloud_url TEXT,
      upload_status TEXT NOT NULL DEFAULT 'pending',
      notify_status TEXT NOT NULL DEFAULT 'pending',
      attempts INTEGER NOT NULL DEFAULT 0,
      last_error TEXT,
      created_at TEXT NOT NULL
    )
  ''';

  /// Compulsory India-wide emergency numbers. Non-deletable.
  static const List<Map<String, Object>> _emergencySeed = [
    {'name': '112 Emergency (Unified)', 'phone': '112', 'sort_order': 1},
    {'name': 'Police', 'phone': '100', 'sort_order': 2},
    {'name': 'Ambulance', 'phone': '108', 'sort_order': 3},
    {'name': 'Women Helpline', 'phone': '1091', 'sort_order': 4},
    {'name': 'Child Helpline', 'phone': '1098', 'sort_order': 5},
    {'name': 'Fire', 'phone': '101', 'sort_order': 6},
  ];

  Future<void> seedEmergencyContacts(Database db) async {
    for (final entry in _emergencySeed) {
      await db.insert(tableEmergencyContacts, {
        'name': entry['name'],
        'phone': entry['phone'],
        'deletable': 0,
        'sort_order': entry['sort_order'],
      });
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE $tableUsers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        phone TEXT,
        email TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableSosLogs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        timestamp TEXT NOT NULL,
        latitude REAL,
        longitude REAL,
        message TEXT,
        recording_path TEXT,
        status TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableActivityLogs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        type TEXT NOT NULL,
        detail TEXT NOT NULL,
        timestamp TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableCachedRiskData (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        latitude REAL NOT NULL,
        longitude REAL NOT NULL,
        risk_score REAL,
        risk_level TEXT,
        extra_data TEXT,
        cached_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableVoicePrints (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        safe_word TEXT NOT NULL,
        wav_path TEXT NOT NULL,
        fingerprint_json TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableFakeCallSchedules (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        caller_name TEXT NOT NULL,
        mode TEXT NOT NULL,
        hour INTEGER NOT NULL DEFAULT 0,
        minute INTEGER NOT NULL DEFAULT 0,
        interval_minutes INTEGER NOT NULL DEFAULT 30,
        enabled INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        last_triggered_at TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableEmergencyContacts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        phone TEXT NOT NULL,
        deletable INTEGER NOT NULL DEFAULT 1,
        sort_order INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableSettings (
        key TEXT PRIMARY KEY,
        value TEXT
      )
    ''');

    await db.execute(_createAlertOutbox);
    await db.execute(_createRecordingSegments);

    await seedEmergencyContacts(db);
  }

  Future<void> close() async {
    final db = _database;
    if (db != null) {
      await db.close();
      _database = null;
    }
  }

  Future<void> deleteDatabase() async {
    await close();
    final databasesPath = databasePathOverride ?? await getDatabasesPath();
    final path = join(databasesPath, dbName);
    await databaseFactory.deleteDatabase(path);
  }

  // ==============================
  // USERS
  // ==============================
  Future<int> insertUser(User user) async {
    final db = await database;
    return db.insert(tableUsers, user.toMap()..remove('id'));
  }

  Future<List<User>> getAllUsers() async {
    final db = await database;
    final rows = await db.query(tableUsers, orderBy: 'created_at DESC');
    return rows.map((m) => User.fromMap(m)).toList();
  }

  Future<User?> getUser(int id) async {
    final db = await database;
    final rows = await db.query(
      tableUsers,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return User.fromMap(rows.first);
  }

  Future<int> updateUser(User user) async {
    final db = await database;
    final id = user.id;
    if (id == null) {
      throw ArgumentError('User must have an id to update');
    }
    return db.update(
      tableUsers,
      user.toMap(),
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteUser(int id) async {
    final db = await database;
    return db.delete(tableUsers, where: 'id = ?', whereArgs: [id]);
  }

  // ==============================
  // SOS LOGS
  // ==============================
  Future<int> insertSosLog(SosLog log) async {
    final db = await database;
    return db.insert(tableSosLogs, log.toMap()..remove('id'));
  }

  Future<List<SosLog>> getAllSosLogs() async {
    final db = await database;
    final rows = await db.query(tableSosLogs, orderBy: 'timestamp DESC');
    return rows.map((m) => SosLog.fromMap(m)).toList();
  }

  Future<SosLog?> getSosLog(int id) async {
    final db = await database;
    final rows = await db.query(
      tableSosLogs,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SosLog.fromMap(rows.first);
  }

  Future<List<SosLog>> getSosLogsByStatus(SosStatus status) async {
    final db = await database;
    final rows = await db.query(
      tableSosLogs,
      where: 'status = ?',
      whereArgs: [status.name],
      orderBy: 'timestamp DESC',
    );
    return rows.map((m) => SosLog.fromMap(m)).toList();
  }

  Future<int> updateSosLog(SosLog log) async {
    final db = await database;
    final id = log.id;
    if (id == null) {
      throw ArgumentError('SosLog must have an id to update');
    }
    return db.update(
      tableSosLogs,
      log.toMap(),
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteSosLog(int id) async {
    final db = await database;
    return db.delete(tableSosLogs, where: 'id = ?', whereArgs: [id]);
  }

  // ==============================
  // ACTIVITY LOGS
  // ==============================
  Future<int> insertActivityLog(ActivityLog log) async {
    final db = await database;
    return db.insert(tableActivityLogs, log.toMap()..remove('id'));
  }

  Future<List<ActivityLog>> getAllActivityLogs() async {
    final db = await database;
    final rows = await db.query(tableActivityLogs, orderBy: 'timestamp DESC');
    return rows.map((m) => ActivityLog.fromMap(m)).toList();
  }

  Future<List<ActivityLog>> getActivityLogsByType(String type) async {
    final db = await database;
    final rows = await db.query(
      tableActivityLogs,
      where: 'type = ?',
      whereArgs: [type],
      orderBy: 'timestamp DESC',
    );
    return rows.map((m) => ActivityLog.fromMap(m)).toList();
  }

  Future<int> deleteActivityLog(int id) async {
    final db = await database;
    return db.delete(tableActivityLogs, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> clearActivityLogs() async {
    final db = await database;
    return db.delete(tableActivityLogs);
  }

  // ==============================
  // CACHED RISK DATA
  // ==============================
  Future<int> insertCachedRiskData(CachedRiskData data) async {
    final db = await database;
    return db.insert(tableCachedRiskData, data.toMap()..remove('id'));
  }

  /// Bulk upsert for the team's heatmap feed. Rows with an id replace the
  /// existing row (ConflictAlgorithm.replace); rows without an id append.
  Future<void> upsertManyCachedRiskData(List<CachedRiskData> data) async {
    final db = await database;
    final batch = db.batch();
    for (final item in data) {
      final map = item.toMap();
      final id = map['id'];
      map.remove('id');
      if (id != null) {
        map['id'] = id;
      }
      batch.insert(
        tableCachedRiskData,
        map,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<CachedRiskData>> getAllCachedRiskData() async {
    final db = await database;
    final rows = await db.query(tableCachedRiskData, orderBy: 'cached_at DESC');
    return rows.map((m) => CachedRiskData.fromMap(m)).toList();
  }

  Future<CachedRiskData?> getCachedRiskDataById(int id) async {
    final db = await database;
    final rows = await db.query(
      tableCachedRiskData,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return CachedRiskData.fromMap(rows.first);
  }

  Future<List<CachedRiskData>> getCachedRiskDataNear(
    double latitude,
    double longitude,
    double radiusMeters,
  ) async {
    final db = await database;
    final rows = await db.query(tableCachedRiskData);
    final latDelta = radiusMeters / 111320.0;
    final lngDelta = radiusMeters /
        (111320.0 *
            (latitude == 0
                ? 1.0
                : cos(latitude * pi / 180.0).abs().clamp(0.01, 1.0)));

    final filtered = rows.where((r) {
      final lat = (r['latitude'] as num).toDouble();
      final lng = (r['longitude'] as num).toDouble();
      final inLat = (lat - latitude).abs() <= latDelta;
      final inLng = (lng - longitude).abs() <= lngDelta;
      return inLat && inLng;
    }).toList();

    filtered.sort((a, b) => (b['cached_at'] as String)
        .compareTo(a['cached_at'] as String));
    return filtered.map((m) => CachedRiskData.fromMap(m)).toList();
  }

  Future<int> deleteCachedRiskData(int id) async {
    final db = await database;
    return db.delete(tableCachedRiskData, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> clearCachedRiskData() async {
    final db = await database;
    return db.delete(tableCachedRiskData);
  }

  // ==============================
  // VOICE PRINTS
  // ==============================
  /// Only one voiceprint is active at a time; enrolling replaces any
  /// previous one.
  Future<int> saveVoicePrint(VoicePrint print) async {
    final db = await database;
    await db.delete(tableVoicePrints);
    final map = print.toMap()..remove('id');
    return db.insert(tableVoicePrints, map);
  }

  Future<VoicePrint?> getVoicePrint() async {
    final db = await database;
    final rows = await db.query(tableVoicePrints, orderBy: 'created_at DESC', limit: 1);
    if (rows.isEmpty) return null;
    return VoicePrint.fromMap(rows.first);
  }

  Future<int> clearVoicePrints() async {
    final db = await database;
    return db.delete(tableVoicePrints);
  }

  // ==============================
  // FAKE CALL SCHEDULES
  // ==============================
  Future<int> insertFakeCallSchedule(FakeCallSchedule schedule) async {
    final db = await database;
    return db.insert(tableFakeCallSchedules, schedule.toMap()..remove('id'));
  }

  Future<List<FakeCallSchedule>> getAllFakeCallSchedules() async {
    final db = await database;
    final rows = await db.query(tableFakeCallSchedules,
        orderBy: 'created_at DESC');
    return rows.map((m) => FakeCallSchedule.fromMap(m)).toList();
  }

  Future<int> updateFakeCallSchedule(FakeCallSchedule schedule) async {
    final db = await database;
    final id = schedule.id;
    if (id == null) {
      throw ArgumentError('Schedule must have an id to update');
    }
    return db.update(tableFakeCallSchedules, schedule.toMap(),
        where: 'id = ?', whereArgs: [id]);
  }

  Future<int> deleteFakeCallSchedule(int id) async {
    final db = await database;
    return db.delete(tableFakeCallSchedules, where: 'id = ?', whereArgs: [id]);
  }

  // ==============================
  // EMERGENCY CONTACTS
  // ==============================
  Future<int> insertEmergencyContact(EmergencyContact contact) async {
    final db = await database;
    return db.insert(tableEmergencyContacts, contact.toMap()..remove('id'));
  }

  Future<List<EmergencyContact>> getAllEmergencyContacts() async {
    final db = await database;
    final rows = await db.query(tableEmergencyContacts,
        orderBy: 'sort_order ASC, id ASC');
    return rows.map((m) => EmergencyContact.fromMap(m)).toList();
  }

  Future<int> deleteEmergencyContact(int id) async {
    final db = await database;
    return db.delete(tableEmergencyContacts, where: 'id = ?', whereArgs: [id]);
  }

  // ==============================
  // SETTINGS (key/value)
  // ==============================
  Future<String?> getSetting(String key) async {
    final db = await database;
    final rows = await db.query(tableSettings,
        where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      tableSettings,
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ==============================
  // ALERT OUTBOX (offline guardian delivery queue)
  // ==============================
  Future<int> insertOutboxItem(AlertOutboxItem item) async {
    final db = await database;
    return db.insert(tableAlertOutbox, item.toMap()..remove('id'));
  }

  Future<List<AlertOutboxItem>> getUndeliveredOutboxItems() async {
    final db = await database;
    final rows = await db.query(
      tableAlertOutbox,
      where: 'delivered = 0',
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map((m) => AlertOutboxItem.fromMap(m)).toList();
  }

  Future<int> getPendingOutboxCount() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM $tableAlertOutbox WHERE delivered = 0',
    );
    final count = rows.first['c'];
    return count is int ? count : int.parse('$count');
  }

  Future<void> markOutboxDelivered(int id) async {
    final db = await database;
    await db.update(
      tableAlertOutbox,
      {'delivered': 1, 'last_attempt_at': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> bumpOutboxAttempt(int id) async {
    final db = await database;
    final rows = await db.query(
      tableAlertOutbox,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final item = AlertOutboxItem.fromMap(rows.first);
    await db.update(
      tableAlertOutbox,
      {
        'attempts': item.attempts + 1,
        'last_attempt_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> deleteOutboxItem(int id) async {
    final db = await database;
    return db.delete(tableAlertOutbox, where: 'id = ?', whereArgs: [id]);
  }

  /// One-time cleanup for the removed email-recordings feature: queued
  /// email outbox rows can never be delivered anymore.
  Future<int> purgeEmailOutbox() async {
    final db = await database;
    return db.delete(tableAlertOutbox, where: "kind = 'email'");
  }

  // ==============================
  // RECORDING SEGMENTS (gallery + cloud delivery)
  // ==============================
  Future<int> insertRecordingSegment(RecordingSegment segment) async {
    final db = await database;
    return db.insert(
      tableRecordingSegments,
      segment.toMap()..remove('id'),
    );
  }

  Future<int> updateRecordingSegment(RecordingSegment segment) async {
    final db = await database;
    final id = segment.id;
    if (id == null) {
      throw ArgumentError('RecordingSegment must have an id to update');
    }
    return db.update(
      tableRecordingSegments,
      segment.toMap()..remove('id'),
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<RecordingSegment?> getRecordingSegment(int id) async {
    final db = await database;
    final rows = await db.query(
      tableRecordingSegments,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return RecordingSegment.fromMap(rows.first);
  }

  Future<List<RecordingSegment>> getPendingRecordingSegments() async {
    final db = await database;
    final rows = await db.query(
      tableRecordingSegments,
      where: "upload_status != 'uploaded' OR notify_status != 'sent'",
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map((m) => RecordingSegment.fromMap(m)).toList();
  }

  Future<List<RecordingSegment>> getRecordingSegmentsForSos(int sosLogId) async {
    final db = await database;
    final rows = await db.query(
      tableRecordingSegments,
      where: 'sos_log_id = ?',
      whereArgs: [sosLogId],
      orderBy: 'segment_number ASC, id ASC',
    );
    return rows.map((m) => RecordingSegment.fromMap(m)).toList();
  }

  Future<RecordingSegment?> getRecordingSegmentByObjectKey(
      String objectKey) async {
    final db = await database;
    final rows = await db.query(
      tableRecordingSegments,
      where: 'cloud_object_key = ?',
      whereArgs: [objectKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return RecordingSegment.fromMap(rows.first);
  }

  Future<int> deleteRecordingSegment(int id) async {
    final db = await database;
    return db.delete(
      tableRecordingSegments,
      where: 'id = ?',
      whereArgs: [id],
    );
  }
}
