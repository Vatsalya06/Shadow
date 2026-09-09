import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shadow_safety/features/map/map_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('MapScreen renders the safe-map router with SOS entry point',
      (WidgetTester tester) async {
    const channel = MethodChannel('flutter.baseflow.com/geolocator');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (MethodCall call) async {
        if (call.method == 'isLocationServiceEnabled') return false;
        return null;
      },
    );

    await tester.pumpWidget(const MaterialApp(home: MapScreen()));
    await tester.pump();

    expect(find.byType(Scaffold), findsOneWidget);
    expect(find.text('Safe Map'), findsOneWidget);
    expect(find.text('SOS'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });
}