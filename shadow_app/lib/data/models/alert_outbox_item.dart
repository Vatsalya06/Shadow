/// One queued guardian delivery (SMS or video/MMS) that failed at send time.
/// Kept in SQLite so it can be flushed to guardians automatically once the
/// device has signal again, without having to keep a Dart object graph alive.
class AlertOutboxItem {
  const AlertOutboxItem({
    this.id,
    required this.kind,
    required this.phone,
    required this.payload,
    this.recipientName,
    this.attempts = 0,
    this.delivered = false,
    this.lastAttemptAt,
    required this.createdAt,
  });

  final int? id;

  /// `sms` (payload = body) or `video` (payload = absolute file path).
  final String kind;
  final String phone;
  final String payload;
  final String? recipientName;
  final int attempts;
  final bool delivered;
  final DateTime? lastAttemptAt;
  final DateTime createdAt;

  AlertOutboxItem copyWith({
    int? id,
    String? kind,
    String? phone,
    String? payload,
    String? recipientName,
    int? attempts,
    bool? delivered,
    DateTime? lastAttemptAt,
    DateTime? createdAt,
  }) {
    return AlertOutboxItem(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      phone: phone ?? this.phone,
      payload: payload ?? this.payload,
      recipientName: recipientName ?? this.recipientName,
      attempts: attempts ?? this.attempts,
      delivered: delivered ?? this.delivered,
      lastAttemptAt: lastAttemptAt ?? this.lastAttemptAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'kind': kind,
      'phone': phone,
      'payload': payload,
      'recipient_name': recipientName,
      'attempts': attempts,
      'delivered': delivered ? 1 : 0,
      'last_attempt_at': lastAttemptAt?.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory AlertOutboxItem.fromMap(Map<String, Object?> map) {
    return AlertOutboxItem(
      id: map['id'] as int?,
      kind: map['kind'] as String,
      phone: map['phone'] as String,
      payload: map['payload'] as String,
      recipientName: map['recipient_name'] as String?,
      attempts: (map['attempts'] as int?) ?? 0,
      delivered: (map['delivered'] as int?) == 1,
      lastAttemptAt: map['last_attempt_at'] == null
          ? null
          : DateTime.parse(map['last_attempt_at'] as String),
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}