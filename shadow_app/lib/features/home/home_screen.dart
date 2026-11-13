import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../core/models/risk_level.dart';
import '../../core/safety/current_safety_provider.dart';
import '../../core/widgets/alert_card.dart';
import '../../core/widgets/primary_button.dart';
import '../../core/widgets/risk_badge.dart';
import '../../core/widgets/shell_app_bar.dart';
import '../map/map_screen.dart';
import '../safety/safety_service.dart';

class HomeScreen extends ConsumerWidget {
  static const route = '/home';

  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final safetyLevel = ref.watch(currentSafetyLevelProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: const ShellAppBar(title: 'SHADOW', showBackButton: false),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: SafetyService.instance,
          builder: (context, _) {
            return ListView(
              padding: const EdgeInsets.all(AppSpacing.md),
              children: [
                _SectionTitle(
                  title: 'Current Safety State',
                  trailing: RiskBadge(level: safetyLevel),
                ),
                const SizedBox(height: AppSpacing.sm),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: Row(
                      children: [
                        Icon(
                          Icons.shield_rounded,
                          size: 40,
                          color: safetyLevel.color,
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Verification active',
                                style: AppTypography.titleSmall,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'SHADOW is monitoring your journey and '
                                'checking for unusual activity.',
                                style: AppTypography.bodySmall.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                _SectionTitle(
                  title: 'Quick Actions',
                  trailing:
                      SafetyService.instance.phase == CheckinPhase.idle ||
                          !SafetyService.instance.travelingMode
                      ? null
                      : Text(
                          'Check-in active',
                          style: AppTypography.bodySmall,
                        ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: _QuickActionCard(
                        icon: Icons.map_outlined,
                        label: 'Safe Route',
                        onTap: () => context.go(MapScreen.route),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: _QuickActionCard(
                        icon: Icons.sos,
                        label: 'SOS',
                        color: AppColors.riskCritical,
                        onTap: () => context.go(AppRoutes.sos),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: _QuickActionCard(
                        icon: Icons.travel_explore,
                        label: 'Safety Check-in',
                        onTap: () => context.push(AppRoutes.checkin),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: _QuickActionCard(
                        icon: Icons.record_voice_over,
                        label: 'Voice SOS',
                        onTap: () => context.push(AppRoutes.voiceSos),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.lg),
                Card(
                  child: SwitchListTile(
                    value: SafetyService.instance.travelingMode,
                    onChanged: (value) {
                      final service = SafetyService.instance;
                      if (value) {
                        service.startTravelingMode();
                      } else {
                        service.stopTravelingMode();
                      }
                    },
                    secondary: const Icon(Icons.directions_walk),
                    title: Text(
                      'Traveling Mode',
                      style: AppTypography.titleSmall,
                    ),
                    subtitle: Text(
                      'Start periodic safety check-ins for this journey.',
                      style: AppTypography.bodySmall.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                const _SectionTitle(title: 'Recent Alerts'),
                const SizedBox(height: AppSpacing.sm),
                _NoAlertsCard(),
                const SizedBox(height: AppSpacing.md),
                PrimaryButton(
                  label: 'Plan a Safe Route',
                  icon: Icons.route_outlined,
                  onPressed: () => context.go(MapScreen.route),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const _SectionTitle({required this.title, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(title, style: AppTypography.titleMedium),
        ?trailing,
      ],
    );
  }
}

class _QuickActionCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;

  const _QuickActionCard({
    required this.icon,
    required this.label,
    this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = color ?? scheme.primary;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: AppSpacing.lg,
            horizontal: AppSpacing.md,
          ),
          child: Column(
            children: [
              Icon(icon, size: 32, color: accent),
              const SizedBox(height: AppSpacing.xs),
              Text(label, style: AppTypography.titleSmall),
            ],
          ),
        ),
      ),
    );
  }
}

class _NoAlertsCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return AlertCard(
      severity: RiskLevel.safe,
      title: 'All clear',
      message: 'No active alerts. New safety alerts will appear here.',
      timestamp: 'Updated just now',
    );
  }
}