class ActivityLog {
  final int? id;
  final String type;
  final String detail;
  final DateTime timestamp;

  ActivityLog({
    this.id,
    required this.type,
    required this.detail,
    String? timestamp,
  }) : timestamp = timestamp != null
            ? DateTime.parse(timestamp)
            : DateTime.now();

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'type': type,
      'detail': detail,
      'timestamp': timestamp.toIso8601String(),
    };
  }

  factory ActivityLog.fromMap(Map<String, dynamic> map) {
    return ActivityLog(
      id: map['id'] as int?,
      type: map['type'] as String,
      detail: map['detail'] as String,
      timestamp: map['timestamp'] as String,
    );
  }

  ActivityLog copyWith({
    int? id,
    String? type,
    String? detail,
    DateTime? timestamp,
  }) {
    return ActivityLog(
      id: id ?? this.id,
      type: type ?? this.type,
      detail: detail ?? this.detail,
      timestamp: (timestamp ?? this.timestamp).toIso8601String(),
    );
  }
}
