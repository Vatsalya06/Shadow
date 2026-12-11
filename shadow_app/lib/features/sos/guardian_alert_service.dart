import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/database/database_helper.dart';
import '../../data/models/activity_log.dart';
import '../../data/models/alert_outbox_item.dart';

/// One recipient line shown in the SOS "guardian alert" card.
@immutable
class GuardianAlertRecipient {
  const GuardianAlertRecipient({
    required this.name,
    required this.phone,
    required this.sent,
  });

  final String name;
  final String phone;
  final bool sent;
}

/// Bridges SMS, MMS (recordings) + auto-dial to the native Android gateway.
/// Injectable so unit tests run without a device.
abstract class GuardianAlertGateway {
  Future<bool> sendSms(String phone, String message);

  Future<bool> sendRecording(String phone, String path);

  Future<bool> dial(String phone);
}

class AndroidGuardianAlertGateway implements GuardianAlertGateway {
  static const MethodChannel _channel = MethodChannel('shadow/guardian_alert');

  @override
  Future<bool> sendSms(String phone, String message) async {
    return _invoke('sendSms', <String, Object>{
      'phone': phone,
      'message': message,
    });
  }

  @override
  Future<bool> sendRecording(String phone, String path) async {
    return _invoke('sendVideo', <String, Object>{
      'phone': phone,
      'path': path,
    });
  }

  @override
  Future<bool> dial(String phone) async {
    return _invoke('dial', <String, Object>{'phone': phone});
  }

