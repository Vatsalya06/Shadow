import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../core/session/session_service.dart';
import '../../core/widgets/shell_app_bar.dart';
import '../settings/settings_screen.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  static const route = '/profile';

  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  late final TextEditingController _nameController;
  String _initialName = '';

  @override
  void initState() {
    super.initState();
    _initialName = ref.read(sessionServiceProvider).displayName;
    _nameController = TextEditingController(text: _initialName);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _saveName() async {
    final name = _nameController.text.trim();
    if (name == _initialName) return;
    await ref.read(sessionServiceProvider).setDisplayName(name);
    _initialName = name;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Profile updated')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final displayName = ref.watch(sessionServiceProvider).displayName;
    final scheme = Theme.of(context).colorScheme;
    final initials = displayName.isNotEmpty
        ? displayName.trim().characters.first.toUpperCase()
        : '?';

    return Scaffold(
      appBar: const ShellAppBar(
        title: 'Profile',
        subtitle: 'Your account, contacts and safety tools',
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            const SizedBox(height: AppSpacing.sm),
            Center(
              child: CircleAvatar(
                radius: 44,
                backgroundColor: scheme.primaryContainer,
                child: Text(
                  initials,
                  style: AppTypography.displaySmall.copyWith(
                    color: scheme.primary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _nameController,
              textAlign: TextAlign.center,
              decoration: const InputDecoration(
                hintText: 'Your name',
                prefixIcon: Icon(Icons.person_outline),
              ),
              onSubmitted: (_) => _saveName(),
            ),
            const SizedBox(height: AppSpacing.xs),
            Center(
              child: TextButton(
                onPressed: _saveName,
                child: const Text('Save'),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.emergency_share_outlined),
                    title: Text(
                      'Emergency Contacts',
                      style: AppTypography.titleSmall,
                    ),
                    subtitle: Text(
                      'Add trusted guardians',
                      style: AppTypography.bodySmall,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(AppRoutes.guardians),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.settings_outlined),
                    title: Text('Settings', style: AppTypography.titleSmall),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(SettingsScreen.route),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            const _SectionTitle('Safety Tools'),
            const SizedBox(height: AppSpacing.sm),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.record_voice_over),
                    title: Text('Voice SOS', style: AppTypography.titleSmall),
                    subtitle: Text(
                      'Say "help me" or "sos" to trigger an alarm',
                      style: AppTypography.bodySmall,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(AppRoutes.voiceSos),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.phone_in_talk),
                    title: Text('Fake Call', style: AppTypography.titleSmall),
                    subtitle: Text(
                      'Trigger a simulated incoming call to escape',
                      style: AppTypography.bodySmall,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(AppRoutes.fakeCall),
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

class _SectionTitle extends StatelessWidget {
  final String title;

  const _SectionTitle(this.title);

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