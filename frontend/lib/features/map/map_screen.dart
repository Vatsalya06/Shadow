import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../core/widgets/shell_app_bar.dart';

/// Map placeholder.
///
/// Person 3's mapping module (OpenStreetMap routing, offline heatmaps,
/// police-station discovery, route deviation) will be integrated into
/// this screen. Do not rewrite the map logic here.
class MapScreen extends StatelessWidget {
  static const route = '/map';

  const MapScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: const ShellAppBar(title: 'Safe Map', showBackButton: false),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    border: Border.all(color: scheme.outlineVariant),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.map_outlined,
                        size: 64,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text('Map Module', style: AppTypography.titleMedium),
                      const SizedBox(height: AppSpacing.xs),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xl,
                        ),
                        child: Text(
                          'OpenStreetMap routes, offline safety heatmaps and '
                          'route-deviation monitoring will appear here once the '
                          'mapping module is integrated.',
                          textAlign: TextAlign.center,
                          style: AppTypography.bodySmall.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              _MapFeatureCard(
                icon: Icons.route_outlined,
                title: 'Plan Safe Route',
                subtitle: 'AI-assisted route with risk estimation',
                enabled: false,
              ),
              const SizedBox(height: AppSpacing.sm),
              _MapFeatureCard(
                icon: Icons.local_police_outlined,
                title: 'Nearby Police Stations',
                subtitle: 'Quick access to the nearest help points',
                enabled: false,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MapFeatureCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;

  const _MapFeatureCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final opacity = enabled ? 1.0 : 0.55;
    return Card(
      child: Opacity(
        opacity: opacity,
        child: ListTile(
          leading: Icon(icon, color: scheme.primary),
          title: Text(title, style: AppTypography.titleSmall),
          subtitle: Text(subtitle, style: AppTypography.bodySmall),
          trailing: enabled
              ? const Icon(Icons.chevron_right)
              : Icon(
                  Icons.lock_outline,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
        ),
      ),
    );
  }
}