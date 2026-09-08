import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_service.dart';

@immutable
class SessionState {
  final bool onboardingCompleted;

  const SessionState({required this.onboardingCompleted});

  SessionState copyWith({bool? onboardingCompleted}) => SessionState(
        onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      );
}

final sessionControllerProvider =
    NotifierProvider<SessionController, SessionState>(SessionController.new);

class SessionController extends Notifier<SessionState> {
  @override
  SessionState build() {
    final service = ref.watch(sessionServiceProvider);
    return SessionState(onboardingCompleted: service.onboardingCompleted);
  }

  Future<void> completeOnboarding() async {
    final service = ref.read(sessionServiceProvider);
    await service.setOnboardingCompleted();
    state = state.copyWith(onboardingCompleted: true);
  }

  Future<void> resetOnboarding() async {
    final service = ref.read(sessionServiceProvider);
    await service.clearOnboarding();
    state = state.copyWith(onboardingCompleted: false);
  }
}

final themeModeControllerProvider =
    NotifierProvider<ThemeModeController, ThemeMode>(ThemeModeController.new);

class ThemeModeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final service = ref.watch(sessionServiceProvider);
    return service.themeMode;
  }

  Future<void> setDark(bool dark) async {
    final service = ref.read(sessionServiceProvider);
    final mode = dark ? ThemeMode.dark : ThemeMode.light;
    await service.setThemeMode(mode);
    state = mode;
  }
}