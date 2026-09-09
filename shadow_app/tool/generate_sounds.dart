/// Generates the bundled fake-call audio assets (offline, synthesized).
///
/// Run once from the `shadow_app` directory:
///   dart run tool/generate_sounds.dart
///
/// Writes:
///   assets/sounds/ringtone.wav  — repeating phone-ring cadence (loops)
///   assets/sounds/siren.wav     — rising/falling two-sweep police siren (loops)
library;

// ignore_for_file: avoid_relative_lib_imports

import 'dart:io';
import 'dart:math' as math;

import '../lib/features/sos/voiceprint/dsp/wave.dart';

const int sampleRate = 16000;

const String outDir = 'assets/sounds';

/// A single short tone with soft attack/release (no clicks).
List<double> _tone(
  double freq, {
  required int millis,
  double amp = 0.5,
  double attackMs = 12,
  double releaseMs = 60,
}) {
  final n = sampleRate * millis ~/ 1000;
  final out = List<double>.filled(n, 0);
  final attack = sampleRate * attackMs ~/ 1000;
  final release = sampleRate * releaseMs ~/ 1000;
  for (var i = 0; i < n; i++) {
    final t = i / sampleRate;
    final phase = 2 * math.pi * freq * t;
    var env = 1.0;
    if (i < attack) env = i / attack;
    if (i > n - release) env = ((n - i) / release).clamp(0.0, 1.0);
    out[i] = math.sin(phase) * amp * env;
  }
  return out;
}

/// Two simultaneous tones (like a classic handset ring: 440+480 Hz).
List<double> _dualTone(
  double f1,
  double f2, {
  required int millis,
  double amp = 0.4,
}) {
  final a = _tone(f1, millis: millis, amp: amp);
  final b = _tone(f2, millis: millis, amp: amp);
  return [for (var i = 0; i < a.length; i++) a[i] + b[i]];
}

List<double> _silence(int millis) =>
    List<double>.filled(sampleRate * millis ~/ 1000, 0);

/// A rising-then-falling sweep (the classic "waaa-waaa" police siren).
List<double> _sweep({
  required int millis,
  required double fLo,
  required double fHi,
  double amp = 0.55,
}) {
  final n = sampleRate * millis ~/ 1000;
  final out = List<double>.filled(n, 0);
  const attack = 120;
  const release = 120;
  for (var i = 0; i < n; i++) {
    final t = i / sampleRate;
    final progress = i / n; // 0..1
    // Accumulate phase so the sweep is continuous (no phase jumps).
    final cycles = (fLo + fHi) * millis / 2000.0; // integral approach × 2
    final phase = 2 * math.pi * cycles * progress * progress; // quadratic phase
    var env = 1.0;
    if (i < attack) env = i / attack;
    if (i > n - release) env = ((n - i) / release).clamp(0.0, 1.0);
    var s = math.sin(phase);
    // Slight vibrato makes it feel alive.
    s *= 1 + 0.08 * math.sin(2 * math.pi * 6 * t);
    out[i] = s * amp * env;
  }
  return out;
}

void main() {
  Directory(outDir).createSync(recursive: true);

  // ---- Ringtone: three classic ring cycles ----
  // One cadence = 4 dual-tone bursts (0.6s) + 0.4s gaps + 1.6s pause.
  final rings = <double>[];
  for (var cycle = 0; cycle < 3; cycle++) {
    for (var burst = 0; burst < 4; burst++) {
      rings.addAll(_dualTone(440, 480, millis: 600));
      if (burst < 3) rings.addAll(_silence(400));
    }
    rings.addAll(_silence(1600));
  }
  File('$outDir/ringtone.wav')
      .writeAsBytesSync(encodeWav(rings, sampleRate: sampleRate));
  stdout.writeln(
    'ringtone.wav: ${rings.length / sampleRate}s '
    '(${rings.length} samples)',
  );

  // ---- Siren: two sweep pairs, loops seamlessly ----
  final siren = <double>[];
  for (var pair = 0; pair < 2; pair++) {
    siren.addAll(_sweep(millis: 1100, fLo: 620, fHi: 1180));
    siren.addAll(_sweep(millis: 1100, fLo: 1180, fHi: 620));
  }
  File('$outDir/siren.wav')
      .writeAsBytesSync(encodeWav(siren, sampleRate: sampleRate));
  stdout.writeln(
    'siren.wav: ${siren.length / sampleRate}s '
    '(${siren.length} samples)',
  );
}
