library;

import 'dart:math' as math;

/// Minimal radix-2 complex FFT.
///
/// Pure Dart, no dependencies, so the DSP (MFCC + DTW speaker/phrase
/// comparison) runs fully offline on the device.
class FftComplex {
  const FftComplex(this.re, this.im);

  final double re;
  final double im;

  static FftComplex add(FftComplex a, FftComplex b) =>
      FftComplex(a.re + b.re, a.im + b.im);

  static FftComplex sub(FftComplex a, FftComplex b) =>
      FftComplex(a.re - b.re, a.im - b.im);

  static FftComplex mul(FftComplex a, FftComplex b) => FftComplex(
        a.re * b.re - a.im * b.im,
        a.re * b.im + a.im * b.re,
      );
}

class Fft {
  /// Returns the next power of two >= [n].
  static int nextPow2(int n) {
    var result = 1;
    while (result < n) {
      result <<= 1;
    }
    return result;
  }

  /// In-place radix-2 iterative FFT. [data] length must be a power of two.
  static void transform(List<FftComplex> data) {
    final n = data.length;
    if (n < 2) return;

    // Bit-reversal permutation.
    var j = 0;
    for (var i = 1; i < n; i++) {
      var bit = n >> 1;
      while (j & bit != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j ^= bit;
      if (i < j) {
        final tmp = data[i];
        data[i] = data[j];
        data[j] = tmp;
      }
    }

    for (var len = 2; len <= n; len <<= 1) {
      final angle = -2 * math.pi / len;
      final wlen = FftComplex(math.cos(angle), math.sin(angle));
      for (var i = 0; i < n; i += len) {
        var w = const FftComplex(1, 0);
        for (var k = 0; k < len ~/ 2; k++) {
          final u = data[i + k];
          final v = FftComplex.mul(data[i + k + len ~/ 2], w);
          data[i + k] = FftComplex.add(u, v);
          data[i + k + len ~/ 2] = FftComplex.sub(u, v);
          w = FftComplex.mul(w, wlen);
        }
      }
    }
  }

  /// Magnitude-squared spectrum for bins 0..n/2 of a real input.
  /// The input is zero-padded up to the next power of two.
  static List<double> powerSpectrum(List<double> samples) {
    final n = nextPow2(samples.length);
    final data = List<FftComplex>.generate(n, (i) {
      if (i < samples.length) {
        return FftComplex(samples[i], 0);
      }
      return const FftComplex(0, 0);
    });
    transform(data);

    final half = n ~/ 2 + 1;
    final out = List<double>.filled(half, 0);
    for (var i = 0; i < half; i++) {
      final x = data[i].re;
      final y = data[i].im;
      out[i] = x * x + y * y;
    }
    return out;
  }
}