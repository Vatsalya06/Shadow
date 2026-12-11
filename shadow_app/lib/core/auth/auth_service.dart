import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local app lock: a PIN/password hashed with a random salt, plus optional
/// device biometrics. Nothing leaves the phone.
class AuthService {
  AuthService._privateConstructor();
  static final AuthService instance = AuthService._privateConstructor();

  static const String keyEnabled = 'app_lock_enabled';
  static const String keyType = 'app_lock_type';
  static const String keySalt = 'app_lock_salt';
  static const String keyHash = 'app_lock_hash';
  static const String keyBiometric = 'app_lock_biometric';

  // Separate SOS-stop passwords (never the app-lock credential):
  // safe = really stop SOS; duress = show a fake "SOS off" screen while
  // recording/SOS continues covertly in the background.
  static const String keySosSafeSalt = 'sos_safe_salt';
  static const String keySosSafeHash = 'sos_safe_hash';
  static const String keySosDuressSalt = 'sos_duress_salt';
  static const String keySosDuressHash = 'sos_duress_hash';

  /// Iterated SHA-256. Fast enough for a local unlock prompt while making an
  /// offline guess at a 6-digit PIN expensive on a phone.
  static const int hashIterations = 40000;

  SharedPreferences? _prefs;
  bool _initialized = false;
  bool _enabled = false;
  bool _biometric = false;
  String _lockType = 'pin';
  bool _sosSafeSet = false;
  bool _sosDuressSet = false;

  bool get initialized => _initialized;
  bool get enabled => _enabled;
  bool get biometricEnabled => _biometric;
  String get lockType => _lockType;
  bool get sosSafeSet => _sosSafeSet;
  bool get sosDuressSet => _sosDuressSet;
  bool get sosPasswordsSet => _sosSafeSet && _sosDuressSet;

  Future<void> initialize() async {
    if (_initialized && _prefs != null) return;
    _prefs = await SharedPreferences.getInstance();
    _load();
  }

  void _load() {
    final prefs = _prefs;
    _enabled = prefs?.getBool(keyEnabled) ?? false;
    _biometric = prefs?.getBool(keyBiometric) ?? false;
    _lockType = prefs?.getString(keyType) ?? 'pin';
    _sosSafeSet = (prefs?.getString(keySosSafeHash) ?? '').isNotEmpty;
    _sosDuressSet = (prefs?.getString(keySosDuressHash) ?? '').isNotEmpty;
    _initialized = true;
  }

  Future<bool> _storeSosCredential(
    String secret, {
    required String saltKey,
    required String hashKey,
  }) async {
    final trimmed = secret.trim();
    if (trimmed.length < 4) return false;
    await initialize();
    try {
      final salt = _randomSalt();
      await _prefs!.setString(saltKey, salt);
      await _prefs!.setString(hashKey, hashSecret(trimmed, salt));
      _load();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _verifySosCredential(
    String secret, {
    required String saltKey,
    required String hashKey,
  }) async {
    await initialize();
    final prefs = _prefs;
    if (prefs == null) return false;
    final salt = prefs.getString(saltKey);
    final expected = prefs.getString(hashKey);
    if (salt == null || expected == null || salt.isEmpty || expected.isEmpty) {
      return false;
    }
    final actual = hashSecret(secret.trim(), salt);
    return _constantTimeEquals(expected, actual);
  }

  /// Sets/changes the safe SOS-stop password. Changing an existing one
  /// requires proving knowledge of the current safe password.
  Future<bool> setSosSafePassword(String secret, {String? currentSafe}) async {
    if (_sosSafeSet) {
      if (currentSafe == null || !await verifySosSafe(currentSafe)) return false;
    }
    return _storeSosCredential(
      secret,
      saltKey: keySosSafeSalt,
      hashKey: keySosSafeHash,
    );
  }

  /// Sets/changes the duress SOS-stop password; requires the safe password.
  Future<bool> setSosDuressPassword(
    String secret, {
    required String currentSafe,
  }) async {
    if (!await verifySosSafe(currentSafe)) return false;
    if (secret.trim() == currentSafe.trim()) return false;
    return _storeSosCredential(
      secret,
      saltKey: keySosDuressSalt,
      hashKey: keySosDuressHash,
    );
  }

  Future<bool> verifySosSafe(String secret) => _verifySosCredential(
        secret,
        saltKey: keySosSafeSalt,
        hashKey: keySosSafeHash,
      );

  Future<bool> verifySosDuress(String secret) => _verifySosCredential(
        secret,
        saltKey: keySosDuressSalt,
        hashKey: keySosDuressHash,
      );

  /// Stores a new credential and turns the lock on. [type] is `pin` or
  /// `password`. Returns false when the secret is too short or storage fails.
  Future<bool> setCredential({
    required String type,
    required String secret,
    bool biometric = false,
  }) async {
    await initialize();
    final trimmed = secret.trim();
    final minLength = type == 'pin' ? 4 : 6;
    if (trimmed.length < minLength) return false;

    try {
      final salt = _randomSalt();
      final hash = hashSecret(trimmed, salt);
      final prefs = _prefs!;
      await prefs.setString(keySalt, salt);
      await prefs.setString(keyHash, hash);
      await prefs.setString(keyType, type);
      await prefs.setBool(keyEnabled, true);
      await prefs.setBool(keyBiometric, biometric);
      _load();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> verify(String secret) async {
    await initialize();
    final prefs = _prefs;
    if (prefs == null || !_enabled) return false;
    final salt = prefs.getString(keySalt);
    final expected = prefs.getString(keyHash);
    if (salt == null || expected == null) return false;
    final actual = hashSecret(secret.trim(), salt);
    return _constantTimeEquals(expected, actual);
  }

  Future<void> setBiometricEnabled(bool value) async {
    await initialize();
    _biometric = value;
    await _prefs?.setBool(keyBiometric, value);
  }

  Future<void> disable() async {
    await initialize();
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setBool(keyEnabled, false);
    await prefs.remove(keySalt);
    await prefs.remove(keyHash);
    await prefs.setBool(keyBiometric, false);
    _load();
  }

  Future<bool> canUseBiometrics() async {
    try {
      final auth = LocalAuthentication();
      if (!await auth.isDeviceSupported()) return false;
      return await auth.canCheckBiometrics;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticateBiometric() async {
    try {
      final auth = LocalAuthentication();
      return await auth.authenticate(
        localizedReason: 'Unlock SHADOW',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
    } catch (_) {
      return false;
    }
  }

  /// Visible for tests and diagnostics.
  static String hashSecret(String secret, String salt) {
    var digest = sha256.convert(utf8.encode('$salt:$secret'));
    final saltBytes = utf8.encode(salt);
    for (var i = 1; i < hashIterations; i++) {
      digest = sha256.convert(<int>[...digest.bytes, ...saltBytes]);
    }
    return digest.toString();
  }

  static String _randomSalt() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  @visibleForTesting
  void resetForTest(SharedPreferences prefs) {
    _prefs = prefs;
    _initialized = false;
    _enabled = false;
    _biometric = false;
    _lockType = 'pin';
    _load();
  }
}
