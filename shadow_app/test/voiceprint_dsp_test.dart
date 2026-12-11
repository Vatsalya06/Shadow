import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shadow_safety/features/sos/voiceprint/dsp/dtw.dart';
import 'package:shadow_safety/features/sos/voiceprint/dsp/fft.dart';
import 'package:shadow_safety/features/sos/voiceprint/dsp/mfcc.dart';
import 'package:shadow_safety/features/sos/voiceprint/dsp/wave.dart';
import 'package:shadow_safety/features/sos/voiceprint/voice_input.dart';

// Pure-Dart DSP used by Voice SOS. These stay offline and dependency-free.
void main() {
  group('FFT', () {
    test('nextPow2', () {
      expect(Fft.nextPow2(1), 1);
      expect(Fft.nextPow2(400), 512);
      expect(Fft.nextPow2(512), 512);
      expect(Fft.nextPow2(700), 1024);
    });

    test('a pure sine has one dominant spectral peak', () {
      const sr = 16000;
      const f = 1000.0;
      final samples = List<double>.generate(
        512,
        (i) => 0.5 * math.sin(2 * math.pi * f * i / sr),
      );
      final spec = Fft.powerSpectrum(samples);
      final expectedBin = (f * 512 / sr).round();
      final peak = spec.indexOf(spec.reduce(math.max));
      expect(peak, expectedBin);
      // Peak is clearly dominant.
      var restSum = 0.0;
      for (var i = 0; i < spec.length; i++) {
        if (i != peak) restSum += spec[i];
      }
      expect(spec[peak] / (restSum + 1e-12), greaterThan(20));
    });
  });

  group('MFCC', () {
    test('produces one vector per frame with the configured width', () {
      const sr = 16000;
      final samples = List<double>.generate(sr ~/ 2, (i) {
        return 0.3 * math.sin(2 * math.pi * 440 * i / sr);
      }, growable: true);
      final mfcc = MfccExtractor();
      final frames = mfcc.extract(samples);
      expect(frames, isNotEmpty);
      // numCoeffs(13) minus the dropped 0th coefficient.
      expect(frames.first.length, 12);
      expect(frames.length, greaterThan(20));
    });

    test('is deterministic for identical audio', () {
      final samples = _phrase(0);
      final mfcc = MfccExtractor();
      expect(mfcc.extract(samples), mfcc.extract(samples));
    });
  });

  group('DTW', () {
    test('identical phrases score near zero', () {
      final mfcc = MfccExtractor();
      final a = mfcc.extract(_phrase(0));
      final b = mfcc.extract(_phrase(0));
      final d = Dtw.distance(a, b);
      expect(d, lessThan(0.5));
      // ignore: avoid_print
      print('[dsp] same-phrase distance = ${d.toStringAsFixed(2)}');
    });

    test('time-warped version of the same phrase stays close', () {
      final mfcc = MfccExtractor();
      final a = mfcc.extract(_phrase(0));
      final warp = mfcc.extract(_resample(_phrase(0), 0.9)); // 10% slower
      final d = Dtw.distance(a, warp);
      // ignore: avoid_print
      print('[dsp] warped-same distance = ${d.toStringAsFixed(2)}');
      expect(d, lessThan(1.5));
    });

    test('a different phrase scores clearly higher', () {
      final mfcc = MfccExtractor();
      final a = mfcc.extract(_phrase(0));
      final b = mfcc.extract(_phrase(777));
      final diff = Dtw.distance(a, b);
      final same = Dtw.distance(a, mfcc.extract(_phrase(0)));
      // ignore: avoid_print
      print('[dsp] different-phrase distance = ${diff.toStringAsFixed(2)}');
      expect(diff, greaterThan(same * 5));
      expect(diff, greaterThan(1.0));
    });
  });

  group('WAV codec', () {
    test('encode -> decode round trip restores samples', () {
      final raw = _phrase(0).sublist(0, 3200);
      // Normalize into the 16-bit range like a real captured clip.
      var peak = 0.0;
      for (final s in raw) {
        final a = s.abs();
        if (a > peak) peak = a;
      }
      final samples = raw.map((s) => s / peak * 0.9).toList();
      final bytes = encodeWav(samples);
      final decoded = decodeWavSamples(bytes);
      expect(decoded.length, samples.length);
      for (var i = 0; i < samples.length; i++) {
        expect(decoded[i], closeTo(samples[i], 1 / 20000));
      }
    });
  });

  group('VoiceActivityDetector', () {
    test('emits a single utterance between silence gaps', () {
      const sr = 16000;
      final vad = VoiceActivityDetector(sampleRate: sr);
      final captures = <VoiceCapture>[];
      Future<void> feed(List<double> s) async {
        final c = vad.addSamples(s);
        if (c != null) captures.add(c);
      }

      var input = <double>[];
      input.addAll(List.filled(sr, 0)); // 1s quiet
      input.addAll(_phrase(0)); // ~1.1s voiced phrase
      input.addAll(List.filled((sr * 1.2).round(), 0)); // trailing silence

      // Feed in small chunks like the real mic stream.
      for (var start = 0; start < input.length; start += 3200) {
        feed(input.sublist(
            start, math.min(start + 3200, input.length)));
      }
      expect(captures.length, 1);
      expect(captures.single.samples.length, greaterThan(0));
      expect(captures.single.duration.inMilliseconds, greaterThan(400));
    });
  });

  group('PCM stream decoding', () {
    Uint8List pcm16(List<int> values) {
      final bytes = Uint8List(values.length * 2);
      for (var i = 0; i < values.length; i++) {
        final v = values[i] & 0xffff;
        bytes[i * 2] = v & 0xff;
        bytes[i * 2 + 1] = (v >> 8) & 0xff;
      }
      return bytes;
    }

    test('carries an odd trailing byte across chunks (no desync)', () {
      final values = [0, 1000, -1000, 32767, -32768, 12345];
      final bytes = pcm16(values);
      // Split at an odd offset so one sample straddles two chunks.
      final first = Uint8List.sublistView(bytes, 0, 7);
      final second = Uint8List.sublistView(bytes, 7);

      final decoder = PcmStreamDecoder(inputRate: 16000, outputRate: 16000);
      final a = decoder.decode(first);
      expect(a, hasLength(3), reason: '6 of 7 bytes form 3 whole samples');
      expect(decoder.hasPendingByte, isTrue);

      final b = decoder.decode(second);
      expect(decoder.hasPendingByte, isFalse);

      final all = [...a, ...b];
      expect(all, hasLength(values.length));
      for (var i = 0; i < values.length; i++) {
        expect(all[i], closeTo(values[i] / 32768.0, 1e-9));
      }
    });

    test('resamples to the requested output rate', () {
      final input = List<double>.generate(1600, (i) => i / 1600);
      final out = resampleLinear(input, 16000, 8000);
      expect(out.length, 800);
      for (var i = 1; i < out.length; i++) {
        expect(out[i], greaterThanOrEqualTo(out[i - 1] - 1e-9));
      }
    });
  });
}

