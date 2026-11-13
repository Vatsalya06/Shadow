import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// Page scaffold with the SHADOW gradient background, safe area and
/// consistent page padding. Use this instead of a bare [Scaffold] so every
/// screen shares the same visual language.
class ShadowScaffold extends StatelessWidget {
  const ShadowScaffold({
    super.key,
    required this.body,
    this.appBar,
    this.floatingActionButton,
    this.bottomNavigationBar,
    this.padding = const EdgeInsets.all(AppSpacing.md),
    this.safeArea = true,
    this.resizeToAvoidBottomInset = true,
  });

  final Widget body;
  final PreferredSizeWidget? appBar;
  final Widget? floatingActionButton;
  final Widget? bottomNavigationBar;
  final EdgeInsetsGeometry padding;
  final bool safeArea;
  final bool resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final content = Padding(padding: padding, child: body);

    return Scaffold(
      appBar: appBar,
      floatingActionButton: floatingActionButton,
      bottomNavigationBar: bottomNavigationBar,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      backgroundColor: Colors.transparent,
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: AppGradients.page(brightness)),
        child: safeArea ? SafeArea(child: content) : content,
      ),
    );
  }
}
