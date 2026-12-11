/// A fake-call schedule: caller name plus one of three modes.
library;

enum FakeCallMode {
  once('once', 'Once'),
  daily('daily', 'Daily'),
  interval('interval', 'Interval');

  const FakeCallMode(this.dbName, this.label);
  final String dbName;
  final String label;

  static FakeCallMode fromDb(String dbName) =>
      FakeCallMode.values.firstWhere((m) => m.dbName == dbName);
}

class FakeCallSchedule {
  const FakeCallSchedule({
    this.id,
    required this.callerName,
    required this.mode,
    this.hour = 0,
    this.minute = 0,
    this.intervalMinutes = 30,
    this.enabled = true,
    required this.createdAt,
    this.lastTriggeredAt,
  });

  final int? id;
  final String callerName;
  final FakeCallMode mode;
  final int hour;
  final int minute;
  final int intervalMinutes;
  final bool enabled;
  final DateTime createdAt;
  final DateTime? lastTriggeredAt;

  FakeCallSchedule copyWith({
    int? id,
    String? callerName,
    FakeCallMode? mode,
    int? hour,
    int? minute,
    int? intervalMinutes,
    bool? enabled,
    DateTime? createdAt,
    DateTime? lastTriggeredAt,
    bool clearLastTriggered = false,
  }) {
    return FakeCallSchedule(
      id: id ?? this.id,
      callerName: callerName ?? this.callerName,
      mode: mode ?? this.mode,
      hour: hour ?? this.hour,
      minute: minute ?? this.minute,
      intervalMinutes: intervalMinutes ?? this.intervalMinutes,
      enabled: enabled ?? this.enabled,
      createdAt: createdAt ?? this.createdAt,
      lastTriggeredAt:
          clearLastTriggered ? null : (lastTriggeredAt ?? this.lastTriggeredAt),
    );
  }

  Map<String, Object?> toMap() => {
        if (id != null) 'id': id,
        'caller_name': callerName,
        'mode': mode.dbName,
        'hour': hour,
        'minute': minute,
        'interval_minutes': intervalMinutes,
        'enabled': enabled ? 1 : 0,
        'created_at': createdAt.toIso8601String(),
        if (lastTriggeredAt != null)
          'last_triggered_at': lastTriggeredAt!.toIso8601String(),
      };

  factory FakeCallSchedule.fromMap(Map<String, Object?> map) {
    return FakeCallSchedule(
      id: map['id'] as int?,
      callerName: map['caller_name'] as String,
      mode: FakeCallMode.fromDb(map['mode'] as String),
      hour: (map['hour'] as int?) ?? 0,
      minute: (map['minute'] as int?) ?? 0,
      intervalMinutes: (map['interval_minutes'] as int?) ?? 30,
      enabled: (map['enabled'] as int? ?? 1) == 1,
      createdAt: DateTime.parse(map['created_at'] as String),
      lastTriggeredAt: map['last_triggered_at'] == null
          ? null
          : DateTime.parse(map['last_triggered_at'] as String),
    );
  }

  String get timeLabel => '${hour.toString().padLeft(2, '0')}:'
      '${minute.toString().padLeft(2, '0')}';

  String get describe {
    return switch (mode) {
      FakeCallMode.once => '$callerName — once at $timeLabel',
      FakeCallMode.daily => '$callerName — daily at $timeLabel',
      FakeCallMode.interval =>
        '$callerName — every $intervalMinutes min',
    };
  }

  /// Next fire time for a fresh schedule, or null when nothing is left to
  /// schedule (e.g. a fixed "once" that already ran).
  static DateTime? nextFireTime({
    required FakeCallSchedule schedule,
    required DateTime now,
    DateTime? from,
  }) {
    final base = from ?? now;
    switch (schedule.mode) {
      case FakeCallMode.once:
        final today = DateTime(base.year, base.month, base.day,
            schedule.hour, schedule.minute);
        // A once-off that already fired stays silent until re-enabled.
        final fired = schedule.lastTriggeredAt != null;
        if (fired) return null;
        return today.isAfter(base) || today.isAtSameMomentAs(base)
            ? today
            : today.add(const Duration(days: 1));
      case FakeCallMode.daily:
        final today = DateTime(base.year, base.month, base.day,
            schedule.hour, schedule.minute);
        return today.isAfter(base) || today.isAtSameMomentAs(base)
            ? today
            : today.add(const Duration(days: 1));
      case FakeCallMode.interval:
        final last = schedule.lastTriggeredAt;
        if (last == null) {
          return base.add(Duration(minutes: schedule.intervalMinutes));
        }
        var candidate = last.add(Duration(minutes: schedule.intervalMinutes));
        while (!candidate.isAfter(base)) {
          candidate = candidate.add(Duration(minutes: schedule.intervalMinutes));
        }
        return candidate;
    }
  }
}