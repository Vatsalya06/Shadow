import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Result of one cloud upload attempt.
class CloudUploadResult {
  const CloudUploadResult({
    required this.ok,
    this.objectKey,
    this.signedUrl,
    this.error,
  });

  const CloudUploadResult.notConfigured()
    : ok = false,
      objectKey = null,
      signedUrl = null,
      error = 'Cloud storage is not configured';

  final bool ok;
  final String? objectKey;
  final String? signedUrl;
  final String? error;
}

/// Abstraction so the delivery pipeline can be unit-tested without a network.
abstract class CloudStorageService {
  bool get isConfigured;

  Future<CloudUploadResult> upload({
    required File file,
    required String objectKey,
    required String mimeType,
  });

  Future<String?> createSignedUrl(String objectKey, {int expiresInSeconds});
}

/// Supabase Storage implementation using the REST API and the existing http
/// package. Configure at build time:
///
/// ```
/// flutter run --dart-define=SUPABASE_URL=https://xxxx.supabase.co \
///             --dart-define=SUPABASE_ANON_KEY=... \
///             --dart-define=SUPABASE_BUCKET=sos-recordings
/// ```
///
/// The bucket should be private. An RLS/storage policy must allow inserts for
/// the anon role used by the app, otherwise uploads return 403.
class SupabaseCloudStorageService implements CloudStorageService {
  SupabaseCloudStorageService({
    http.Client? client,
    String? baseUrl,
    String? anonKey,
    String? bucket,
  }) : _client = client ?? http.Client(),
       _baseUrl = baseUrl ?? _env('SUPABASE_URL'),
       _anonKey = anonKey ?? _env('SUPABASE_ANON_KEY'),
       _bucket = bucket ?? _env('SUPABASE_BUCKET', fallback: 'sos-recordings');

  static const String _defaultBucket = 'sos-recordings';

  final http.Client _client;
  final String _baseUrl;
  final String _anonKey;
  final String _bucket;

  static String _env(String key, {String fallback = ''}) {
    return switch (key) {
      'SUPABASE_URL' => const String.fromEnvironment('SUPABASE_URL'),
      'SUPABASE_ANON_KEY' => const String.fromEnvironment('SUPABASE_ANON_KEY'),
      'SUPABASE_BUCKET' => const String.fromEnvironment(
        'SUPABASE_BUCKET',
        defaultValue: _defaultBucket,
      ),
      _ => fallback,
    };
  }

  @override
  bool get isConfigured =>
      _baseUrl.trim().isNotEmpty && _anonKey.trim().isNotEmpty;

  Map<String, String> get _headers => {
    'apikey': _anonKey,
    'Authorization': 'Bearer $_anonKey',
    'x-upsert': 'true',
  };

  Uri _objectUri(String objectKey) {
    final normalized = objectKey.replaceAll(RegExp(r'^/+'), '');
    return Uri.parse(
      '${_baseUrl.replaceAll(RegExp(r'/+$'), '')}'
      '/storage/v1/object/$_bucket/$normalized',
    );
  }

  @override
  Future<CloudUploadResult> upload({
    required File file,
    required String objectKey,
    required String mimeType,
  }) async {
    if (!isConfigured) return const CloudUploadResult.notConfigured();
    if (!await file.exists()) {
      return const CloudUploadResult(
        ok: false,
        error: 'Recording file is missing',
      );
    }

    final length = await file.length();
    final request = http.StreamedRequest('POST', _objectUri(objectKey));
    request.headers.addAll({
      ..._headers,
      'Content-Type': mimeType,
      'Cache-Control': '3600',
    });
    request.contentLength = length;

    try {
      final responseFuture = _client.send(request);
      await file.openRead().pipe(request.sink);
      final response = await responseFuture;
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final url = await createSignedUrl(objectKey);
        return CloudUploadResult(
          ok: true,
          objectKey: objectKey,
          signedUrl: url,
        );
      }
      final body = await response.stream.bytesToString();
      return CloudUploadResult(
        ok: false,
        error: 'Upload failed (${response.statusCode}): $body',
      );
    } catch (error) {
      return CloudUploadResult(ok: false, error: error.toString());
    }
  }

  @override
  Future<String?> createSignedUrl(
    String objectKey, {
    int expiresInSeconds = 60 * 60 * 24 * 3,
  }) async {
    if (!isConfigured) return null;
    final normalized = objectKey.replaceAll(RegExp(r'^/+'), '');
    final signBase = '${_baseUrl.replaceAll(RegExp(r'/+$'), '')}'
        '/storage/v1/object/sign/$_bucket/$normalized';
    try {
      final response = await _client.post(
        Uri.parse(signBase),
        headers: {
          ..._headers,
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'expiresIn': expiresInSeconds}),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      final signed = decoded['signedURL'] ?? decoded['signedUrl'];
      if (signed is! String || signed.isEmpty) return null;
      return '${_baseUrl.replaceAll(RegExp(r'/+$'), '')}'
          '/storage/v1$signed';
    } catch (_) {
      return null;
    }
  }
}
