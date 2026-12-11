import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/data/models/recording_segment.dart';
import 'package:shadow_safety/data/models/user.dart';
import 'package:shadow_safety/features/sos/cloud_storage_service.dart';
import 'package:shadow_safety/features/sos/gallery_service.dart';
import 'package:shadow_safety/features/sos/guardian_alert_service.dart';
import 'package:shadow_safety/features/sos/recording_delivery_service.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';

class _FakeCloud implements CloudStorageService {
  bool configured = true;
  bool failUpload = false;
  bool storageFull = false;
  final uploaded = <String>[];
  final deleted = <String>[];
  String linkFor(String objectKey) => 'https://cdn.shadow.test/$objectKey';

  @override
  bool get isConfigured => configured;

  @override
  Future<CloudUploadResult> upload({
    required File file,
    required String objectKey,
    required String mimeType,
  }) async {
    if (failUpload) {
      return CloudUploadResult(
        ok: false,
        error: storageFull ? 'Cloud storage is full' : 'offline',
        storageFull: storageFull,
      );
    }
    uploaded.add(objectKey);
    return CloudUploadResult(
      ok: true,
      objectKey: objectKey,
      signedUrl: linkFor(objectKey),
    );
  }

  @override
  Future<String?> createSignedUrl(
    String objectKey, {
    int expiresInSeconds = 60 * 60 * 24 * 3,
  }) async {
    return linkFor(objectKey);
  }

  @override
  Future<bool> deleteObject(String objectKey) async {
    deleted.add(objectKey);
    return true;
  }

  @override
  Future<List<CloudObjectInfo>> listObjects(String prefix) async {
    return [
      for (final key in uploaded.where((k) => k.startsWith(prefix)))
        CloudObjectInfo(key: key, sizeBytes: 1024),
    ];
  }
}

class _FakeGateway implements GuardianAlertGateway {
  final messages = <String>[];
  final videos = <String>[];
  bool fail = false;
  bool failRecording = false;

  @override
  Future<bool> sendSms(String phone, String message) async {
    if (fail) return false;
    messages.add(message);
    return true;
  }

  @override
  Future<bool> sendRecording(String phone, String path) async {
    if (failRecording) return false;
    videos.add(path);
    return true;
  }

  @override
  Future<bool> dial(String phone) async => true;
}

