import 'package:flutter_test/flutter_test.dart';
import 'package:shadow_safety/core/auth/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    AuthService.instance.resetForTest(prefs);
  });

  test('a PIN can be verified and a wrong PIN is rejected', () async {
    final service = AuthService.instance;
    expect(await service.setCredential(type: 'pin', secret: '1234'), isTrue);
    expect(service.enabled, isTrue);
    expect(service.lockType, 'pin');

    expect(await service.verify('1234'), isTrue);
    expect(await service.verify('9999'), isFalse);
    expect(await service.verify('12345'), isFalse);
  });

  test('short secrets are rejected', () async {
    final service = AuthService.instance;
    expect(await service.setCredential(type: 'pin', secret: '12'), isFalse);
    expect(await service.setCredential(type: 'password', secret: 'abc'), isFalse);
    expect(service.enabled, isFalse);
  });

  test('the stored credential never contains the plain secret', () async {
    await AuthService.instance.setCredential(type: 'password', secret: 'hunter22');
    final stored = prefs.getString('app_lock_hash')!;
    final salt = prefs.getString('app_lock_salt')!;
    expect(stored, isNot(contains('hunter22')));
    expect(salt, isNotEmpty);
    expect(stored, isNot(salt));
  });

  test('the same secret with a different salt hashes differently', () {
    final a = AuthService.hashSecret('1234', 'salt-a');
    final b = AuthService.hashSecret('1234', 'salt-b');
    expect(a, isNot(b));
    expect(a, AuthService.hashSecret('1234', 'salt-a'));
  });

  test('disabling clears the lock and the credential', () async {
    final service = AuthService.instance;
    await service.setCredential(type: 'pin', secret: '4321');
    await service.disable();
    expect(service.enabled, isFalse);
    expect(prefs.getString('app_lock_hash'), isNull);
    expect(await service.verify('4321'), isFalse);
  });
}
