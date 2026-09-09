import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../models/risk_level.dart';

/// Coloured pill that communicates a safety/risk level.
///
/// Usage:
/// ```dart
/// RiskBadge(level: RiskLevel.high)
/// ```
class RiskBadge extends StatelessWidget {
  final RiskLevel level;
  final bool showIcon;
  final double? fontSize;

  const RiskBadge({
    super.key,
    required this.level,
    this.showIcon = true,
    this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    final background = level.color.withValues(alpha: 0.14);
    final foreground = level.color;
    final size = fontSize ?? 12;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xxs + 2,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showIcon) ...[
            Icon(level.icon, color: foreground, size: size + 2),
            const SizedBox(width: AppSpacing.xxs),
          ],
          Text(
            level.label,
            style: TextStyle(
              color: foreground,
              fontSize: size,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}