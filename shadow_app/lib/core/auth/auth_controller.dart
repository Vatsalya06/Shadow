import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_service.dart';

@immutable
class AuthState {
  const AuthState({
    required this.enabled,
    required this.unlocked,
    required this.biometricEnabled,
    required this.lockType,
  });

  final bool enabled;
  final bool unlocked;
  final bool biometricEnabled;
  final String lockType;

  AuthState copyWith({
    bool? enabled,
    bool? unlocked,
    bool? biometricEnabled,
    String? lockType,
  }) =>
      AuthState(
        enabled: enabled ?? this.enabled,
        unlocked: unlocked ?? this.unlocked,
        biometricEnabled: biometricEnabled ?? this.biometricEnabled,
        lockType: lockType ?? this.lockType,
      );
}

final authControllerProvider =
    NotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends Notifier<AuthState> {
  AuthService get _service => AuthService.instance;

  @override
  AuthState build() => _snapshot();

  AuthState _snapshot() => AuthState(
        enabled: _service.enabled,
        unlocked: !_service.enabled,
        biometricEnabled: _service.biometricEnabled,
        lockType: _service.lockType,
      );

  void refresh() {
    state = _snapshot();
  }

  Future<bool> unlock(String secret) async {
    if (!state.enabled) return true;
    final ok = await _service.verify(secret);
    if (ok) state = state.copyWith(unlocked: true);
    return ok;
  }

  Future<bool> unlockWithBiometrics() async {
    if (!state.enabled || !state.biometricEnabled) return false;
    final ok = await _service.authenticateBiometric();
    if (ok) state = state.copyWith(unlocked: true);
    return ok;
  }

  Future<bool> enable({
    required String type,
    required String secret,
    bool biometric = false,
  }) async {
    final ok = await _service.setCredential(
      type: type,
      secret: secret,
      biometric: biometric,
    );
    if (ok) state = _snapshot().copyWith(unlocked: true);
    return ok;
  }

  Future<void> setBiometric(bool value) async {
    await _service.setBiometricEnabled(value);
    state = state.copyWith(biometricEnabled: value);
  }

  Future<void> disable() async {
    await _service.disable();
    state = state.copyWith(enabled: false, unlocked: true, biometricEnabled: false);
  }

  void lock() {
    if (state.enabled) state = state.copyWith(unlocked: false);
  }
}