  Future<bool> _invoke(String method, Map<String, Object> args) async {
    try {
      return await _channel.invokeMethod<bool>(method, args) ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// Sends the SOS alert to every guardian (SMS), optionally also to the
/// 112 emergency number (toggle, default OFF) and auto-dials the first
/// guardian. Fully offline: SMS + dialer need no data connection.
class GuardianAlertService extends ChangeNotifier {
  GuardianAlertService._privateConstructor();
  static final GuardianAlertService instance =
      GuardianAlertService._privateConstructor();

  static const String settingKeyAlert112 = 'alert_112';

  static const String smsFooter = 'Sent from the SHADOW safety app.';

  /// A recording MMS that keeps failing (e.g. the clip is larger than the
  /// carrier's MMS limit) is dropped after this many retries so the outbox
  /// does not retry forever. The clip stays in the gallery for manual sharing.
  static const int maxRecordingSendAttempts = 5;

  GuardianAlertGateway gateway = AndroidGuardianAlertGateway();

  List<GuardianAlertRecipient> _recipients = const [];
  String? _lastError;
  bool _alerting = false;
  bool _recordingSending = false;
  bool _recordingSendFailed = false;
  String? _lastRecordingNote;
  String? _lastRecordingPath;
  int _pendingOutbox = 0;
  bool _flushingOutbox = false;

  List<GuardianAlertRecipient> get recipients => List.unmodifiable(_recipients);
  String? get lastError => _lastError;
  bool get alerting => _alerting;
  bool get anyFailed => _recipients.any((r) => !r.sent);
  bool get recordingSending => _recordingSending;
  bool get recordingSendFailed => _recordingSendFailed;
  String? get lastRecordingNote => _lastRecordingNote;

  /// Guardian deliveries currently waiting in the offline outbox. While > 0
  /// the guardian card shows "queued — auto-sent when signal returns".
  int get pendingOutboxCount => _pendingOutbox;
  bool get flushingOutbox => _flushingOutbox;

  /// Whether to also SMS the 112 number on SOS (off by default).
  Future<bool> get alsoText112 async {
    final stored = await DatabaseHelper.instance.getSetting(settingKeyAlert112);
    return stored == 'true';
  }

  /// Builds the SMS body, embedding the live location when available.
  static String buildMessage({
    required String message,
    required double? latitude,
    required double? longitude,
  }) {
    final buffer = StringBuffer(
      message.trim().isEmpty ? 'SOS — I need help!' : message.trim(),
    );
    if (latitude != null && longitude != null) {
      buffer
        ..write('\n\nMy location: $latitude, $longitude')
        ..write('\nhttps://maps.google.com/?q=$latitude,$longitude');
    } else {
      buffer.write('\n\nMy live location is unavailable right now — '
          'please call me.');
    }
    buffer.write('\n\n$smsFooter');
    return buffer.toString();
  }

  /// Sends a guard text (e.g. low-battery status or ETA) to every guardian,
  /// queueing any failure for automatic retry. No auto-dial — this is an
  /// informational message, not an SOS.
  Future<void> sendMessageToGuardians(String body) async {
    final targets = await _loadTargets();
    if (targets.isEmpty) return;

    for (final target in targets) {
      final sent = await gateway.sendSms(target.phone, body);
      if (!sent) {
        await _enqueue(kind: 'sms', name: target.name, phone: target.phone,
            payload: body);
      }
    }
    notifyListeners();
  }

  static String normalizePhone(String input) {
    return input.replaceAll(RegExp(r'[^0-9+]'), '');
  }

  Future<void> setText112(bool enabled) async {
    await DatabaseHelper.instance.setSetting(
      settingKeyAlert112,
      enabled.toString(),
    );
    notifyListeners();
  }

  /// SMS every guardian (+112 when enabled), then auto-dial the first one.
  Future<void> alert({
    required String message,
    required double? latitude,
    required double? longitude,
  }) async {
    final targets = await _loadTargets();
    if (targets.isEmpty) return;

    final body = buildMessage(
      message: message,
      latitude: latitude,
      longitude: longitude,
    );

    _alerting = true;
    _lastError = null;
    notifyListeners();

    final results = <GuardianAlertRecipient>[];
    for (final target in targets) {
      final sent = await gateway.sendSms(target.phone, body);
      if (!sent) {
        await _enqueue(kind: 'sms', name: target.name, phone: target.phone,
            payload: body);
      }
      results.add(
        GuardianAlertRecipient(
          name: target.name,
          phone: target.phone,
          sent: sent,
        ),
      );
    }

    final first = targets.first;
    final dialed = await gateway.dial(first.phone);
    if (!dialed) {
      _lastError = 'Could not open the dialer for ${first.name}.';
    }

    _recipients = results;
    _alerting = false;
    notifyListeners();
  }

  /// Guardian phone targets (users + 112 when enabled), shared by the SMS
  /// alert and the recording sender.
  Future<List<({String name, String phone})>> _loadTargets() async {
    final db = DatabaseHelper.instance;
    final guardians = (await db.getAllUsers())
        .where((u) => u.phone != null && normalizePhone(u.phone!).isNotEmpty)
        .toList();
    final include112 = await alsoText112;
    final emergency = await db.getAllEmergencyContacts();

    return <({String name, String phone})>[
      for (final u in guardians)
        (name: u.name, phone: normalizePhone(u.phone!)),
      if (include112)
        for (final e in emergency)
          if (e.isEmergencyNumber && e.phone == '112')
            (name: e.name, phone: e.phone),
    ];
  }

  /// Sends a saved SOS recording (video or audio) to every guardian as an
  /// MMS-style multimedia message. Offline-safe: failures set a visible note
  /// so the user can retry when the network allows.
  Future<void> sendRecordingToGuardians(String path) async {
    final targets = await _loadTargets();
    if (targets.isEmpty) return;

    _lastRecordingPath = path;
    _recordingSending = true;
    _recordingSendFailed = false;
    _lastRecordingNote = null;
    notifyListeners();

    var anyOk = true;
    for (final target in targets) {
      final ok = await gateway.sendRecording(target.phone, path);
      if (!ok) {
        await _enqueue(kind: 'video', name: target.name, phone: target.phone,
            payload: path);
      }
      anyOk = ok && anyOk;
      await DatabaseHelper.instance.insertActivityLog(
        ActivityLog(
          type: 'sos',
          detail: 'Recording ${ok ? 'sent' : 'queued for auto-resend'} to '
              '${target.name} (${target.phone})',
        ),
      );
    }

    _recordingSending = false;
    _recordingSendFailed = !anyOk;
    _lastRecordingNote = anyOk
        ? 'Recording sent to ${targets.map((t) => t.name).join(', ')}.'
        : 'Recording queued — will auto-send when signal returns.';
    notifyListeners();
  }

  /// Builds the SMS that carries the signed cloud link to an SOS segment.
  static String buildCloudLinkMessage({
    required String link,
    required double? latitude,
    required double? longitude,
  }) {
    final buffer = StringBuffer('SHADOW SOS recording — watch the video here:')
      ..write('\n$link');
    if (latitude != null && longitude != null) {
      buffer
        ..write('\n\nMy location: $latitude, $longitude')
        ..write('\nhttps://maps.google.com/?q=$latitude,$longitude');
    } else {
      buffer.write('\n\nMy live location is unavailable right now — '
          'please call me.');
    }
    buffer.write('\n\n$smsFooter');
    return buffer.toString();
  }

  /// Sends the cloud recording link to every guardian by SMS. Failed sends are
  /// queued in the offline outbox and retried automatically. 112 is included
  /// only when the user enabled "Also text 112"; it cannot open links, so the
  /// dial action remains the primary emergency path.
  /// Returns false only when there is nobody to send to, so callers do not
  /// mark the segment as delivered when the link reached no guardian.
  Future<bool> sendCloudRecordingLink({
    required String link,
    int? sosLogId,
    double? latitude,
    double? longitude,
  }) async {
    final targets = await _loadTargets();
    if (targets.isEmpty) {
      await DatabaseHelper.instance.insertActivityLog(
        ActivityLog(
          type: 'sos',
          detail: 'Cloud recording link ready, but no guardian numbers are '
              'configured',
        ),
      );
      return false;
    }

    final body = buildCloudLinkMessage(
      link: link,
      latitude: latitude,
      longitude: longitude,
    );

    for (final target in targets) {
      final sent = await gateway.sendSms(target.phone, body);
      if (!sent) {
        await _enqueue(
          kind: 'sms',
          name: target.name,
          phone: target.phone,
          payload: body,
        );
      }
      await DatabaseHelper.instance.insertActivityLog(
        ActivityLog(
          type: 'sos',
          detail: 'Cloud recording link ${sent ? 'sent' : 'queued'} to '
              '${target.name} (${target.phone})',
        ),
      );
    }
    notifyListeners();
    return true;
  }

  Future<void> resendLastRecording() async {
    final path = _lastRecordingPath;
    if (path == null || path.isEmpty) return;
    await sendRecordingToGuardians(path);
  }

  /// Persists a failed guardian delivery (SMS body or recording path) so it
  /// can be flushed automatically once signal/connection returns.
  Future<void> _enqueue({
    required String kind,
    required String name,
    required String phone,
    required String payload,
  }) async {
    final db = DatabaseHelper.instance;
    await db.insertOutboxItem(
      AlertOutboxItem(
        kind: kind,
        phone: phone,
        payload: payload,
        recipientName: name,
        createdAt: DateTime.now(),
      ),
    );
    await db.insertActivityLog(
      ActivityLog(
        type: 'sos',
        detail: 'Queued ${kind == 'video' ? 'recording' : 'SMS'} for '
            '$name ($phone) — auto-resend when signal returns',
      ),
    );
    _pendingOutbox++;
    notifyListeners();
  }

  /// Refreshes the queued count from the DB (e.g. after the app restarts).
  Future<void> refreshPendingCount() async {
    _pendingOutbox = await DatabaseHelper.instance.getPendingOutboxCount();
    notifyListeners();
  }

  /// Retries every undelivered outbox entry. Called periodically and on app
  /// resume while the monitoring service keeps the process alive, so queued
  /// guardian messages go out automatically once the device has signal.
  Future<int> flushOutbox() async {
    if (_flushingOutbox) return _pendingOutbox;
    _flushingOutbox = true;
    notifyListeners();
    try {
      final db = DatabaseHelper.instance;
      final items = await db.getUndeliveredOutboxItems();
      for (final item in items) {
        final isMedia = item.kind == 'video';
        if (isMedia && item.attempts >= maxRecordingSendAttempts) {
          await db.deleteOutboxItem(item.id!);
          await db.insertActivityLog(
            ActivityLog(
              type: 'sos',
              detail: 'Recording could not be sent to '
                  '${item.recipientName} (${item.phone}) after '
                  '${item.attempts} attempts — it is still in the gallery',
            ),
          );
          continue;
        }
        final ok = switch (item.kind) {
          'video' => await gateway.sendRecording(item.phone, item.payload),
          _ => await gateway.sendSms(item.phone, item.payload),
        };
        if (ok) {
          await db.markOutboxDelivered(item.id!);
          final label = item.kind == 'video' ? 'recording' : 'SMS';
          await db.insertActivityLog(
            ActivityLog(
              type: 'sos',
              detail: 'Queued $label delivered to '
                  '${item.recipientName} (${item.phone})',
            ),
          );
        } else {
          await db.bumpOutboxAttempt(item.id!);
        }
      }
      _pendingOutbox = await db.getPendingOutboxCount();
      return _pendingOutbox;
    } finally {
      _flushingOutbox = false;
      notifyListeners();
    }
  }

  @visibleForTesting
  void resetForTest() {
    _recipients = const [];
    _lastError = null;
    _alerting = false;
    _recordingSending = false;
    _recordingSendFailed = false;
    _lastRecordingNote = null;
    _lastRecordingPath = null;
    _pendingOutbox = 0;
    _flushingOutbox = false;
  }
}
