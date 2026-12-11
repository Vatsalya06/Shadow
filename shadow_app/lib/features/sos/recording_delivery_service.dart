import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/database/database_helper.dart';
import '../../data/models/activity_log.dart';
import '../../data/models/recording_segment.dart';
import '../safety/notification_service.dart';
import 'cloud_account_service.dart';
import 'cloud_config_service.dart';
import 'cloud_storage_service.dart';
import 'gallery_service.dart';
import 'guardian_alert_service.dart';
import 'sos_service.dart';

/// Publishes finished SOS segments to the public gallery, uploads them to
/// cloud storage, then sends guardians a signed link by SMS. Every step is
/// persisted in the local database so failures are retried by
/// [flushPending] (driven by MonitorService) without losing evidence.
class RecordingDeliveryService extends ChangeNotifier {
  RecordingDeliveryService._privateConstructor();
  static final RecordingDeliveryService instance =
      RecordingDeliveryService._privateConstructor();

  final List<RecordingSegment> _recent = <RecordingSegment>[];

  /// In-memory view of segments recorded during this app session, used by the
  /// SOS screen to show gallery/cloud/guardian delivery progress.
  List<RecordingSegment> get recentSegments => List.unmodifiable(_recent);

  void _remember(RecordingSegment segment) {
    final index = _recent.indexWhere(
      (item) => item.id != null && item.id == segment.id,
    );
    if (index >= 0) {
      _recent[index] = segment;
    } else {
      _recent.add(segment);
    }
    notifyListeners();
  }

  @visibleForTesting
  void resetRecentForTest() {
    _recent.clear();
    notifyListeners();
  }

  @visibleForTesting
  CloudStorageService cloud = SupabaseCloudStorageService();

  bool _storageFull = false;
  String? _storageFullMessage;

  bool get storageFull => _storageFull;
  String? get storageFullMessage => _storageFullMessage;

  void clearStorageFullWarning() {
    if (!_storageFull && _storageFullMessage == null) return;
    _storageFull = false;
    _storageFullMessage = null;
    notifyListeners();
  }

  /// Rebuilds the cloud backend from the user's saved runtime settings.
  void applyCloudConfig() {
    final config = CloudConfigService.instance;
    cloud = SupabaseCloudStorageService(
      baseUrl: config.url.isEmpty ? null : config.url,
      anonKey: config.anonKey.isEmpty ? null : config.anonKey,
      bucket: config.bucket.isEmpty ? null : config.bucket,
    );
    notifyListeners();
  }

  bool get cloudConfigured => cloud.isConfigured;

  /// Object-key prefix for the signed-in cloud account
  /// (`sos/<userId>/`), or null when no account is connected.
  String? get _accountPrefix {
    final account = CloudAccountService.instance;
    final userPart = account.userId.isNotEmpty
        ? account.userId
        : (account.email.isNotEmpty ? _safeId(account.email) : '');
    if (userPart.isEmpty) return null;
    return 'sos/$userPart/';
  }

  /// Fresh signed (view-only) link for previewing one cloud recording.
  Future<String?> signedUrlFor(String objectKey) =>
      cloud.createSignedUrl(objectKey);

  /// All recordings this account has in cloud backup, newest first.
  Future<List<CloudObjectInfo>> listCloudRecordings() async {
    final prefix = _accountPrefix;
    if (prefix == null || !cloud.isConfigured) {
      return const <CloudObjectInfo>[];
    }
    return cloud.listObjects(prefix);
  }

  /// Deletes one cloud recording (gallery copy on the phone is kept),
  /// removes its local delivery row, clears the storage-full warning and
  /// retries queued uploads now that space is freed.
  Future<bool> deleteCloudRecording(CloudObjectInfo object) async {
    final ok = await cloud.deleteObject(object.key);
    if (!ok) return false;
    try {
      final segment = await _db.getRecordingSegmentByObjectKey(object.key);
      if (segment?.id != null) {
        await _db.deleteRecordingSegment(segment!.id!);
      }
      await _db.insertActivityLog(
        ActivityLog(
          type: 'sos',
          detail: 'Deleted cloud recording ${object.fileName}',
        ),
      );
    } catch (_) {}
    clearStorageFullWarning();
    // Space freed: retry any segments waiting on quota/upload.
    unawaitedFlush();
    return true;
  }

