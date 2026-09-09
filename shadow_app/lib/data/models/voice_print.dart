class VoicePrint {
  const VoicePrint({
    this.id,
    required this.safeWord,
    required this.wavPath,
    required this.fingerprintJson,
    required this.createdAt,
  });

  final int? id;
  final String safeWord;
  final String wavPath;
  final String fingerprintJson;
  final DateTime createdAt;

  VoicePrint copyWith({int? id}) => VoicePrint(
        id: id ?? this.id,
        safeWord: safeWord,
        wavPath: wavPath,
        fingerprintJson: fingerprintJson,
        createdAt: createdAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'safe_word': safeWord,
        'wav_path': wavPath,
        'fingerprint_json': fingerprintJson,
        'created_at': createdAt.toIso8601String(),
      };

  factory VoicePrint.fromMap(Map<String, dynamic> map) => VoicePrint(
        id: map['id'] as int?,
        safeWord: map['safe_word'] as String,
        wavPath: map['wav_path'] as String,
        fingerprintJson: map['fingerprint_json'] as String,
        createdAt: DateTime.parse(map['created_at'] as String),
      );
}