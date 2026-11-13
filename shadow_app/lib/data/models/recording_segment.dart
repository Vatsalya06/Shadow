/// One recorded SOS segment (audio or video) and the state of each delivery
/// step: gallery publish, cloud upload and guardian notification.
class RecordingSegment {
  const RecordingSegment({
    this.id,
    this.sosLogId,
    required this.segmentNumber,
    required this.startedAt,
    this.endedAt,
    this.galleryUri,
    this.stagingPath,
    this.sizeBytes,
    this.cloudObjectKey,
    this.cloudUrl,
    this.uploadStatus = uploadPending,
    this.notifyStatus = notifyPending,
    this.attempts = 0,
    this.lastError,
    required this.createdAt,
  });

  static const String uploadPending = 'pending';
  static const String uploadUploading = 'uploading';
  static const String uploadDone = 'uploaded';
  static const String uploadFailed = 'failed';

  static const String notifyPending = 'pending';
  static const String notifyDone = 'sent';
  static const String notifyFailed = 'failed';

  final int? id;
  final int? sosLogId;
  final int segmentNumber;
  final DateTime startedAt;
  final DateTime? endedAt;
  final String? galleryUri;
  final String? stagingPath;
  final int? sizeBytes;
  final String? cloudObjectKey;
  final String? cloudUrl;
  final String uploadStatus;
  final String notifyStatus;
  final int attempts;
  final String? lastError;
  final DateTime createdAt;

  bool get uploaded => uploadStatus == uploadDone;
  bool get notified => notifyStatus == notifyDone;
  bool get needsWork => !uploaded || !notified;

  RecordingSegment copyWith({
    int? id,
    int? sosLogId,
    int? segmentNumber,
    DateTime? startedAt,
    DateTime? endedAt,
    String? galleryUri,
    String? stagingPath,
    int? sizeBytes,
    String? cloudObjectKey,
    String? cloudUrl,
    String? uploadStatus,
    String? notifyStatus,
    int? attempts,
    String? lastError,
    DateTime? createdAt,
  }) {
    return RecordingSegment(
      id: id ?? this.id,
      sosLogId: sosLogId ?? this.sosLogId,
      segmentNumber: segmentNumber ?? this.segmentNumber,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
      galleryUri: galleryUri ?? this.galleryUri,
      stagingPath: stagingPath ?? this.stagingPath,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      cloudObjectKey: cloudObjectKey ?? this.cloudObjectKey,
      cloudUrl: cloudUrl ?? this.cloudUrl,
      uploadStatus: uploadStatus ?? this.uploadStatus,
      notifyStatus: notifyStatus ?? this.notifyStatus,
      attempts: attempts ?? this.attempts,
      lastError: lastError ?? this.lastError,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'sos_log_id': sosLogId,
      'segment_number': segmentNumber,
      'started_at': startedAt.toIso8601String(),
      'ended_at': endedAt?.toIso8601String(),
      'gallery_uri': galleryUri,
      'staging_path': stagingPath,
      'size_bytes': sizeBytes,
      'cloud_object_key': cloudObjectKey,
      'cloud_url': cloudUrl,
      'upload_status': uploadStatus,
      'notify_status': notifyStatus,
      'attempts': attempts,
      'last_error': lastError,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory RecordingSegment.fromMap(Map<String, Object?> map) {
    return RecordingSegment(
      id: map['id'] as int?,
      sosLogId: map['sos_log_id'] as int?,
      segmentNumber: (map['segment_number'] as int?) ?? 1,
      startedAt: DateTime.parse(map['started_at'] as String),
      endedAt: map['ended_at'] == null
          ? null
          : DateTime.parse(map['ended_at'] as String),
      galleryUri: map['gallery_uri'] as String?,
      stagingPath: map['staging_path'] as String?,
      sizeBytes: map['size_bytes'] as int?,
      cloudObjectKey: map['cloud_object_key'] as String?,
      cloudUrl: map['cloud_url'] as String?,
      uploadStatus: (map['upload_status'] as String?) ?? uploadPending,
      notifyStatus: (map['notify_status'] as String?) ?? notifyPending,
      attempts: (map['attempts'] as int?) ?? 0,
      lastError: map['last_error'] as String?,
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}