void main() {
  late Directory tempDir;
  late _FakeCloud cloud;
  late _FakeGateway gateway;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('shadow_delivery_test');
    DatabaseHelper.databasePathOverride = tempDir.path;
    cloud = _FakeCloud();
    gateway = _FakeGateway();

    final delivery = RecordingDeliveryService.instance;
    delivery.cloud = cloud;
    delivery.gallery = GalleryService.instance
      ..saveOverride = (path, displayName, mimeType) async =>
          'content://media/shadow/$displayName';
    delivery.guardian = GuardianAlertService.instance;
    delivery.resetRecentForTest();
    GuardianAlertService.instance.gateway = gateway;
    GuardianAlertService.instance.resetForTest();

    await DatabaseHelper.instance.insertUser(
      User(name: 'Guardian One', phone: '+919876543210'),
    );
    SosService.instance.locationProvider = () async => null;
    await SosService.instance.activateSOS(message: 'test');
  });

  tearDown(() async {
    await DatabaseHelper.instance.deleteDatabase();
    SosService.instance.reset();
    GuardianAlertService.instance.resetForTest();
    RecordingDeliveryService.instance.resetRecentForTest();
    GalleryService.instance.saveOverride = null;
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('saves to gallery, uploads, and SMSes a signed link to guardians',
      () async {
    final file = File('${tempDir.path}${Platform.pathSeparator}seg1.mp4')
      ..writeAsBytesSync(List<int>.filled(64, 7));
    final started = DateTime.now().subtract(const Duration(minutes: 10));

    final segment = await RecordingDeliveryService.instance.deliverSegment(
      file.path,
      segmentNumber: 1,
      startedAt: started,
      endedAt: DateTime.now(),
    );

    expect(segment, isNotNull);
    expect(segment!.galleryUri, startsWith('content://media/shadow/'));
    expect(segment.uploadStatus, RecordingSegment.uploadDone);
    expect(segment.notifyStatus, RecordingSegment.notifyDone);
    expect(segment.cloudUrl, contains('cdn.shadow.test'));
    expect(cloud.uploaded, hasLength(1));
    expect(gateway.messages, hasLength(1));
    expect(gateway.messages.single, contains('cdn.shadow.test'));
    expect(gateway.videos, [file.path],
        reason: 'the recording itself is also sent to guardians');
    expect(file.existsSync(), isFalse,
        reason: 'staging file is removed once gallery + cloud + SMS succeed');

    final stored = await DatabaseHelper.instance.getRecordingSegmentsForSos(
      SosService.instance.activeLog!.id!,
    );
    expect(stored, hasLength(1));
    expect(stored.single.uploaded, isTrue);
    expect(stored.single.notified, isTrue);
  });

  test('keeps the staging file and retries when cloud upload is offline',
      () async {
    cloud.failUpload = true;
    final file = File('${tempDir.path}${Platform.pathSeparator}seg1.mp4')
      ..writeAsBytesSync(List<int>.filled(32, 1));

    final failed = await RecordingDeliveryService.instance.deliverSegment(
      file.path,
      segmentNumber: 1,
    );

    expect(failed!.uploadStatus, RecordingSegment.uploadFailed);
    expect(failed.notifyStatus, RecordingSegment.notifyPending);
    expect(failed.lastError, contains('offline'));
    expect(file.existsSync(), isTrue);
    expect(gateway.messages, isEmpty);

    cloud.failUpload = false;
    final remaining = await RecordingDeliveryService.instance.flushPending();

    expect(remaining, 0);
    final stored = await DatabaseHelper.instance.getRecordingSegmentsForSos(
      SosService.instance.activeLog!.id!,
    );
    expect(stored.single.uploaded, isTrue);
    expect(stored.single.notified, isTrue);
    expect(file.existsSync(), isFalse);
  });

  test('does not upload when cloud storage is not configured', () async {
    cloud.configured = false;
    final file = File('${tempDir.path}${Platform.pathSeparator}seg1.mp4')
      ..writeAsBytesSync(List<int>.filled(16, 2));

    final segment = await RecordingDeliveryService.instance.deliverSegment(
      file.path,
      segmentNumber: 1,
    );

    expect(segment!.uploadStatus, RecordingSegment.uploadFailed);
    expect(segment.lastError, contains('not set up'));
    expect(cloud.uploaded, isEmpty);
    expect(gateway.messages, isEmpty);
    expect(gateway.videos, [file.path],
        reason: 'the clip is still delivered by MMS without cloud storage');
    expect(file.existsSync(), isTrue);
  });

  test('keeps the staging file while a recording MMS is queued', () async {
    gateway.failRecording = true;
    final file = File('${tempDir.path}${Platform.pathSeparator}seg1.mp4')
      ..writeAsBytesSync(List<int>.filled(16, 5));

    final segment = await RecordingDeliveryService.instance.deliverSegment(
      file.path,
      segmentNumber: 1,
    );

    expect(segment!.uploaded, isTrue);
    expect(segment.notified, isTrue);
    expect(gateway.videos, isEmpty);
    expect(file.existsSync(), isTrue,
        reason: 'queued MMS still needs the file to attach');
    expect(await DatabaseHelper.instance.getPendingOutboxCount(), 1);

    gateway.failRecording = false;
    await GuardianAlertService.instance.flushOutbox();
    expect(await DatabaseHelper.instance.getPendingOutboxCount(), 0);
  });

  test('delivers the final segment after SOS is completed', () async {
    await SosService.instance.completeSOS();
    final file = File('${tempDir.path}${Platform.pathSeparator}final.mp4')
      ..writeAsBytesSync(List<int>.filled(16, 3));

    final segment = await RecordingDeliveryService.instance.deliverSegment(
      file.path,
      segmentNumber: 2,
      allowCompleted: true,
    );

    expect(segment, isNotNull);
    expect(segment!.notified, isTrue);
    expect(gateway.messages, hasLength(1));
  });

  test('queues the guardian SMS in the offline outbox when sending fails',
      () async {
    gateway.fail = true;
    final file = File('${tempDir.path}${Platform.pathSeparator}seg1.mp4')
      ..writeAsBytesSync(List<int>.filled(16, 4));

    final segment = await RecordingDeliveryService.instance.deliverSegment(
      file.path,
      segmentNumber: 1,
    );

    expect(segment!.uploaded, isTrue);
    expect(segment.notified, isTrue,
        reason: 'the failed SMS is queued for automatic resend');
    final pending = await DatabaseHelper.instance.getPendingOutboxCount();
    expect(pending, 1);
  });
}
