import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadow_safety/app/app.dart';
import 'package:shadow_safety/core/auth/auth_service.dart';
import 'package:shadow_safety/core/session/session_service.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() {
    SosService.instance.locationProvider = () async => null;
  });

  tearDown(() {
    SosService.instance.reset();
  });

  Future<void> pumpApp(WidgetTester tester, {required bool locked}) async {
    SharedPreferences.setMockInitialValues({'onboarding_completed': true});
    final prefs = await SharedPreferences.getInstance();
    AuthService.instance.resetForTest(prefs);
    if (locked) {
      await AuthService.instance.setCredential(type: 'pin', secret: '1234');
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionServiceProvider.overrideWithValue(SessionService(prefs)),
        ],
        child: const ShadowApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 2200));
    await tester.pumpAndSettle();
  }

  testWidgets('a locked app shows the lock screen instead of home',
      (tester) async {
    await pumpApp(tester, locked: true);

    expect(find.text('SHADOW is locked'), findsOneWidget);
    expect(find.text('Enter your PIN to continue'), findsOneWidget);
    expect(find.text('Safety Check-in'), findsNothing);
  });

  testWidgets('the correct PIN unlocks the app and a wrong one does not',
      (tester) async {
    await pumpApp(tester, locked: true);

    await tester.enterText(find.byType(TextField), '0000');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('That PIN or password did not match'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Safety Check-in'), findsOneWidget);
  });
}
