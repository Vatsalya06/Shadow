import 'package:flutter/material.dart';

import 'features/fake_call/fake_call_scheduler.dart';
import 'features/fake_call/fake_call_screen.dart';
import 'features/guardians/guardian_screen.dart';
import 'features/safety/anomaly/anomaly_service.dart';
import 'features/safety/monitor_service.dart';
import 'features/safety/safety_checkin.dart';
import 'features/safety/notification_service.dart';
import 'features/sos/guardian_alert_service.dart';
import 'features/sos/low_battery_alert.dart';
import 'features/sos/recording_service.dart';
import 'features/sos/sos_screen.dart';
import 'features/sos/sos_service.dart';
import 'features/sos/voice_sos_screen.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.instance.initialize();
  NotificationService.instance.onNotificationTap =
      FakeCallScheduler.instance.handleNotificationPayload;
  FakeCallScheduler.instance.onLaunchRequested = () {
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) return;
    navigator.push(
      MaterialPageRoute(builder: (_) => const FakeCallScreen(autostart: true)),
    );
  };
  // AnomalyService constructor already bridges engine -> notifications/SOS.
  AnomalyService.instance;
  // A saved SOS recording segment -> guardian delivery (MMS). Only fired for
  // active SOS sessions, never for casual manual recordings.
  Future<void> deliverToGuardians(String path) async {
    if (SosService.instance.phase != SosPhase.activated) return;
    await GuardianAlertService.instance.sendRecordingToGuardians(path);
  }

  SosService.instance
    ..onActivateAutoRecord = RecordingService.instance.startRecording
    ..onCompleteStopRecord = () async {
      final path = await RecordingService.instance.stopRecording();
      if (path != null && path.isNotEmpty) {
        await deliverToGuardians(path);
      }
    }
    ..onCancelDiscardRecord = RecordingService.instance.cancelRecording
    ..onSosActivated = ({required message, latitude, longitude}) =>
        GuardianAlertService.instance.alert(
          message: message,
          latitude: latitude,
          longitude: longitude,
        );
  RecordingService.instance.onSegmentSaved = deliverToGuardians;
  // Background duties: outbox flush while the process is alive + on resume.
  MonitorService.instance.start();
  await GuardianAlertService.instance.refreshPendingCount();
  await LowBatteryAlert.instance.refreshDestinationCache();
  await FakeCallScheduler.instance.initialize();
  try {
    await NotificationService.instance.ensurePermission();
  } catch (_) {}
  runApp(const ShadowApp());
}

class ShadowApp extends StatelessWidget {
  const ShadowApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SHADOW Safety',
      debugShowCheckedModeBanner: false,
      navigatorKey: appNavigatorKey,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('SHADOW')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 8),
          _ModuleCard(
            icon: Icons.sos,
            color: Colors.red,
            title: 'SOS',
            subtitle: 'Offline activation, location, recording, SQLite log',
            onTap: () =>
                Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const SosScreen())),
          ),
          _ModuleCard(
            icon: Icons.travel_explore,
            color: Colors.deepPurple,
            title: 'Safety Check-in',
            subtitle: 'Traveling mode, periodic prompts, auto-SOS',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SafetyCheckinScreen()),
            ),
          ),
          _ModuleCard(
            icon: Icons.record_voice_over,
            color: Colors.blue,
            title: 'Voice SOS',
            subtitle: 'Say "help me" or "sos" to trigger an alarm',
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const VoiceSosScreen())),
          ),
          _ModuleCard(
            icon: Icons.people,
            color: Colors.teal,
            title: 'Guardian Contacts',
            subtitle: 'Store emergency contacts offline',
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const GuardianScreen())),
          ),
          _ModuleCard(
            icon: Icons.phone_in_talk,
            color: Colors.orange,
            title: 'Fake Call',
            subtitle: 'Trigger a simulated incoming call to escape',
            onTap: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const FakeCallScreen())),
          ),
        ],
      ),
    );
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: ListTile(
        contentPadding: const EdgeInsets.all(16),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.15),
          child: Icon(icon, color: color),
        ),
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
