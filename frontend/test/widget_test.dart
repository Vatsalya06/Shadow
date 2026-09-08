import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:shadow_app/app/app.dart';
import 'package:shadow_app/app/theme.dart';
import 'package:shadow_app/core/session/session_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<WidgetTester> pumpApp(WidgetTester tester,
      {Map<String, Object> initialValues = const {}}) async {
    SharedPreferences.setMockInitialValues(initialValues);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionServiceProvider.overrideWithValue(SessionService(prefs)),
        ],
        child: const ShadowApp(),
      ),
    );
    return tester;
  }

  testWidgets('first launch shows splash then onboarding',
      (tester) async {
    await pumpApp(tester);

    expect(find.text('SHADOW'), findsOneWidget);

    // Advance past the splash delay.
    await tester.pump(const Duration(milliseconds: 2200));

    expect(find.text('Journey verified, step by step'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
  });

  testWidgets('onboarding completion bypassed when already done',
      (tester) async {
    await pumpApp(
      tester,
      initialValues: {'onboarding_completed': true},
    );

    await tester.pump(const Duration(milliseconds: 2200));

    expect(find.text('Current Safety State'), findsOneWidget);
  });

  testWidgets('theme tokens match expectations', (tester) async {
    expect(AppSpacing.md, 16);
    expect(AppRadius.lg, 16);
  });
}