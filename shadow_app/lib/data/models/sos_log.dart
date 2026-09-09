enum SosStatus { activated, completed, cancelled }

class SosLog {
  final int? id;
  final DateTime timestamp;
  final double? latitude;
  final double? longitude;
  final String? message;
  final String? recordingPath;
  final SosStatus status;

  SosLog({
    this.id,
    required this.timestamp,
    this.latitude,
    this.longitude,
    this.message,
    this.recordingPath,
    this.status = SosStatus.activated,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'timestamp': timestamp.toIso8601String(),
      'latitude': latitude,
      'longitude': longitude,
      'message': message,
      'recording_path': recordingPath,
      'status': status.name,
    };
  }

  factory SosLog.fromMap(Map<String, dynamic> map) {
    return SosLog(
      id: map['id'] as int?,
      timestamp: DateTime.parse(map['timestamp'] as String),
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      message: map['message'] as String?,
      recordingPath: map['recording_path'] as String?,
      status: SosStatus.values.firstWhere(
        (s) => s.name == map['status'],
        orElse: () => SosStatus.activated,
      ),
    );
  }

  SosLog copyWith({
    int? id,
    DateTime? timestamp,
    double? latitude,
    double? longitude,
    String? message,
    String? recordingPath,
    SosStatus? status,
  }) {
    return SosLog(
      id: id ?? this.id,
      timestamp: timestamp ?? this.timestamp,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      message: message ?? this.message,
      recordingPath: recordingPath ?? this.recordingPath,
      status: status ?? this.status,
    );
  }
}
