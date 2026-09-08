import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../core/widgets/shell_app_bar.dart';
import '../../core/widgets/sos_button.dart';

/// SOS screen.
///
/// Vatsalya's SOS module (auto recording, emergency location sharing,
/// guardian alerts, SQLite logging) will be wired into the
/// [SOSButton.onPressed] / [onLongPress] callbacks on this screen.
class SOSScreen extends StatelessWidget {
  static const route = '/sos';

  const SOSScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: const ShellAppBar(title: 'SOS', showBackButton: false),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            children: [
              const SizedBox(height: AppSpacing.lg),
              const SOSButton(
                onPressed: _demoTrigger,
                onLongPress: _demoTrigger,
              ),
              const SizedBox(height: AppSpacing.xl),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppColors.riskSafe,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text('SOS ready', style: AppTypography.titleSmall),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Press SOS to trigger the emergency workflow.\n'
                'Hold it to activate hands-free SOS.',
                textAlign: TextAlign.center,
                style: AppTypography.bodySmall.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'On trigger, SHADOW will',
                        style: AppTypography.titleSmall,
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      const _SOSFeatureRow(icon: Icons.fiber_manual_record, text: 'Start automatic audio/video recording'),
                      const _SOSFeatureRow(icon: Icons.share_location, text: 'Share your live location with guardians'),
                      const _SOSFeatureRow(icon: Icons.swap_calls, text: 'Start the fake-call escape'),
                      const _SOSFeatureRow(icon: Icons.storage, text: 'Log everything to the on-device SQLite store'),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static void _demoTrigger() {}
}

class _SOSFeatureRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _SOSFeatureRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Row(
        children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(text, style: AppTypography.bodyMedium),
          ),
        ],
      ),
    );
  }
}