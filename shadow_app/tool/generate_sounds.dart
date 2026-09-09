/// Generates the bundled fake-call audio assets (offline, synthesized).
///
/// Run once from the `shadow_app` directory:
///   dart run tool/generate_sounds.dart
///
/// Writes:
///   assets/sounds/ringtone.wav  — two-tone police siren, Indian hi-lo cadence
///                                 (loops)
///   assets/sounds/siren.wav     — rising/falling two-sweep police siren (loops)
library;

// ignore_for_file: avoid_relative_lib_imports

import 'dart:io';
import 'dart:math' as math;

import '../lib/features/sos/voiceprint/dsp/wave.dart';

const int sampleRate = 16000;

const String outDir = 'assets/sounds';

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

/// A motor-horn style tone: high fundamental plus odd/even harmonics for a
/// gritty "horn" timbre, fast attack, subtle 6 Hz warble, no clicks.
List<double> _horn(
  double freq, {
  required int millis,
  double amp = 0.5,
}) {
  final n = sampleRate * millis ~/ 1000;
  final out = List<double>.filled(n, 0);
  const attack = 12;
  const release = 10;
  for (var i = 0; i < n; i++) {
    final t = i / sampleRate;
    final phase = 2 * math.pi * freq * t;
    var v = 0.0;
    v += math.sin(phase);
    v += 0.42 * math.sin(2 * phase + 0.3);
    v += 0.20 * math.sin(3 * phase + 0.9);
    v += 0.09 * math.sin(4 * phase + 1.4);
    // Slow tremolo makes the horn breathe like a real electro-pneumatic unit.
    v *= 1 + 0.12 * math.sin(2 * math.pi * 6 * t);
    var env = 1.0;
    if (i < attack) env = i / attack;
    if (i > n - release) env = ((n - i) / release).clamp(0.0, 1.0);
    out[i] = v * amp * env;
  }
  return out;
}

/// The classic Indian police two-tone siren: alternating HIGH/LOW horn blasts
/// (like emergency vehicles use) — "ee-oo ee-oo" — that loops cleanly.
List<double> _twoToneSiren({
  int highHz = 1060,
  int lowHz = 700,
  int blastMs = 550,
  int gapMs = 180,
  int cycles = 4,
}) {
  final out = <double>[];
  for (var i = 0; i < cycles; i++) {
    out.addAll(_horn(highHz.toDouble(), millis: blastMs, amp: 0.5));
    out.addAll(_silence(gapMs));
    out.addAll(_horn(lowHz.toDouble(), millis: blastMs, amp: 0.5));
    out.addAll(_silence(gapMs));
  }
  return out;
}

void main() {
  Directory(outDir).createSync(recursive: true);

  // ---- Ringtone: two-tone Indian police siren (hi-lo, loops) ----
  final rings = _twoToneSiren();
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
