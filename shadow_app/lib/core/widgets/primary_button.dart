import 'package:flutter/material.dart';

import '../../../app/theme.dart';

enum PrimaryButtonVariant { filled, outlined, text }

/// Reusable primary action button used across all screens.
class PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final bool isFullWidth;
  final PrimaryButtonVariant variant;

  const PrimaryButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.loading = false,
    this.isFullWidth = true,
    this.variant = PrimaryButtonVariant.filled,
  });

  @override
  Widget build(BuildContext context) {
    final onPressed = loading ? null : this.onPressed;
    final child = loading
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          )
        : icon != null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 20),
                  const SizedBox(width: AppSpacing.xs),
                  Text(label),
                ],
              )
            : Text(label);

    final width = isFullWidth
        ? SizedBox(
            width: double.infinity,
            height: 52,
            child: _button(onPressed, child, context),
          )
        : SizedBox(
            height: 52,
            child: _button(onPressed, child, context),
          );

    return width;
  }

  Widget _button(VoidCallback? onPressed, Widget child, BuildContext context) {
    return switch (variant) {
      PrimaryButtonVariant.filled => FilledButton(
          onPressed: onPressed,
          child: child,
        ),
      PrimaryButtonVariant.outlined => OutlinedButton(
          onPressed: onPressed,
          child: child,
        ),
      PrimaryButtonVariant.text => Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.xs,
          ),
          child: TextButton(
            onPressed: onPressed,
            child: child,
          ),
        ),
    };
  }
}