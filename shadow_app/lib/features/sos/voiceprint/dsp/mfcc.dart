import 'dart:math' as math;

import 'fft.dart';

/// Mel-frequency cepstral coefficient (MFCC) extraction.
///
/// Turns a PCM waveform into a sequence of feature vectors (one per short
/// frame). The resulting trajectory is what we match with dynamic time
/// warping: the same person saying the same phrase gives a very similar
/// MFCC sequence; a different person or a different phrase diverges.
class MfccExtractor {
  MfccExtractor({
    this.sampleRate = 16000,
    this.frameMs = 25,
    this.hopMs = 10,
    this.fftSize = 512,
    this.numFilters = 24,
    this.numCoeffs = 13,
    this.smoothTaps = 5,
  })  : frameSize = (sampleRate * frameMs / 1000).round(),
        hopSize = (sampleRate * hopMs / 1000).round();

  final int sampleRate;
  final int frameMs;
  final int hopMs;
  final int fftSize;
  final int numFilters;
  final int numCoeffs;
  final int smoothTaps;
  final int frameSize;
  final int hopSize;

  late final List<double> _hann = List<double>.generate(
    frameSize,
    (i) => 0.5 * (1 - math.cos(2 * math.pi * i / (frameSize - 1))),
  );

  late final List<_MelFilter> _filters = _buildMelFilters();

  List<_MelFilter> _buildMelFilters() {
    final nyquist = sampleRate / 2;
    final numBins = fftSize ~/ 2 + 1;

    final melMin = _hzToMel(0);
    final melMax = _hzToMel(nyquist);
    final melPoints = List<double>.generate(
      numFilters + 2,
      (i) => melMin + (melMax - melMin) * i / (numFilters + 1),
    );
    final hzPoints =
        melPoints.map((m) => _melToHz(m)).toList();

    final filters = <_MelFilter>[];
    for (var m = 1; m <= numFilters; m++) {
      final left = hzPoints[m - 1];
      final center = hzPoints[m];
      final right = hzPoints[m + 1];

      final weights = List<double>.filled(numBins, 0);
      for (var bin = 0; bin < numBins; bin++) {
        final freq = bin * sampleRate / fftSize;
        if (freq >= left && freq < center) {
          weights[bin] =
              (freq - left) / (center - left);
        } else if (freq >= center && freq < right) {
          weights[bin] =
              (right - freq) / (right - center);
        }
      }
      filters.add(_MelFilter(center, weights));
    }
    return filters;
  }

  /// Extracts MFCC frames from a mono PCM signal in [-1, 1].
  ///
  /// Frames are temporally smoothed (a short box average) and each vector is
  /// L2-normalized so small timing/amplitude differences between two takes of
  /// the same phrase do not inflate the DTW distance — while a genuinely
  /// different phrase or voice still diverges.
  List<List<double>> extract(List<double> samples) {
    final spectrum = <List<double>>[];

    var start = 0;
    while (start + frameSize <= samples.length) {
      final frame = samples.sublist(start, start + frameSize);
      final windowed = List<double>.generate(frameSize, (i) {
        return frame[i] * _hann[i];
      });
      spectrum.add(Fft.powerSpectrum(windowed));
      start += hopSize;
    }

    if (spectrum.isEmpty) return const [];

    final raw = spectrum.map(_mfccFromSpectrum).toList();
    return _smoothAndNormalize(raw);
  }

  List<List<double>> _smoothAndNormalize(List<List<double>> frames) {
    final half = smoothTaps ~/ 2;

    // 1) Temporal smoothing of each coefficient.
    final smoothed = <List<double>>[];
    for (var i = 0; i < frames.length; i++) {
      final vec = List<double>.filled(numCoeffs - 1, 0);
      for (var c = 0; c < vec.length; c++) {
        var acc = 0.0;
        var count = 0;
        for (var t = -half; t <= half; t++) {
          final idx = i + t;
          if (idx >= 0 && idx < frames.length) {
            acc += frames[idx][c];
            count++;
          }
        }
        vec[c] = count == 0 ? 0 : acc / count;
      }
      smoothed.add(vec);
    }

    // 2) Global per-coefficient z-scoring across the whole utterance. This
    // keeps the relative magnitude trajectory (which encodes content) while
    // removing absolute loudness/offset differences between two takes.
    final dim = numCoeffs - 1;
    final mean = List<double>.filled(dim, 0);
    for (final v in smoothed) {
      for (var c = 0; c < dim; c++) {
        mean[c] += v[c];
      }
    }
    for (var c = 0; c < dim; c++) {
      mean[c] /= smoothed.length;
    }

    final variance = List<double>.filled(dim, 0);
    for (final v in smoothed) {
      for (var c = 0; c < dim; c++) {
        final d = v[c] - mean[c];
        variance[c] += d * d;
      }
    }
    for (var c = 0; c < dim; c++) {
      variance[c] = math.sqrt(variance[c] / smoothed.length);
    }

    final out = <List<double>>[];
    for (final v in smoothed) {
      final vec = List<double>.filled(dim, 0);
      for (var c = 0; c < dim; c++) {
        vec[c] = variance[c] < 1e-9 ? 0 : (v[c] - mean[c]) / variance[c];
      }
      out.add(vec);
    }
    return out;
  }

  List<double> _mfccFromSpectrum(List<double> binEnergies) {
    final logEnergies = _filters.map((filter) {
      var energy = 0.0;
      for (var bin = 0; bin < binEnergies.length; bin++) {
        final w = filter.weights[bin];
        if (w > 0) energy += w * binEnergies[bin];
      }
      return math.log(math.max(energy, 1e-10));
    }).toList();

    // DCT-II across mel filters -> cepstral coefficients.
    final coeffs = List<double>.filled(numCoeffs, 0);
    for (var k = 0; k < numCoeffs; k++) {
      var sum = 0.0;
      for (var n = 0; n < logEnergies.length; n++) {
        sum +=
            logEnergies[n] * math.cos(math.pi * k * (n + 0.5) / logEnergies.length);
      }
      coeffs[k] = sum * math.sqrt(2.0 / logEnergies.length);
    }

    // Drop the 0th coefficient (overall loudness) so matching is
    // robust to how loudly the phone is spoken into.
    return coeffs.sublist(1);
  }

  static double _hzToMel(double hz) =>
      2595 / math.ln10 * math.log(1 + hz / 700);

  static double _melToHz(double mel) =>
      700 * (math.exp(mel * math.ln10 / 2595) - 1);
}

class _MelFilter {
  const _MelFilter(this.centerHz, this.weights);

  final double centerHz;
  final List<double> weights;
}