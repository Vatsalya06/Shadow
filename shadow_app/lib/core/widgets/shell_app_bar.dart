import 'package:flutter/material.dart';

import '../../../app/theme.dart';

/// Consistent app bar used across SHADOW screens.
class ShellAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final Widget? leading;
  final List<Widget>? actions;
  final bool centerTitle;
  final bool showBackButton;

  const ShellAppBar({
    super.key,
    required this.title,
    this.leading,
    this.actions,
    this.centerTitle = true,
    this.showBackButton = true,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      leading: showBackButton && leading == null
          ? BackButtonIcon()
          : leading,
      title: Text(title),
      actions: actions,
      centerTitle: centerTitle,
      shape: const Border(
        bottom: BorderSide(color: AppColors.outlineLight, width: 0.5),
      ),
    );
  }
}