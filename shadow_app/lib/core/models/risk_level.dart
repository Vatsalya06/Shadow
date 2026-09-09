import 'package:flutter/material.dart';

import '../../app/theme.dart';

enum RiskLevel {
  safe,
  low,
  medium,
  high,
  critical;

  String get label => switch (this) {
        RiskLevel.safe => 'SAFE',
        RiskLevel.low => 'LOW',
        RiskLevel.medium => 'MEDIUM',
        RiskLevel.high => 'HIGH',
        RiskLevel.critical => 'CRITICAL',
      };

  Color get color => switch (this) {
        RiskLevel.safe => AppColors.riskSafe,
        RiskLevel.low => AppColors.riskLow,
        RiskLevel.medium => AppColors.riskMedium,
        RiskLevel.high => AppColors.riskHigh,
        RiskLevel.critical => AppColors.riskCritical,
      };

  IconData get icon => switch (this) {
        RiskLevel.safe => Icons.check_circle,
        RiskLevel.low => Icons.info_outline,
        RiskLevel.medium => Icons.warning_amber_rounded,
        RiskLevel.high => Icons.warning_rounded,
        RiskLevel.critical => Icons.dangerous,
      };
}