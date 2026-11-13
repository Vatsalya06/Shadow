import 'package:flutter/material.dart';

import '../../app/theme.dart';

enum InfoBannerTone { neutral, info, success, warning, error }

/// Rounded message block used for hints, errors, permissions and safeguards.
class InfoBanner extends StatelessWidget {
  const InfoBanner({
    super.key,
    required this.message,
    this.title,
    this.tone = InfoBannerTone.info,
    this.icon,
    this.action,
  });

  final String message;
  final String? title;
  final InfoBannerTone tone;
  final IconData? icon;
  final Widget? action;

  Color _color(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return switch (tone) {
      InfoBannerTone.neutral => scheme.onSurfaceVariant,
      InfoBannerTone.info => AppColors.info,
      InfoBannerTone.success => AppColors.success,
      InfoBannerTone.warning => AppColors.warning,
      InfoBannerTone.error => scheme.error,
    };
  }

  IconData get _icon {
    if (icon != null) return icon!;
    return switch (tone) {
      InfoBannerTone.neutral => Icons.info_outline_rounded,
      InfoBannerTone.info => Icons.info_outline_rounded,
      InfoBannerTone.success => Icons.check_circle_outline_rounded,
      InfoBannerTone.warning => Icons.warning_amber_rounded,
      InfoBannerTone.error => Icons.error_outline_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final color = _color(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_icon, color: color, size: 20),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null) ...[
                  Text(
                    title!,
                    style: AppTypography.titleSmall.copyWith(color: color),
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  message,
                  style: AppTypography.bodySmall.copyWith(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                if (action != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  action!,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