  void unawaitedFlush() {
    flushPending().catchError((_) => 0);
  }

  /// Uploads a tiny text file so the user can verify their bucket/keys from
  /// the settings screen. Uses provided values when given (so the user can
  /// test before/while saving).
  Future<CloudUploadResult> testCloudConfig({
    String? url,
    String? anonKey,
    String? bucket,
  }) async {
    final service = (url != null || anonKey != null || bucket != null)
        ? SupabaseCloudStorageService(
            baseUrl: url,
            anonKey: anonKey,
            bucket: (bucket == null || bucket.trim().isEmpty)
                ? CloudConfigService.defaultBucket
                : bucket,
          )
        : cloud;
    if (!service.isConfigured) return const CloudUploadResult.notConfigured();
    Directory? dir;
    try {
      dir = await Directory.systemTemp.createTemp('shadow_cloud_test');
      final file = File('${dir.path}/connectivity.txt');
      await file.writeAsString(
        'SHADOW cloud connectivity test ${DateTime.now().toIso8601String()}',
      );
      final result = await service.upload(
        file: file,
        objectKey:
            'healthcheck/connectivity_${DateTime.now().millisecondsSinceEpoch}.txt',
        mimeType: 'text/plain',
      );
      // Keep the working config applied when testing the currently saved one.
      if (identical(service, cloud) && result.ok) {
        _storageFull = false;
        _storageFullMessage = null;
        notifyListeners();
      }
      return result;
    } catch (error) {
      return CloudUploadResult(ok: false, error: 'Network/error: $error');
    } finally {
      try {
        await dir?.delete(recursive: true);
      } catch (_) {}
    }
  }

  @visibleForTesting
  GalleryService gallery = GalleryService.instance;

  @visibleForTesting
  GuardianAlertService guardian = GuardianAlertService.instance;

  DatabaseHelper get _db => DatabaseHelper.instance;
  SosService get _sos => SosService.instance;

  /// Called whenever a segment file is finalized (rollover or SOS complete).
  /// Returns the persisted segment so callers/tests can inspect delivery state.
  Future<RecordingSegment?> deliverSegment(
    String path, {
    int? segmentNumber,
    DateTime? startedAt,
    DateTime? endedAt,
    bool allowCompleted = false,
    int? sosLogIdOverride,
  }) async {
    if (sosLogIdOverride == null) {
      if (!allowCompleted && _sos.phase != SosPhase.activated) return null;
      if (_sos.activeLog == null) return null;
    }
    if (path.isEmpty) return null;

    final sosLogId = sosLogIdOverride ?? _sos.activeLog?.id;
    final ended = endedAt ?? DateTime.now();
    final existing = sosLogId == null
        ? const <RecordingSegment>[]
        : await _db.getRecordingSegmentsForSos(sosLogId);
    final number = segmentNumber ?? existing.length + 1;

    final file = File(path);
    final exists = await file.exists();
    final sizeBytes = exists ? await file.length() : null;
    final started = startedAt ?? ended.subtract(const Duration(minutes: 10));
    final displayName = _displayName(
      sosLogId: sosLogId,
      segmentNumber: number,
      endedAt: ended,
      path: path,
    );

    final galleryUri = exists
        ? await gallery.saveToGallery(path: path, displayName: displayName)
        : null;

    var segment = RecordingSegment(
      sosLogId: sosLogId,
      segmentNumber: number,
      startedAt: started,
      endedAt: ended,
      galleryUri: galleryUri,
      stagingPath: exists ? path : null,
      sizeBytes: sizeBytes,
      uploadStatus: RecordingSegment.uploadPending,
      notifyStatus: RecordingSegment.notifyPending,
      createdAt: DateTime.now(),
    );

    final id = await _db.insertRecordingSegment(segment);
    segment = segment.copyWith(id: id);
    _remember(segment);

    await _db.insertActivityLog(
      ActivityLog(
        type: 'sos',
        detail: galleryUri == null
            ? 'SOS segment $number saved locally (gallery publish failed)'
            : 'SOS segment $number saved to gallery',
      ),
    );

    // Send the recording itself to guardians as soon as the file is finalized
    // so they receive the evidence even when cloud storage is unavailable.
    // Failures are queued in the outbox and retried by [flushPending].
    if (exists) {
      await _sendRecordingToGuardians(path);
    }

    return processSegment(segment);
  }

