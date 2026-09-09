/// Generates the bundled fake-call audio assets (offline, synthesized).
///
/// Run once from the `shadow_app` directory:
///   dart run tool/generate_sounds.dart
///
/// Writes:
///   assets/sounds/ringtone.wav  — a normal phone ringtone (soft two-note
///                                 "ring" chime that loops cleanly)
library;

// ignore_for_file: avoid_relative_lib_imports

import 'dart:io';
import 'dart:math' as math;

import '../lib/features/sos/voiceprint/dsp/wave.dart';

const int sampleRate = 16000;

const String outDir = 'assets/sounds';

List<double> _silence(int millis) =>
    List<double>.filled(sampleRate * millis ~/ 1000, 0);

/// A short bell-like chime with a couple of soft harmonics and an
/// exponential decay, so a pair sounds like a phone "ring-ring".
List<double> _ringBell({double freq = 784, int millis = 200, double amp = 0.7}) {
  final n = sampleRate * millis ~/ 1000;
  final out = List<double>.filled(n, 0);
  for (var i = 0; i < n; i++) {
    final t = i / sampleRate;
    final decay = math.exp(-t * 8.0);
    var v = math.sin(2 * math.pi * freq * t);
    v += 0.45 * math.sin(2 * math.pi * 2 * freq * t);
    v += 0.12 * math.sin(2 * math.pi * 3 * freq * t + 0.4);
    v *= decay;
    v = v / (1 + v.abs()); // gentle soft-clip keeps transients click-free
    out[i] = v * amp;
  }
  return out;
}

/// A normal, recognizable phone ringtone: "ring … ring" [pause]
/// "ring … ring" [pause] — loops seamlessly.
List<double> _ringTone() {
  final out = <double>[];
  for (var pair = 0; pair < 3; pair++) {
    out.addAll(_ringBell(freq: 784));
    out.addAll(_silence(160));
    out.addAll(_ringBell(freq: 988));
    out.addAll(_silence(pair < 2 ? 760 : 0));
  }
  return out;
}

void main() {
  Directory(outDir).createSync(recursive: true);

  // ---- Ringtone: normal two-note phone ringtone (loops) ----
  final rings = _ringTone();
  File('$outDir/ringtone.wav')
      .writeAsBytesSync(encodeWav(rings, sampleRate: sampleRate));
  stdout.writeln(
    'ringtone.wav: ${rings.length / sampleRate}s '
    '(${rings.length} samples)',
  );
}