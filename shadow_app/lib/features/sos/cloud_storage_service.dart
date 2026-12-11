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
    this.storageFull = false,
  });

  const CloudUploadResult.notConfigured()
    : ok = false,
      objectKey = null,
      signedUrl = null,
      error = 'Cloud storage is not configured',
      storageFull = false;

  final bool ok;
  final String? objectKey;
  final String? signedUrl;
  final String? error;
  final bool storageFull;
}

/// One object stored in cloud backup, as returned by the list API.
class CloudObjectInfo {
  const CloudObjectInfo({
    required this.key,
    this.sizeBytes,
    this.updatedAt,
  });

  final String key;
  final int? sizeBytes;
  final DateTime? updatedAt;

  String get fileName => key.split('/').last;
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

  Future<bool> deleteObject(String objectKey);

  /// Lists objects under [prefix] (e.g. `sos/<userId>/`), newest first.
  /// Throws on network/HTTP errors so callers can show them.
  Future<List<CloudObjectInfo>> listObjects(String prefix);
}

/// Supabase Storage implementation using the REST API and the existing http
/// package. Configure at build time or at runtime via CloudConfigService.
///
/// The bucket should be private. An RLS/storage policy must allow inserts and
/// selects/signs for the anon role used by the app, otherwise uploads return 403.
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
    'apikey': _anonKey.trim(),
    'Authorization': 'Bearer ${_anonKey.trim()}',
    'x-upsert': 'true',
  };

  String get _normalizedBase => _baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Uri _objectUri(String objectKey) {
    final normalized = objectKey.replaceAll(RegExp(r'^/+'), '');
    return Uri.parse('$_normalizedBase/storage/v1/object/$_bucket/$normalized');
  }

  /// True when the *project quota* is exhausted (402/507 or quota wording).
  /// Deleting old recordings fixes this.
  static bool _isQuotaError(int status, String body) {
    final lower = body.toLowerCase();
    return status == 402 ||
        status == 507 ||
        lower.contains('quota') ||
        lower.contains('storage full') ||
        (lower.contains('exceeded') && lower.contains('storage'));
  }

  /// True when a *single file* exceeds the bucket limit (413). Deleting old
  /// recordings does not fix this — the segment itself must be smaller.
  static bool _isTooLargeError(int status, String body) {
    final lower = body.toLowerCase();
    return status == 413 ||
        lower.contains('payload too large') ||
        lower.contains('entity too large') ||
        lower.contains('file size') && lower.contains('exceed');
  }

  static bool _looksLikeStorageFull(int status, String body) =>
      _isQuotaError(status, body) || _isTooLargeError(status, body);

  static String _friendlyError(int status, String body) {
    final lower = body.toLowerCase();
    if (_isTooLargeError(status, body)) {
      return 'Recording is too large for the cloud bucket (50 MB per file). '
          'SHADOW now records shorter segments; tap Manage to view stored recordings.';
    }
    if (_isQuotaError(status, body)) {
      return 'Cloud storage is full. Tap the storage message in Cloud backup to view and delete old recordings, then uploads resume automatically.';
    }
    if (status == 400 &&
        (lower.contains('bucket not found') ||
            lower.contains('not found') && lower.contains('bucket'))) {
      return 'Bucket not found. Create a private bucket named correctly in Supabase Storage.';
    }
    if (status == 401 || status == 403) {
      return 'Access denied by Supabase (check project URL, anon key, and Storage RLS policies for insert/select on this bucket).';
    }
    if (status == 404) {
      return 'Upload endpoint or bucket not found. Check the Project URL and bucket name.';
    }
    return 'Upload failed ($status): $body';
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
      final response = await responseFuture.timeout(
        const Duration(seconds: 90),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final url = await createSignedUrl(objectKey);
        if (url == null || url.isEmpty) {
          return CloudUploadResult(
            ok: false,
            objectKey: objectKey,
            error:
                'Upload succeeded but signed link failed. Add Supabase Storage policy for anon role: SELECT (and sign/read) on bucket "$_bucket" objects (e.g. sos/*, healthcheck/*).',
          );
        }
        return CloudUploadResult(
          ok: true,
          objectKey: objectKey,
          signedUrl: url,
        );
      }
      final body = await response.stream.bytesToString();
      return CloudUploadResult(
        ok: false,
        error: _friendlyError(response.statusCode, body),
        storageFull: _looksLikeStorageFull(response.statusCode, body),
      );
    } catch (error) {
      return CloudUploadResult(ok: false, error: 'Network/error: $error');
    }
  }

  @override
  Future<String?> createSignedUrl(
    String objectKey, {
    int expiresInSeconds = 60 * 60 * 24 * 3,
  }) async {
    if (!isConfigured) return null;
    final normalized = objectKey.replaceAll(RegExp(r'^/+'), '');
    final signUri =
        Uri.parse('$_normalizedBase/storage/v1/object/sign/$_bucket/$normalized');
    final signHeaders = {
      ..._headers,
      'Content-Type': 'application/json',
    };
    try {
      // Supabase variants differ by version: some expect POST with expiresIn,
      // others accept GET sign endpoint.
      var response = await _client
          .post(
            signUri,
            headers: signHeaders,
            body: jsonEncode({'expiresIn': expiresInSeconds}),
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        response = await _client
            .post(
              signUri,
              headers: signHeaders,
              body: jsonEncode({'expires_in': expiresInSeconds}),
            )
            .timeout(const Duration(seconds: 30));
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        response = await _client
            .get(signUri, headers: _headers)
            .timeout(const Duration(seconds: 30));
      }
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      final signed = decoded['signedURL'] ??
          decoded['signedUrl'] ??
          decoded['signed_url'] ??
          decoded['url'];
      if (signed is! String || signed.isEmpty) return null;
      if (signed.startsWith('http')) return signed;
      // Returned path can be "/object/sign/..." or "/sign/...".
      final path = signed.startsWith('/') ? signed : '/$signed';
      if (path.startsWith('/storage/v1/')) return '$_normalizedBase$path';
      if (path.startsWith('/object/')) return '$_normalizedBase/storage/v1$path';
      return '$_normalizedBase/storage/v1/object$path';
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<CloudObjectInfo>> listObjects(String prefix) async {
    if (!isConfigured) return const <CloudObjectInfo>[];
    final normalized = prefix.replaceAll(RegExp(r'^/+'), '');
    final results = <CloudObjectInfo>[];
    // The Supabase list API is non-recursive: it returns one folder level
    // (files have an id, subfolders have id == null). Walk folders until
    // every object under [prefix] is collected.
    final pending = <String>[normalized];
    final seenFolders = <String>{};
    const pageSize = 100;
    while (pending.isNotEmpty) {
      final folder = pending.removeLast();
      if (!seenFolders.add(folder)) continue;
      var offset = 0;
      while (true) {
        final uri = Uri.parse('$_normalizedBase/storage/v1/object/list/$_bucket');
        final response = await _client
            .post(
              uri,
              headers: {..._headers, 'Content-Type': 'application/json'},
              body: jsonEncode({
                'prefix': folder,
                'limit': pageSize,
                'offset': offset,
                'sortBy': {'column': 'created_at', 'order': 'desc'},
              }),
            )
            .timeout(const Duration(seconds: 30));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw Exception(_friendlyError(response.statusCode, response.body));
        }
        final decoded = jsonDecode(response.body);
        if (decoded is! List) break;
        for (final entry in decoded) {
          if (entry is! Map) continue;
          final name = (entry['name'] ?? '').toString();
          if (name.isEmpty) continue;
          final key = '$folder${folder.endsWith('/') ? '' : '/'}$name';
          if (entry['id'] == null) {
            pending.add('$key/');
            continue;
          }
          final metadata = entry['metadata'];
          final size =
              metadata is Map ? (metadata['size'] as num?)?.toInt() : null;
          final updatedRaw =
              (entry['updated_at'] ?? entry['created_at'])?.toString();
          results.add(CloudObjectInfo(
            key: key,
            sizeBytes: size,
            updatedAt: updatedRaw == null ? null : DateTime.tryParse(updatedRaw),
          ));
        }
        if (decoded.length < pageSize) break;
        offset += pageSize;
      }
    }
    results.sort((a, b) {
      final at = a.updatedAt;
      final bt = b.updatedAt;
      if (at == null || bt == null) return a.key.compareTo(b.key);
      return bt.compareTo(at);
    });
    return results;
  }

  @override
  Future<bool> deleteObject(String objectKey) async {
    if (!isConfigured) return false;
    final normalized = objectKey.replaceAll(RegExp(r'^/+'), '');
    try {
      final response = await _client
          .delete(
            Uri.parse(
              '$_normalizedBase/storage/v1/object/$_bucket/$normalized',
            ),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 30));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}
