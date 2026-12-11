import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Runtime-editable Supabase Storage configuration.
///
/// Build-time `--dart-define=SUPABASE_URL=...` values still work, but a blank
/// build previously meant cloud uploads silently failed with "not
/// configured". This lets the user paste their project settings in from the
/// app, stored locally on the device. The anon key is a public client key;
/// never use a service-role key here.
class CloudConfigService extends ChangeNotifier {
  CloudConfigService._privateConstructor();
  static final CloudConfigService instance =
      CloudConfigService._privateConstructor();

  static const String keyUrl = 'cloud_supabase_url';
  static const String keyAnonKey = 'cloud_supabase_anon_key';
  static const String keyBucket = 'cloud_supabase_bucket';
  static const String defaultBucket = 'sos-recordings';

  String _url = '';
  String _anonKey = '';
  String _bucket = defaultBucket;
  bool _initialized = false;

  String get url => _url;
  String get anonKey => _anonKey;
  String get bucket => _bucket;
  bool get initialized => _initialized;
  bool get isConfigured =>
      _url.trim().isNotEmpty && _anonKey.trim().isNotEmpty;

  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _url = prefs.getString(keyUrl) ??
          const String.fromEnvironment('SUPABASE_URL');
      _anonKey = prefs.getString(keyAnonKey) ??
          const String.fromEnvironment('SUPABASE_ANON_KEY');
      _bucket = prefs.getString(keyBucket) ??
          const String.fromEnvironment(
            'SUPABASE_BUCKET',
            defaultValue: defaultBucket,
          );
    } catch (_) {
      _url = const String.fromEnvironment('SUPABASE_URL');
      _anonKey = const String.fromEnvironment('SUPABASE_ANON_KEY');
      _bucket = const String.fromEnvironment(
        'SUPABASE_BUCKET',
        defaultValue: defaultBucket,
      );
    }
    if (_bucket.trim().isEmpty) _bucket = defaultBucket;
    _initialized = true;
    notifyListeners();
  }

  Future<void> save({
    required String url,
    required String anonKey,
    required String bucket,
  }) async {
    _url = url.trim();
    _anonKey = anonKey.trim();
    _bucket = bucket.trim().isEmpty ? defaultBucket : bucket.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyUrl, _url);
    await prefs.setString(keyAnonKey, _anonKey);
    await prefs.setString(keyBucket, _bucket);
    notifyListeners();
  }

  Future<void> clear() async {
    _url = '';
    _anonKey = '';
    _bucket = defaultBucket;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyUrl);
    await prefs.remove(keyAnonKey);
    await prefs.remove(keyBucket);
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    _url = '';
    _anonKey = '';
    _bucket = defaultBucket;
    _initialized = false;
  }
}