  Future<void> _sendRecordingToGuardians(String path) async {
    try {
      await guardian.sendRecordingToGuardians(path);
    } catch (_) {}
  }

  /// Uploads (if needed) and notifies guardians for one persisted segment.
  Future<RecordingSegment> processSegment(RecordingSegment segment) async {
    var current = segment;

    if (!current.uploaded) {
      if (!cloud.isConfigured) {
        return _markUploadFailed(
          current,
          'Cloud backup is not set up. The recording was sent to guardians '
          'by MMS and saved to the gallery; add a bucket in Settings → '
          'Cloud backup for a private link.',
        );
      }

      final stagingPath = current.stagingPath;
      if (stagingPath == null || stagingPath.isEmpty) {
        return _markUploadFailed(current, 'Staging recording file is missing');
      }

      final file = File(stagingPath);
      if (!await file.exists()) {
        return _markUploadFailed(current, 'Staging recording file was deleted');
      }

      // Bucket per-file limit is 50 MB; uploading a larger file would only
      // fail with 413 and retry forever every 30 s.
      final length = await file.length();
      if (length > 49 * 1024 * 1024) {
        _storageFull = true;
        _storageFullMessage =
            'A recording is too large for the cloud bucket (50 MB per file). '
            'Tap to manage cloud recordings.';
        notifyListeners();
        return _markUploadFailed(
          current,
          'Recording (${(length / (1024 * 1024)).toStringAsFixed(1)} MB) exceeds '
          'the 50 MB cloud file limit — it stays in the gallery.',
        );
      }

      final objectKey = _objectKey(current, stagingPath);
      final result = await cloud.upload(
        file: file,
        objectKey: objectKey,
        mimeType: gallery.mimeTypeForPath(stagingPath),
      );

      if (!result.ok) {
        if (result.storageFull) {
          final wasFull = _storageFull;
          _storageFull = true;
          _storageFullMessage = result.error;
          notifyListeners();
          if (!wasFull) {
            try {
              await NotificationService.instance.showCloudStorageFull();
            } catch (_) {}
          }
        }
        return _markUploadFailed(
          current,
          result.error ?? 'Cloud upload failed',
        );
      }

      if (_storageFull) {
        _storageFull = false;
        _storageFullMessage = null;
        notifyListeners();
      }
      current = current.copyWith(
        cloudObjectKey: result.objectKey ?? objectKey,
        cloudUrl: result.signedUrl,
        uploadStatus: RecordingSegment.uploadDone,
        attempts: current.attempts + 1,
        lastError: '',
      );
      await _db.updateRecordingSegment(current);
      _remember(current);
      await _db.insertActivityLog(
        ActivityLog(
          type: 'sos',
          detail: 'SOS segment ${current.segmentNumber} uploaded to cloud',
        ),
      );
    }

    if (current.notified) {
      // Refresh the stored link if missing/expired so the UI/copy has a link.
      if ((current.cloudUrl == null || current.cloudUrl!.isEmpty) &&
          current.cloudObjectKey != null) {
        final fresh = await cloud.createSignedUrl(current.cloudObjectKey!);
        if (fresh != null && fresh.isNotEmpty) {
          current = current.copyWith(cloudUrl: fresh);
          await _db.updateRecordingSegment(current);
          _remember(current);
        }
      }
      await _cleanupStaging(current);
      return current;
    }

    var link = current.cloudUrl;
    final objectKey = current.cloudObjectKey;
    if (objectKey != null) {
      final fresh = await cloud.createSignedUrl(objectKey);
      if (fresh != null && fresh.isNotEmpty) link = fresh;
    }
    if (link == null || link.isEmpty) {
      return _markNotifyFailed(
        current,
        'Could not create a signed link (check Storage policy allows select/sign).',
      );
    }

    try {
      // Grab a fresh fix first so the link SMS carries the live location, not
      // the spot where the SOS started minutes ago.
      await _sos.refreshLocation();
      final delivered = await guardian.sendCloudRecordingLink(
        link: link,
        sosLogId: current.sosLogId,
        latitude: _sos.lastLatitude,
        longitude: _sos.lastLongitude,
      );
      if (!delivered) {
        return await _markNotifyFailed(
          current,
          'No guardian phone numbers configured — add a guardian in '
          'Guardian Contacts so the recording link can be sent.',
        );
      }
      current = current.copyWith(
        notifyStatus: RecordingSegment.notifyDone,
        cloudUrl: link,
        attempts: current.attempts + 1,
        lastError: '',
      );
      await _db.updateRecordingSegment(current);
      _remember(current);
      await _cleanupStaging(current);
      await _db.insertActivityLog(
        ActivityLog(
          type: 'sos',
          detail: 'SOS segment ${current.segmentNumber} link sent to guardians',
        ),
      );
      return current;
    } catch (error) {
      return _markNotifyFailed(current, error.toString());
    }
  }

