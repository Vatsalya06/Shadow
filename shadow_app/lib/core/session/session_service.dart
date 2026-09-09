import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Thin wrapper around [SharedPreferences].
///
/// All persistence keys live here so screens never touch
/// SharedPreferences directly. Override the provider in `main()`.
final sessionServiceProvider = Provider<SessionService>((ref) {
  throw UnimplementedError(
    'sessionServiceProvider must be overridden in main()',
  );
});

class SessionService {
  static const _kOnboardingCompleted = 'onboarding_completed';
  static const _kDisplayName = 'display_name';
  static const _kThemeMode = 'theme_mode';
  static const _kSafetyAlertsEnabled = 'safety_alerts_enabled';
  static const _kAutoStartTravelMode = 'auto_start_travel_mode';

  final SharedPreferences _prefs;

  SessionService(this._prefs);

  bool get onboardingCompleted =>
      _prefs.getBool(_kOnboardingCompleted) ?? false;

  Future<void> setOnboardingCompleted() =>
      _prefs.setBool(_kOnboardingCompleted, true);

  Future<void> clearOnboarding() => _prefs.remove(_kOnboardingCompleted);

  String get displayName => _prefs.getString(_kDisplayName) ?? '';

  Future<void> setDisplayName(String value) =>
      _prefs.setString(_kDisplayName, value);

  ThemeMode get themeMode {
    final value = _prefs.getString(_kThemeMode);
    return value == 'dark' ? ThemeMode.dark : ThemeMode.light;
  }

  Future<void> setThemeMode(ThemeMode mode) => _prefs.setString(
        _kThemeMode,
        mode == ThemeMode.dark ? 'dark' : 'light',
      );

  bool get safetyAlertsEnabled =>
      _prefs.getBool(_kSafetyAlertsEnabled) ?? true;

  Future<void> setSafetyAlertsEnabled(bool value) =>
      _prefs.setBool(_kSafetyAlertsEnabled, value);

  bool get autoStartTravelMode =>
      _prefs.getBool(_kAutoStartTravelMode) ?? false;

  Future<void> setAutoStartTravelMode(bool value) =>
      _prefs.setBool(_kAutoStartTravelMode, value);
}