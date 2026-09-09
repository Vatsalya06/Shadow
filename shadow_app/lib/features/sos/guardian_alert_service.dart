import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../data/database/database_helper.dart';
import '../../data/models/activity_log.dart';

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

  static const String _smsFooter = 'Sent from the SHADOW safety app.';

  GuardianAlertGateway gateway = AndroidGuardianAlertGateway();

  List<GuardianAlertRecipient> _recipients = const [];
  String? _lastError;
  bool _alerting = false;
  bool _recordingSending = false;
  bool _recordingSendFailed = false;
  String? _lastRecordingNote;
  String? _lastRecordingPath;

  List<GuardianAlertRecipient> get recipients => List.unmodifiable(_recipients);
  String? get lastError => _lastError;
  bool get alerting => _alerting;
  bool get anyFailed => _recipients.any((r) => !r.sent);
  bool get recordingSending => _recordingSending;
  bool get recordingSendFailed => _recordingSendFailed;
  String? get lastRecordingNote => _lastRecordingNote;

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
    }
    buffer.write('\n\n$_smsFooter');
    return buffer.toString();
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
      anyOk = ok && anyOk;
      await DatabaseHelper.instance.insertActivityLog(
        ActivityLog(
          type: 'sos',
          detail: 'Recording ${ok ? 'sent' : 'failed to send'} to '
              '${target.name} (${target.phone})',
        ),
      );
    }

    _recordingSending = false;
    _recordingSendFailed = !anyOk;
    _lastRecordingNote = anyOk
        ? 'Recording sent to ${targets.map((t) => t.name).join(', ')}.'
        : 'Recording could not be sent (MMS unsupported or file too large). '
            'Try the retry button.';
    notifyListeners();
  }

  Future<void> resendLastRecording() async {
    final path = _lastRecordingPath;
    if (path == null || path.isEmpty) return;
    await sendRecordingToGuardians(path);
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
  }
}
