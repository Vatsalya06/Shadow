import 'package:audioplayers/audioplayers.dart';

/// Plays the bundled fake-call audio. Abstracted so widgets/schedulers can be
/// unit-tested without a real audio backend.
abstract class SoundPlayer {
  Future<void> playRingtone();
  Future<void> stopAll();

  static SoundPlayer get instance => _instance;
  static SoundPlayer _instance = AudioplayersSoundPlayer();

  /// Test seam: swap the production backend for a recording fake.
  static void debugSetInstance(SoundPlayer player) => _instance = player;
}

/// Production backend built on the `audioplayers` plugin.
class AudioplayersSoundPlayer implements SoundPlayer {
  AudioplayersSoundPlayer() {
    _ringPlayer.setReleaseMode(ReleaseMode.loop);
  }

  final AudioPlayer _ringPlayer = AudioPlayer();

  @override
  Future<void> playRingtone() async {
    await stopAll();
    await _ringPlayer.play(
      AssetSource('sounds/ringtone.wav'),
      mode: PlayerMode.lowLatency,
    );
  }

  @override
  Future<void> stopAll() async {
    await _ringPlayer.stop();
  }
}
