import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Publishes finished SOS segments to the public gallery (Movies/SHADOW and
/// Music/SHADOW) through Android MediaStore. The app keeps a temporary
/// staging file until the segment has been uploaded and guardians notified.
class GalleryService {
  GalleryService._privateConstructor();
  static final GalleryService instance = GalleryService._privateConstructor();

  static const MethodChannel _channel = MethodChannel('shadow/media');

  @visibleForTesting
  Future<String?> Function(String path, String displayName, String mimeType)?
  saveOverride;

  @visibleForTesting
  Future<bool> Function(String uri)? deleteOverride;

  String mimeTypeForPath(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.m4a') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.mp3') ||
        lower.endsWith('.wav')) {
      return lower.endsWith('.wav') ? 'audio/wav' : 'audio/mp4';
    }
    return 'video/mp4';
  }

  /// Returns the content:// URI when the media was published, or `null` when
  /// the platform refused (e.g. permission denied, unsupported device).
  Future<String?> saveToGallery({
    required String path,
    required String displayName,
    String? mimeType,
  }) async {
    final override = saveOverride;
    if (override != null) {
      return override(path, displayName, mimeType ?? mimeTypeForPath(path));
    }
    try {
      return await _channel.invokeMethod<String>('saveToGallery', {
        'path': path,
        'displayName': displayName,
        'mimeType': mimeType ?? mimeTypeForPath(path),
      });
    } catch (_) {
      return null;
    }
  }

  Future<bool> deleteFromGallery(String uri) async {
    final override = deleteOverride;
    if (override != null) return override(uri);
    try {
      return await _channel.invokeMethod<bool>('deleteFromGallery', {
            'uri': uri,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
