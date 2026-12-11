import 'package:flutter_test/flutter_test.dart';
import 'package:shadow_safety/features/sos/cloud_config_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    CloudConfigService.instance.resetForTest();
    await CloudConfigService.instance.initialize();
  });

  test('defaults to unconfigured with the default bucket', () {
    final c = CloudConfigService.instance;
    expect(c.isConfigured, isFalse);
    expect(c.bucket, CloudConfigService.defaultBucket);
    expect(c.url, isEmpty);
    expect(c.anonKey, isEmpty);
    expect(c.initialized, isTrue);
  });

  test('save marks the service configured and persists values', () async {
    final c = CloudConfigService.instance;
    await c.save(
      url: 'https://example.supabase.co',
      anonKey: 'anon-key-123',
      bucket: 'my-bucket',
    );
    expect(c.isConfigured, isTrue);
    expect(c.url, 'https://example.supabase.co');
    expect(c.anonKey, 'anon-key-123');
    expect(c.bucket, 'my-bucket');

    // Re-initialize from prefs to confirm persistence.
    c.resetForTest();
    await c.initialize();
    expect(c.isConfigured, isTrue);
    expect(c.url, 'https://example.supabase.co');
    expect(c.bucket, 'my-bucket');
  });

  test('an empty bucket falls back to the default bucket', () async {
    final c = CloudConfigService.instance;
    await c.save(url: 'https://x.co', anonKey: 'k', bucket: '   ');
    expect(c.bucket, CloudConfigService.defaultBucket);
  });

  test('clear removes configuration', () async {
    final c = CloudConfigService.instance;
    await c.save(url: 'https://x.co', anonKey: 'k', bucket: 'b');
    expect(c.isConfigured, isTrue);
    await c.clear();
    expect(c.isConfigured, isFalse);
    expect(c.url, isEmpty);
    expect(c.anonKey, isEmpty);
    expect(c.bucket, CloudConfigService.defaultBucket);
  });

  test('isConfigured requires both url and anon key', () async {
    final c = CloudConfigService.instance;
    await c.save(url: 'https://x.co', anonKey: '', bucket: 'b');
    expect(c.isConfigured, isFalse);
    await c.save(url: '', anonKey: 'k', bucket: 'b');
    expect(c.isConfigured, isFalse);
  });
}
