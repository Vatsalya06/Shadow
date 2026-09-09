import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../models/risk_level.dart';
import 'risk_badge.dart';

/// Card used to display safety alerts / notifications.
class AlertCard extends StatelessWidget {
  final String title;
  final String message;
  final RiskLevel severity;
  final String? timestamp;
  final List<Widget>? actions;
  final VoidCallback? onTap;

  const AlertCard({
    super.key,
    required this.title,
    required this.message,
    this.severity = RiskLevel.medium,
    this.timestamp,
    this.actions,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final variant = severity.color;
    final card = Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: variant),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(severity.icon, color: variant, size: 18),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            title,
                            style: AppTypography.titleSmall.copyWith(
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ),
                        RiskBadge(level: severity, showIcon: false),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      message,
                      style: AppTypography.bodyMedium.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (timestamp != null) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        timestamp!,
                        style: AppTypography.bodySmall.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (actions != null) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(spacing: AppSpacing.xs, children: actions!),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (onTap == null) return card;
    return InkWell(onTap: onTap, child: card);
  }
}