/// A deterministic "voice-like" phrase: three or four syllables (seed's
/// parity) whose formants (F1, F2) and pitch follow seeded trajectories —
/// like a real speaker saying different vowels. Different seeds => different
/// syllable count/rhythm and formant pattern => clearly different MFCC
/// trajectory. Played back through two-pole formant resonators to get a
/// broad, vowel-coloured spectrum.
List<double> _phrase(int seed) {
  const sr = 16000;
  final rng = math.Random(seed);
  final syllables = List.generate((seed % 2) + 3, (_) {
    final f0s = 120 + rng.nextInt(70);
    final f0e = f0s + 20 + rng.nextInt(60);
    final f1 = 350 + rng.nextInt(550);
    final f2 = 1200 + rng.nextInt(1000);
    return [f0s.toDouble(), f0e.toDouble(), f1.toDouble(), f2.toDouble()];
  });

  final total = (sr * 1.3).round();
  final source = List<double>.filled(total, 0);
  final out = List<double>.filled(total, 0);

  for (var i = 0; i < total; i++) {
    final t = i / total;
    final n = syllables.length;
    final sIdx = (t * n).floor().clamp(0, n - 1);
    final local = (t * n - sIdx).clamp(0.0, 1.0);
    final s = syllables[sIdx];

    final f0 = s[0] + (s[1] - s[0]) * local;
    var v = 0.0;
    for (var h = 1; h <= 8; h++) {
      v += (0.7 / h) * math.sin(2 * math.pi * h * f0 * i / sr);
    }
    v *= math.sin(math.pi * local) * math.sin(math.pi * t);
    source[i] = v * 0.4;
  }

  // Cascade of two formant resonators whose center frequencies follow the
  // syllable formant targets, blended smoothly between syllables.
  var y1 = 0.0, y2 = 0.0, z1 = 0.0, z2 = 0.0;
  var prevF1 = syllables[0][2], prevF2 = syllables[0][3];
  for (var i = 0; i < total; i++) {
    final t = i / total;
    final n = syllables.length;
    final sIdx = (t * n).floor().clamp(0, n - 1);
    final s = syllables[sIdx];
    final blend = (t * n - sIdx).clamp(0.0, 1.0);
    final f1 = prevF1 + (s[2] - prevF1) * blend;
    final f2 = prevF2 + (s[3] - prevF2) * blend;
    prevF1 = s[2];
    prevF2 = s[3];

    final r1 = math.exp(-math.pi * 90.0 / sr);
    final a11 = -2 * r1 * math.cos(2 * math.pi * f1 / sr);
    final a12 = r1 * r1;
    final r2 = math.exp(-math.pi * 110.0 / sr);
    final a21 = -2 * r2 * math.cos(2 * math.pi * f2 / sr);
    final a22 = r2 * r2;

    y1 = source[i] - a11 * y1 - a12 * y2;
    final stage1 = y1;
    y2 = stage1;
    z1 = stage1 - a21 * z1 - a22 * z2;
    final stage2 = z1;
    z2 = stage2;
    out[i] = stage2 * 0.9;
  }
  return out;
}

/// Linear resample to a different length (rate < 1 slow, > 1 fast).
List<double> _resample(List<double> src, double rate) {
  final out = <double>[];
  final step = 1 / rate;
  var pos = 0.0;
  while (pos < src.length - 1) {
    final i = pos.floor();
    final frac = pos - i;
    out.add(src[i] * (1 - frac) + src[i + 1] * frac);
    pos += step;
  }
  return out;
}