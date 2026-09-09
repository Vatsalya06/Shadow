import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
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
    await ref.read(sessionControllerProvider.notifier).resetOnboarding();
    if (!mounted) return;
    context.go('/onboarding');
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeControllerProvider);
    final isDark = themeMode == ThemeMode.dark;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: ShellAppBar(
        title: 'Settings',
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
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
            const _SettingsSectionTitle('About'),
            Card(
              child: Column(
                children: [
                  const ListTile(
                    leading: Icon(Icons.shield_rounded),
                    title: Text('SHADOW', style: AppTypography.titleSmall),
                    subtitle: Text('Version 1.0.0', style: AppTypography.bodySmall),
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