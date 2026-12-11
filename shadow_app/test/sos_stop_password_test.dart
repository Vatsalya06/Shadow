import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/core/auth/auth_service.dart';
import 'package:shadow_safety/core/session/session_service.dart';
import 'package:shadow_safety/data/database/database_helper.dart';
import 'package:shadow_safety/data/models/sos_log.dart';
import 'package:shadow_safety/features/settings/settings_screen.dart';
import 'package:shadow_safety/features/sos/sos_screen.dart';
import 'package:shadow_safety/features/sos/sos_service.dart';

const _safePassword = 'safe1234';
const _duressPassword = 'duress1234';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    DatabaseHelper.databasePathOverride = Directory.systemTemp
        .createTempSync('shadow_sos_stop_password_test')
        .path;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    AuthService.instance.resetForTest(prefs);
    await AuthService.instance.setSosSafePassword(_safePassword);
    await AuthService.instance.setSosDuressPassword(
      _duressPassword,
      currentSafe: _safePassword,
    );
    final sos = SosService.instance;
    sos.reset();
    sos.locationProvider = () async => null;
    sos.onActivateAutoRecord = null;
    sos.onRequestQuickEvidence = null;
    sos.onRequestTimedFirstSegment = null;
    sos.onCompleteStopRecord = null;
    sos.onCancelDiscardRecord = null;
    sos.onSosActivated = null;
    await sos.setDuressFakeOff(false);
  });

  tearDown(() async {
    await DatabaseHelper.instance.deleteDatabase();
    SosService.instance.reset();
    await SosService.instance.setDuressFakeOff(false);
  });

  Future<void> pumpSos(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.llfbandit.record/messages'),
      (call) async => null,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.record/messages'),
        null,
      );
    });

    await tester.runAsync(() async {
      await DatabaseHelper.instance.database;
    });
    await tester.pumpWidget(const MaterialApp(home: SosScreen()));
    await tester.pump();
  }

  Future<void> activateSos(WidgetTester tester) async {
    await tester.runAsync(() => SosService.instance.activateSOS());
    await tester.pump();
    expect(find.text('SOS Activated'), findsOneWidget);
  }

  /// Lets real async work (SQLite/prefs, password hashing) settle, then
  /// rebuilds the test tree. Several rounds: a single short window can end
  /// while completeSOS() is still between its phase flip and its final
  /// notifyListeners, leaving the tree one rebuild behind the service.
  Future<void> flushRealAsync(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();
    }
  }

  Future<void> openPadAndEnter(WidgetTester tester, String password) async {
    await tester.tap(find.text('Complete SOS'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your SOS password to continue.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, password);
    await tester.tap(find.text('Continue'));
  }

  testWidgets('safe password completes SOS with a way back home', (
    tester,
  ) async {
    await pumpSos(tester);
    await activateSos(tester);

    await openPadAndEnter(tester, _safePassword);
    await flushRealAsync(tester);

    expect(tester.takeException(), isNull);
    expect(SosService.instance.phase, SosPhase.completed);
    expect(SosService.instance.duressFakeOff, isFalse);
    expect(find.text('Enter your SOS password to continue.'), findsNothing);
    expect(find.text('SOS completed'), findsOneWidget);
    expect(find.text('Back to Home'), findsOneWidget);

    await tester.tap(find.text('Back to Home'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(SosService.instance.phase, SosPhase.inactive);
    expect(find.text('SOS Inactive'), findsOneWidget);
  });

  testWidgets('duress password shows fake off; triple-tap reopens pad', (
    tester,
  ) async {
    await pumpSos(tester);
    await activateSos(tester);

    await openPadAndEnter(tester, _duressPassword);
    await flushRealAsync(tester);

    expect(tester.takeException(), isNull);
    expect(SosService.instance.phase, SosPhase.activated);
    expect(SosService.instance.duressFakeOff, isTrue);
    expect(find.text('SOS turned off'), findsOneWidget);

    // Hidden gesture: tap the green shield three times in quick succession.
    final shield = find.byIcon(Icons.health_and_safety).last;
    await tester.tap(shield);
    await tester.pump();
    await tester.tap(shield);
    await tester.pump();
    await tester.tap(shield);
    await tester.pumpAndSettle();
    expect(find.text('Enter your SOS password to continue.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, _safePassword);
    await tester.tap(find.text('Continue'));
    await flushRealAsync(tester);

    expect(tester.takeException(), isNull);
    expect(SosService.instance.phase, SosPhase.completed);
    expect(SosService.instance.duressFakeOff, isFalse);
    expect(find.text('SOS completed'), findsOneWidget);
  });

  testWidgets('wrong passwords lock the pad, then unlock after the wait', (
    tester,
  ) async {
    await pumpSos(tester);
    await activateSos(tester);

    await tester.tap(find.text('Complete SOS'));
    await tester.pumpAndSettle();

    for (var attempt = 0; attempt < 3; attempt++) {
      await tester.enterText(find.byType(TextField).first, 'wrong-pass');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    expect(tester.takeException(), isNull);
    expect(find.text('Incorrect password.'), findsOneWidget);
    expect(find.text('Too many wrong tries — wait a moment.'), findsOneWidget);
    final continueButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Continue'),
    );
    expect(continueButton.onPressed, isNull);

    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    final unlockedButton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Continue'),
    );
    expect(unlockedButton.onPressed, isNotNull);
  });

  testWidgets('settings SOS dialog eye toggles show/hide new passwords', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionServiceProvider.overrideWithValue(SessionService(prefs)),
        ],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.text('SOS stop passwords');
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    // Dialog fields in order: current safe, new safe, duress.
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    expect(fields, findsNWidgets(3));
    bool obscureAt(int i) => tester.widget<TextField>(fields.at(i)).obscureText;
    expect(obscureAt(1), isTrue);
    expect(obscureAt(2), isTrue);

    // Eye toggles exist on the new-safe and duress fields only.
    expect(find.byIcon(Icons.visibility_outlined), findsNWidgets(2));

    await tester.tap(find.byIcon(Icons.visibility_outlined).first);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
    expect(obscureAt(1), isFalse); // new safe now visible
    expect(obscureAt(2), isTrue); // duress still hidden

    await tester.tap(find.byIcon(Icons.visibility_off_outlined));
    await tester.pumpAndSettle();
    expect(obscureAt(1), isTrue);

    await tester.tap(find.byIcon(Icons.visibility_outlined).last);
    await tester.pumpAndSettle();
    expect(obscureAt(2), isFalse); // duress now visible
    expect(obscureAt(1), isTrue);

    expect(tester.takeException(), isNull);
  });

  testWidgets('cold reopen restores an activated SOS behind the fake-off', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await DatabaseHelper.instance.database;
      await DatabaseHelper.instance.insertSosLog(
        SosLog(
          timestamp: DateTime.now(),
          status: SosStatus.activated,
          message: 'restore test',
        ),
      );
      await SosService.instance.setDuressFakeOff(true);
    });
    SosService.instance.reset();

    await pumpSos(tester);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(SosService.instance.phase, SosPhase.activated);
    expect(SosService.instance.duressFakeOff, isTrue);
    expect(find.text('SOS turned off'), findsOneWidget);
  });

  testWidgets('cold reopen clears a stale fake-off flag', (tester) async {
    await tester.runAsync(() async {
      await DatabaseHelper.instance.database;
      await SosService.instance.setDuressFakeOff(true);
    });
    SosService.instance.reset();

    await pumpSos(tester);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(SosService.instance.phase, SosPhase.inactive);
    expect(SosService.instance.duressFakeOff, isFalse);
    expect(find.text('SOS Inactive'), findsOneWidget);
    expect(find.text('SOS turned off'), findsNothing);
  });
}
