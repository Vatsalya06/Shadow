import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud_config_service.dart';

class CloudAccountService extends ChangeNotifier {
  CloudAccountService._privateConstructor();
  static final CloudAccountService instance = CloudAccountService._privateConstructor();

  static const String keyEmail = 'cloud_account_email';
  static const String keyUserId = 'cloud_account_user_id';
  static const String provisionUrl =
      String.fromEnvironment('CLOUD_PROVISION_URL', defaultValue: '');
  static const String provisionSecret =
      String.fromEnvironment('CLOUD_PROVISION_SECRET', defaultValue: '');

  String _email = '';
  String _userId = '';
  bool _initialized = false;
  bool _busy = false;
  String? _lastError;

  String get email => _email;
  String get userId => _userId;
  bool get initialized => _initialized;
  bool get busy => _busy;
  String? get lastError => _lastError;
  bool get isConnected => _email.isNotEmpty && CloudConfigService.instance.isConfigured;

  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _email = prefs.getString(keyEmail) ?? '';
      _userId = prefs.getString(keyUserId) ?? '';
    } catch (_) {}
    _initialized = true;
    notifyListeners();
  }

  Future<bool> connect(String email) async {
    final normalized = email.trim().toLowerCase();
    if (!_isValidEmail(normalized)) {
      _lastError = 'Enter a valid email address.';
      notifyListeners();
      return false;
    }
    _busy = true;
    _lastError = null;
    notifyListeners();
    try {
      final ok = provisionUrl.trim().isNotEmpty
          ? await _provisionViaBackend(normalized)
          : await _provisionViaBundledBackend(normalized);
      if (!ok) return false;
      _email = normalized;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(keyEmail, _email);
      await prefs.setString(keyUserId, _userId);
      _lastError = null;
      return true;
    } catch (e) {
      _lastError = 'Could not connect: $e';
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<bool> _provisionViaBackend(String email) async {
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (provisionSecret.trim().isNotEmpty) {
      headers['x-shadow-provision-secret'] = provisionSecret.trim();
    }
    final res = await http
        .post(
          Uri.parse(provisionUrl.trim()),
          headers: headers,
          body: jsonEncode({'email': email, 'app': 'shadow_safety'}),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      _lastError = _extractError(res.body) ?? 'Account setup failed (${res.statusCode}).';
      return false;
    }
    final decoded = jsonDecode(res.body);
    if (decoded is! Map) {
      _lastError = 'Invalid account setup response.';
      return false;
    }
    final url = (decoded['supabaseUrl'] ?? decoded['url'] ?? '').toString().trim();
    final anonKey =
        (decoded['anonKey'] ?? decoded['anon_key'] ?? decoded['key'] ?? '').toString().trim();
    final bucket =
        (decoded['bucket'] ?? CloudConfigService.defaultBucket).toString().trim();
    final userId = (decoded['userId'] ?? decoded['user_id'] ?? '').toString().trim();
    if (url.isEmpty || anonKey.isEmpty) {
      _lastError = 'Account setup response missing storage config.';
      return false;
    }
    await CloudConfigService.instance.save(
      url: url,
      anonKey: anonKey,
      bucket: bucket.isEmpty ? CloudConfigService.defaultBucket : bucket,
    );
    _userId = userId.isEmpty ? _stableId(email) : userId;
    return true;
  }

  Future<bool> _provisionViaBundledBackend(String email) async {
    final config = CloudConfigService.instance;
    final url = config.url.trim().isNotEmpty
        ? config.url.trim()
        : const String.fromEnvironment('SUPABASE_URL');
    final anonKey = config.anonKey.trim().isNotEmpty
        ? config.anonKey.trim()
        : const String.fromEnvironment('SUPABASE_ANON_KEY');
    final bucket = config.bucket.trim().isNotEmpty
        ? config.bucket.trim()
        : const String.fromEnvironment(
            'SUPABASE_BUCKET',
            defaultValue: CloudConfigService.defaultBucket,
          );
    if (url.isEmpty || anonKey.isEmpty) {
      _lastError =
          'Cloud service not configured for this build. Set CLOUD_PROVISION_URL (backend) or bundled SUPABASE_URL/SUPABASE_ANON_KEY.';
      return false;
    }
    _userId = _stableId(email);
    await CloudConfigService.instance.save(url: url, anonKey: anonKey, bucket: bucket);
    return true;
  }

  Future<void> disconnect() async {
    _email = '';
    _userId = '';
    _lastError = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyEmail);
    await prefs.remove(keyUserId);
    await CloudConfigService.instance.clear();
    notifyListeners();
  }

  static bool _isValidEmail(String value) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value);

  static String _stableId(String email) {
    var hash = 5381;
    for (final code in email.codeUnits) {
      hash = ((hash << 5) + hash) + code;
      hash = hash & 0x7fffffff;
    }
    return hash.toRadixString(16);
  }

  static String? _extractError(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final msg = decoded['error_description'] ?? decoded['message'] ?? decoded['error'];
        if (msg != null) return msg.toString();
      }
    } catch (_) {}
    return null;
  }

  @visibleForTesting
  void resetForTest() {
    _email = '';
    _userId = '';
    _initialized = false;
    _busy = false;
    _lastError = null;
  }
}
