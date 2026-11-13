import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme.dart';

/// Consistent app bar used across SHADOW screens.
///
/// The leading control always works: it pops when there is a page to pop,
/// otherwise it returns to the home screen. This keeps every feature
/// reachable from Home without dead ends.
class ShellAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget>? actions;
  final bool centerTitle;
  final bool showBackButton;
  final PreferredSizeWidget? bottom;

  const ShellAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.actions,
    this.centerTitle = false,
    this.showBackButton = true,
    this.bottom,
  });

  static const String homeRoute = '/home';

  @override
  Size get preferredSize {
    final height = kToolbarHeight + (subtitle == null ? 0 : 18);
    return Size.fromHeight(height + (bottom?.preferredSize.height ?? 0));
  }

  void _handleLeading(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null && router.canPop()) {
      router.pop();
      return;
    }
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    router?.go(homeRoute);
  }

  IconData _leadingIcon(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null && router.canPop()) return Icons.arrow_back_rounded;
    if (Navigator.of(context).canPop()) return Icons.arrow_back_rounded;
    return Icons.home_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final resolvedLeading = leading ??
        (showBackButton
            ? IconButton(
                tooltip: 'Back',
                onPressed: () => _handleLeading(context),
                icon: Icon(_leadingIcon(context)),
              )
            : null);

    return AppBar(
      leading: resolvedLeading,
      title: subtitle == null
          ? Text(title)
          : Column(
              crossAxisAlignment:
                  centerTitle ? CrossAxisAlignment.center : CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title),
                const SizedBox(height: 1),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.bodySmall.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
      toolbarHeight: subtitle == null ? kToolbarHeight : kToolbarHeight + 18,
      actions: actions,
      centerTitle: centerTitle,
      bottom: bottom,
      shape: Border(
        bottom: BorderSide(color: scheme.outline.withValues(alpha: 0.6)),
      ),
    );
  }
}