  /// Retries every segment that is not fully delivered. Safe to call often;
  /// MonitorService calls this every 30 seconds and on app resume.
  Future<int> flushPending() async {
    final pending = await _db.getPendingRecordingSegments();
    var remaining = 0;
    for (final segment in pending) {
      if (!cloud.isConfigured && !segment.uploaded) {
        remaining++;
        continue;
      }
      try {
        final updated = await processSegment(segment);
        if (updated.needsWork) remaining++;
      } catch (_) {
        remaining++;
      }
    }
    return remaining;
  }

  Future<RecordingSegment> _markUploadFailed(
    RecordingSegment segment,
    String error,
  ) async {
    final updated = segment.copyWith(
      uploadStatus: RecordingSegment.uploadFailed,
      attempts: segment.attempts + 1,
      lastError: error,
    );
    await _db.updateRecordingSegment(updated);
    _remember(updated);
    return updated;
  }

  Future<RecordingSegment> _markNotifyFailed(
    RecordingSegment segment,
    String error,
  ) async {
    final updated = segment.copyWith(
      notifyStatus: RecordingSegment.notifyFailed,
      attempts: segment.attempts + 1,
      lastError: error,
    );
    await _db.updateRecordingSegment(updated);
    _remember(updated);
    return updated;
  }

  Future<void> _cleanupStaging(RecordingSegment segment) async {
    if (segment.galleryUri == null) return;
    final stagingPath = segment.stagingPath;
    if (stagingPath == null || stagingPath.isEmpty) return;
    // Keep the file while a recording MMS is still queued, otherwise the
    // automatic retry would have nothing to attach.
    if (await _recordingQueuedForDelivery(stagingPath)) return;
    try {
      final file = File(stagingPath);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<bool> _recordingQueuedForDelivery(String path) async {
    try {
      final items = await _db.getUndeliveredOutboxItems();
      return items.any(
        (item) => item.kind == 'video' && item.payload == path,
      );
    } catch (_) {
      return false;
    }
  }

  String _displayName({
    required int? sosLogId,
    required int segmentNumber,
    required DateTime endedAt,
    required String path,
  }) {
    final extension = path.contains('.')
        ? path.substring(path.lastIndexOf('.') + 1)
        : 'mp4';
    final stamp = endedAt
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    return 'SHADOW_SOS_${sosLogId ?? 'x'}_${segmentNumber}_$stamp.$extension';
  }

  String _objectKey(RecordingSegment segment, String path) {
    final extension = path.contains('.')
        ? path.substring(path.lastIndexOf('.') + 1)
        : 'mp4';
    final sosPart = segment.sosLogId ?? 'unsorted';
    final stamp = segment.startedAt.millisecondsSinceEpoch;
    final account = CloudAccountService.instance;
    final userPart = (account.userId.isNotEmpty)
        ? account.userId
        : (account.email.isNotEmpty ? _safeId(account.email) : 'device');
    return 'sos/$userPart/$sosPart/segment_${segment.segmentNumber}_$stamp.$extension';
  }

  String _safeId(String value) {
    var hash = 5381;
    for (final code in value.codeUnits) {
      hash = ((hash << 5) + hash) + code;
      hash = hash & 0x7fffffff;
    }
    return hash.toRadixString(16);
  }
}
