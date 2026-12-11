import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/session/session_controller.dart';
import '../../core/widgets/primary_button.dart';
import '../home/home_screen.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  static const route = '/onboarding';

  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _Page {
  final IconData icon;
  final String title;
  final String description;

  const _Page({
    required this.icon,
    required this.title,
    required this.description,
  });
}

const _pages = [
  _Page(
    icon: Icons.travel_explore,
    title: 'Journey verified, step by step',
    description:
        'SHADOW watches your route and builds evidence before ever raising an '
        'alarm - reducing false alerts while staying ready for real danger.',
  ),
  _Page(
    icon: Icons.sensors,
    title: 'Location-aware protection',
    description:
        'Continuous location, motion and interaction monitoring power safer-route '
        'suggestions, risk alerts and offline safety heatmaps.',
  ),
  _Page(
    icon: Icons.sos,
    title: 'One-touch SOS',
    description:
        'Voice-activated SOS, automatic recording, live location sharing and a '
        'fake-call escape are always one tap away.',
  ),
];

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _pageController = PageController();
  int _pageIndex = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  bool get _isLastPage => _pageIndex == _pages.length - 1;

  Future<void> _finish() async {
    await ref.read(sessionControllerProvider.notifier).completeOnboarding();
    if (!mounted) return;
    final auth = ref.read(authControllerProvider);
    context.go(auth.enabled ? HomeScreen.route : AppRoutes.lockSetup);
  }

  void _next() {
    _pageController.nextPage(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          if (!_isLastPage)
            TextButton(
              onPressed: _finish,
              child: const Text('Skip'),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _pages.length,
                onPageChanged: (index) => setState(() => _pageIndex = index),
                itemBuilder: (context, index) {
                  final page = _pages[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xl,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 120,
                          height: 120,
                          decoration: BoxDecoration(
                            color: scheme.primaryContainer,
                            borderRadius: BorderRadius.circular(AppRadius.xl),
                          ),
                          child: Icon(
                            page.icon,
                            size: 56,
                            color: scheme.primary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xl),
                        Text(
                          page.title,
                          textAlign: TextAlign.center,
                          style: AppTypography.headlineMedium,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          page.description,
                          textAlign: TextAlign.center,
                          style: AppTypography.bodyLarge.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _pages.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    margin: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xxs,
                    ),
                    width: i == _pageIndex ? 24 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i == _pageIndex
                          ? scheme.primary
                          : scheme.outlineVariant,
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: PrimaryButton(
                label: _isLastPage ? 'Get Started' : 'Next',
                icon: _isLastPage ? Icons.arrow_forward : null,
                onPressed: _isLastPage ? _finish : _next,
              ),
            ),
          ],
        ),
      ),
    );
  }
}