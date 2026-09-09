import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/app/app.dart';
import 'package:shadow_safety/app/theme.dart';
import 'package:shadow_safety/core/session/session_service.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';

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

  Future<WidgetTester> pumpApp(
    WidgetTester tester, {
    bool onboardingCompleted = true,
  }) async {
    SharedPreferences.setMockInitialValues({
      if (onboardingCompleted) 'onboarding_completed': true,
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionServiceProvider.overrideWithValue(SessionService(prefs)),
        ],
        child: const ShadowApp(),
      ),
    );
    // Advance past the splash screen and let its route transition finish.
    await tester.pump(const Duration(milliseconds: 2200));
    await tester.pumpAndSettle();
    return tester;
  }

  testWidgets('home shows SOS and Safety Check-in cards', (tester) async {
    await pumpApp(tester);

    expect(find.text('SHADOW'), findsOneWidget);
    expect(find.text('SOS'), findsWidgets);
    expect(find.text('Safety Check-in'), findsOneWidget);
  });

  testWidgets('navigate to SOS screen shows inactive state', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.text('SOS').last);
    await tester.pumpAndSettle();

    expect(find.text('SOS Inactive'), findsOneWidget);
    expect(find.text('ACTIVATE'), findsOneWidget);
  });

  testWidgets('first launch shows splash then onboarding', (tester) async {
    await pumpApp(tester, onboardingCompleted: false);

    expect(find.text('Journey verified, step by step'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
  });

  testWidgets('theme tokens match expectations', (tester) async {
    expect(AppSpacing.md, 16);
    expect(AppRadius.lg, 16);
  });
}