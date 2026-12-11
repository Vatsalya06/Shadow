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
  /// The signal is conditioned first (DC removal, pre-emphasis, peak
  /// normalization) so the features describe the voice, not the recording
  /// level. A noise-floor estimate is spectrally subtracted, non-speech
  /// frames are dropped, and the surviving frames are temporally smoothed
  /// and z-scored together. This keeps the same phrase close across takes
  /// even with background noise, while a different phrase/voice still
  /// diverges.
  List<List<double>> extract(List<double> samples) =>
      extractWithProfile(samples).frames;

  /// Like [extract], but also returns the speaker-identity profile: the
  /// per-coefficient mean/std of the smoothed MFCC frames *before*
  /// z-scoring. The mean vector carries vocal-tract identity that the
  /// per-utterance normalization deliberately removes from the keyword
  /// trajectory, so it is kept separately for owner verification.
  ({List<List<double>> frames, List<double> mean, List<double> std})
      extractWithProfile(List<double> samples) {
    const empty = (
      frames: <List<double>>[],
      mean: <double>[],
      std: <double>[],
    );
    if (samples.length < frameSize) return empty;
    final signal = _preprocess(samples);

    final spectrum = <List<double>>[];
    var start = 0;
    while (start + frameSize <= signal.length) {
      final frame = signal.sublist(start, start + frameSize);
      final windowed = List<double>.generate(frameSize, (i) {
        return frame[i] * _hann[i];
      });
      spectrum.add(Fft.powerSpectrum(windowed));
      start += hopSize;
    }

    if (spectrum.isEmpty) return empty;

    final cleaned = _spectralSubtract(spectrum);
    final selected = _selectSpeechFrames(cleaned);

    final raw = <List<double>>[];
    for (final idx in selected) {
      raw.add(_mfccFromSpectrum(cleaned[idx]));
    }
    if (raw.isEmpty) return empty;
    return _smoothAndNormalize(raw);
  }

  /// Removes DC offset, applies first-order pre-emphasis (boosts the higher
  /// formants that distinguish phonemes) and scales the peak to a fixed
  /// level so quiet and loud takes produce the same features.
  List<double> _preprocess(List<double> samples) {
    final n = samples.length;

    var mean = 0.0;
    for (final s in samples) {
      mean += s;
    }
    mean /= n;

    final emphasized = List<double>.filled(n, 0);
    var prev = samples[0] - mean;
    emphasized[0] = prev;
    for (var i = 1; i < n; i++) {
      final centered = samples[i] - mean;
      emphasized[i] = centered - 0.97 * prev;
      prev = centered;
    }

    var peak = 0.0;
    for (final s in emphasized) {
      final a = s.abs();
      if (a > peak) peak = a;
    }
    if (peak > 1e-9) {
      final gain = 0.95 / peak;
      for (var i = 0; i < n; i++) {
        emphasized[i] *= gain;
      }
    }
    return emphasized;
  }

  /// Subtracts a noise estimate (the mean of the lowest-energy 20% of frames)
  /// from every frame. In a quiet room this barely changes anything; in a
  /// noisy one it pulls the steady background out so the speech dominates.
  List<List<double>> _spectralSubtract(List<List<double>> spectrum) {
    final numBins = spectrum.first.length;
    final energies = spectrum.map(_frameEnergy).toList();
    final order = List<int>.generate(spectrum.length, (i) => i)
      ..sort((a, b) => energies[a].compareTo(energies[b]));

    final noiseFrames = math.max(1, (spectrum.length * 0.2).floor());
    final noise = List<double>.filled(numBins, 0);
    for (var k = 0; k < noiseFrames; k++) {
      final frame = spectrum[order[k]];
      for (var bin = 0; bin < numBins; bin++) {
        noise[bin] += frame[bin];
      }
    }
    for (var bin = 0; bin < numBins; bin++) {
      noise[bin] /= noiseFrames;
    }

    return [
      for (final frame in spectrum)
        List<double>.generate(
          numBins,
          (bin) => math.max(frame[bin] - noise[bin], 1e-10),
        ),
    ];
  }

  /// Keeps frames whose energy clears a fraction of the loudest frame, so the
  /// z-scoring and DTW are computed only over the actual speech, not the
  /// silence before/after it. Falls back to all frames when too few clear the
  /// gate (a short or near-constant clip).
  List<int> _selectSpeechFrames(List<List<double>> spectrum) {
    final energies = spectrum.map(_frameEnergy).toList();
    var maxEnergy = 0.0;
    for (final e in energies) {
      if (e > maxEnergy) maxEnergy = e;
    }
    if (maxEnergy <= 1e-12) {
      return List<int>.generate(spectrum.length, (i) => i);
    }

    final gate = maxEnergy * 0.08;
    final selected = <int>[];
    for (var i = 0; i < energies.length; i++) {
      if (energies[i] >= gate) selected.add(i);
    }
    if (selected.length < 6) {
      return List<int>.generate(spectrum.length, (i) => i);
    }
    return selected;
  }

  static double _frameEnergy(List<double> spectrum) {
    var sum = 0.0;
    for (final v in spectrum) {
      sum += v;
    }
    return sum;
  }

  ({List<List<double>> frames, List<double> mean, List<double> std})
      _smoothAndNormalize(List<List<double>> frames) {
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

    // 2) Per-coefficient z-scoring across the (speech) frames in this
    // utterance. This keeps the relative magnitude trajectory (which encodes
    // content) while removing absolute loudness/offset differences between
    // takes, without being polluted by silence frames.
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
    // `variance` here already holds per-coefficient standard deviations
    // (sqrt above); mean/std together are the speaker-identity profile.
    return (frames: out, mean: mean, std: variance);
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