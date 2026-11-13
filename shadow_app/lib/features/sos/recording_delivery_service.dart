import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/database/database_helper.dart';
import '../../data/models/activity_log.dart';
import '../../data/models/recording_segment.dart';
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
  }) async {
    if (!allowCompleted && _sos.phase != SosPhase.activated) return null;
    if (_sos.activeLog == null) return null;
    if (path.isEmpty) return null;

    final sosLogId = _sos.activeLog?.id;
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

    return processSegment(segment);
  }

  /// Uploads (if needed) and notifies guardians for one persisted segment.
  Future<RecordingSegment> processSegment(RecordingSegment segment) async {
    var current = segment;

    if (!current.uploaded) {
      if (!cloud.isConfigured) {
        return _markUploadFailed(
          current,
          'Cloud storage is not configured (SUPABASE_URL / '
          'SUPABASE_ANON_KEY missing)',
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

      final objectKey = _objectKey(current, stagingPath);
      final result = await cloud.upload(
        file: file,
        objectKey: objectKey,
        mimeType: gallery.mimeTypeForPath(stagingPath),
      );

      if (!result.ok) {
        return _markUploadFailed(
          current,
          result.error ?? 'Cloud upload failed',
        );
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
      return _markNotifyFailed(current, 'Could not create a signed link');
    }

    try {
      await guardian.sendCloudRecordingLink(
        link: link,
        sosLogId: current.sosLogId,
        latitude: _sos.lastLatitude,
        longitude: _sos.lastLongitude,
      );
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
    try {
      final file = File(stagingPath);
      if (await file.exists()) await file.delete();
    } catch (_) {}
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
    return 'sos/$sosPart/segment_${segment.segmentNumber}_$stamp.$extension';
  }
}
