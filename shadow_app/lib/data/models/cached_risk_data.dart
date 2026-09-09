class CachedRiskData {
  final int? id;
  final double latitude;
  final double longitude;
  final double? riskScore;
  final String? riskLevel;
  final String? extraData;
  final DateTime cachedAt;

  CachedRiskData({
    this.id,
    required this.latitude,
    required this.longitude,
    this.riskScore,
    this.riskLevel,
    this.extraData,
    String? cachedAt,
  }) : cachedAt = cachedAt != null
            ? DateTime.parse(cachedAt)
            : DateTime.now();

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'latitude': latitude,
      'longitude': longitude,
      'risk_score': riskScore,
      'risk_level': riskLevel,
      'extra_data': extraData,
      'cached_at': cachedAt.toIso8601String(),
    };
  }

  factory CachedRiskData.fromMap(Map<String, dynamic> map) {
    return CachedRiskData(
      id: map['id'] as int?,
      latitude: (map['latitude'] as num).toDouble(),
      longitude: (map['longitude'] as num).toDouble(),
      riskScore: (map['risk_score'] as num?)?.toDouble(),
      riskLevel: map['risk_level'] as String?,
      extraData: map['extra_data'] as String?,
      cachedAt: map['cached_at'] as String,
    );
  }

  CachedRiskData copyWith({
    int? id,
    double? latitude,
    double? longitude,
    double? riskScore,
    String? riskLevel,
    String? extraData,
    DateTime? cachedAt,
  }) {
    return CachedRiskData(
      id: id ?? this.id,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      riskScore: riskScore ?? this.riskScore,
      riskLevel: riskLevel ?? this.riskLevel,
      extraData: extraData ?? this.extraData,
      cachedAt: (cachedAt ?? this.cachedAt).toIso8601String(),
    );
  }
}
