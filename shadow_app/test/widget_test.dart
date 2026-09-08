import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:shadow_safety/main.dart';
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

  testWidgets('home shows SOS and Safety Check-in cards', (tester) async {
    await tester.pumpWidget(const ShadowApp());

    expect(find.text('SHADOW'), findsOneWidget);
    expect(find.text('SOS'), findsWidgets);
    expect(find.text('Safety Check-in'), findsOneWidget);
  });

  testWidgets('navigate to SOS screen shows inactive state', (tester) async {
    await tester.pumpWidget(const ShadowApp());

    await tester.tap(find.text('SOS').last);
    await tester.pumpAndSettle();

    expect(find.text('SOS Inactive'), findsOneWidget);
    expect(find.text('ACTIVATE'), findsOneWidget);
  });
}