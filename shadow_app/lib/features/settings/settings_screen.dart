import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/auth/auth_service.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/session_service.dart';
import '../../core/widgets/shell_app_bar.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  static const route = '/settings';

  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late bool _safetyAlerts;
  late bool _autoStartTravelMode;

  @override
  void initState() {
    super.initState();
    final service = ref.read(sessionServiceProvider);
    _safetyAlerts = service.safetyAlertsEnabled;
    _autoStartTravelMode = service.autoStartTravelMode;
  }

  Future<void> _showSosPasswordsDialog() async {
    final auth = AuthService.instance;
    final currentController = TextEditingController();
    final safeController = TextEditingController();
    final duressController = TextEditingController();
    String? error;
    var obscureSafe = true;
    var obscureDuress = true;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('SOS stop passwords'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Safe password: really stops an SOS. '
                  'Duress password: shows a fake "SOS off" screen while SOS '
                  'keeps recording secretly in the background. '
                  'On that fake screen, tap the green shield three times to '
                  'reopen the password pad. '
                  'Memorise both — there is no recovery.',
                ),
                const SizedBox(height: 12),
                if (auth.sosSafeSet)
                  TextField(
                    controller: currentController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Current safe password',
                      border: OutlineInputBorder(),
                    ),
                  ),
                if (auth.sosSafeSet) const SizedBox(height: 12),
                TextField(
                  controller: safeController,
                  obscureText: obscureSafe,
                  decoration: InputDecoration(
                    labelText: auth.sosSafeSet
                        ? 'New safe password'
                        : 'Safe password (4+ characters)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: obscureSafe ? 'Show password' : 'Hide password',
                      icon: Icon(
                        obscureSafe
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setDialogState(() => obscureSafe = !obscureSafe),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: duressController,
                  obscureText: obscureDuress,
                  decoration: InputDecoration(
                    labelText: 'Duress password (different from safe)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: obscureDuress
                          ? 'Show password'
                          : 'Hide password',
                      icon: Icon(
                        obscureDuress
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                      onPressed: () =>
                          setDialogState(() => obscureDuress = !obscureDuress),
                    ),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!, style: TextStyle(color: Colors.red.shade700)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final navigator = Navigator.of(context);
                final current = auth.sosSafeSet ? currentController.text : null;
                if (auth.sosSafeSet &&
                    !await auth.verifySosSafe(current ?? '')) {
                  setDialogState(
                    () => error = 'Current safe password is wrong.',
                  );
                  return;
                }
                final safeOk = await auth.setSosSafePassword(
                  safeController.text,
                  currentSafe: current,
                );
                if (!safeOk) {
                  setDialogState(
                    () => error = 'Safe password needs 4+ characters.',
                  );
                  return;
                }
                final duressOk = await auth.setSosDuressPassword(
                  duressController.text,
                  currentSafe: safeController.text,
                );
                if (!duressOk) {
                  setDialogState(
                    () => error = 'Duress password must be 4+ characters and differ from the safe password.',
                  );
                  return;
                }
                navigator.pop(true);
              },
              child: const Text('Save passwords'),
            ),
          ],
        ),
      ),
    );
    // Dispose only after the dialog's exit animation has finished building
    // the TextFields — disposing synchronously here crashes the app with
    // "TextEditingController was used after being disposed".
    Future.delayed(const Duration(milliseconds: 300), () {
      currentController.dispose();
      safeController.dispose();
      duressController.dispose();
    });
    if (saved == true && mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('SOS stop passwords saved.')),
      );
    }
  }

  Future<void> _resetApp() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset SHADOW?'),
        content: const Text(
          'This clears onboarding and takes you back to the welcome '
          'screens. Your saved data will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await AuthService.instance.disable();
    ref.read(authControllerProvider.notifier).refresh();
    await ref.read(sessionControllerProvider.notifier).resetOnboarding();
    if (!mounted) return;
    context.go('/onboarding');
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeControllerProvider);
    final isDark = themeMode == ThemeMode.dark;
    final auth = ref.watch(authControllerProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: const ShellAppBar(
        title: 'Settings',
        subtitle: 'Appearance, recordings and safety alerts',
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            const _SettingsSectionTitle('Appearance'),
            Card(
              child: SwitchListTile(
                value: isDark,
                onChanged: (value) => ref
                    .read(themeModeControllerProvider.notifier)
                    .setDark(value),
                secondary: const Icon(Icons.dark_mode_outlined),
                title: Text('Dark Mode', style: AppTypography.titleSmall),
                subtitle: Text(
                  'Use the dark colour theme',
                  style: AppTypography.bodySmall,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const _SettingsSectionTitle('Safety'),
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    value: _safetyAlerts,
                    onChanged: (value) {
                      setState(() => _safetyAlerts = value);
                      ref
                          .read(sessionServiceProvider)
                          .setSafetyAlertsEnabled(value);
                    },
                    secondary: const Icon(Icons.notifications_outlined),
                    title: Text(
                      'Safety Alerts',
                      style: AppTypography.titleSmall,
                    ),
                    subtitle: Text(
                      'Receive location-risk and route alerts',
                      style: AppTypography.bodySmall,
                    ),
                  ),
                  const Divider(height: 1),
                  SwitchListTile(
                    value: _autoStartTravelMode,
                    onChanged: (value) {
                      setState(() => _autoStartTravelMode = value);
                      ref
                          .read(sessionServiceProvider)
                          .setAutoStartTravelMode(value);
                    },
                    secondary: const Icon(Icons.trip_origin_outlined),
                    title: Text(
                      'Auto-start Traveling Mode',
                      style: AppTypography.titleSmall,
                    ),
                    subtitle: Text(
                      'Begin safety check-ins when a journey starts',
                      style: AppTypography.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const _SettingsSectionTitle('Security'),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: Icon(
                      auth.enabled
                          ? Icons.lock_rounded
                          : Icons.lock_open_outlined,
                    ),
                    title: Text('App lock', style: AppTypography.titleSmall),
                    subtitle: Text(
                      auth.enabled
                          ? 'PIN or password on${auth.biometricEnabled ? ' · fingerprint enabled' : ''}'
                          : 'Protect SHADOW with a PIN, password or fingerprint',
                      style: AppTypography.bodySmall,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(AppRoutes.lockSetup),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.password_outlined),
                    title: Text(
                      'SOS stop passwords',
                      style: AppTypography.titleSmall,
                    ),
                    subtitle: Text(
                      AuthService.instance.sosPasswordsSet
                          ? 'Safe + duress passwords set'
                          : 'Set a safe password and a secret duress password for SOS stop',
                      style: AppTypography.bodySmall,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _showSosPasswordsDialog,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const _SettingsSectionTitle('Recordings'),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.cloud_upload_outlined),
                    title: Text(
                      'Cloud backup',
                      style: AppTypography.titleSmall,
                    ),
                    subtitle: Text(
                      'Upload SOS audio/video and text guardians a private link',
                      style: AppTypography.bodySmall,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(AppRoutes.cloudBackup),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.cloud_queue_outlined),
                    title: Text(
                      'Cloud recordings',
                      style: AppTypography.titleSmall,
                    ),
                    subtitle: Text(
                      'View and delete recordings stored in cloud backup',
                      style: AppTypography.bodySmall,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(AppRoutes.cloudRecordings),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const _SettingsSectionTitle('About'),
            Card(
              child: Column(
                children: [
                  const ListTile(
                    leading: Icon(Icons.shield_rounded),
                    title: Text('SHADOW', style: AppTypography.titleSmall),
                    subtitle: Text(
                      'Version 1.0.0',
                      style: AppTypography.bodySmall,
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.cleaning_services_outlined),
                    title: Text('Reset App', style: AppTypography.titleSmall),
                    subtitle: Text(
                      'Clear data and go back to onboarding',
                      style: AppTypography.bodySmall,
                    ),
                    textColor: scheme.error,
                    onTap: _resetApp,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsSectionTitle extends StatelessWidget {
  final String title;

  const _SettingsSectionTitle(this.title);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(
        left: AppSpacing.xs,
        bottom: AppSpacing.xs,
      ),
      child: Text(
        title,
        style: AppTypography.labelMedium.copyWith(
          color: scheme.primary,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}
