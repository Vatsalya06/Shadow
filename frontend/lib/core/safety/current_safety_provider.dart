import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/risk_level.dart';

/// Current safety level shown on the Home screen.
///
/// This is a placeholder that the verification engine / journey module
/// will drive. For now it starts in the SAFE state.
final currentSafetyLevelProvider = Provider<RiskLevel>((ref) {
  return RiskLevel.safe;
});

/// Whether the user currently has Traveling Mode enabled.
/// Placeholder until the journey/safety-check-in module is integrated.
final travelingModeProvider =
    NotifierProvider<TravelingModeController, bool>(TravelingModeController.new);

class TravelingModeController extends Notifier<bool> {
  @override
  bool build() => false;

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
  }
}