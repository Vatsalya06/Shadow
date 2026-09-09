import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/risk_level.dart';

/// Current safety level shown on the Home screen.
///
/// This is a placeholder that the verification engine / journey module
/// will drive. For now it starts in the SAFE state.
final currentSafetyLevelProvider = Provider<RiskLevel>((ref) {
  return RiskLevel.safe;
});