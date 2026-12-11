import 'dart:math' as math;

/// Dynamic Time Warping (DTW) distance between two MFCC trajectories.
///
/// Lets a shorter/longer utterance of the same phrase still match, and is
/// robust to small timing differences between the enrolled sample and a
/// live utterance. A small normalized distance means "same phrase, same
/// voice"' a large distance means it is someone else, or a different phrase.
class Dtw {
  /// Maximum allowed warp as a fraction of the longer trajectory. Without a
  /// band, DTW can stretch two completely different phrases until they line
  /// up (which made the safe-word matcher fire on unrelated speech). 25% is
  /// enough for natural speaking-speed variation but not for arbitrary audio.
  static const double bandRatio = 0.25;

  /// Cumulative-cost DTW with a Sakoe-Chiba band. Returns the total cost
  /// normalized by path length so short and long utterances are comparable.
  static double distance(List<List<double>> a, List<List<double>> b) {
    if (a.isEmpty || b.isEmpty) return double.infinity;

    final n = a.length;
    final m = b.length;
    final maxLen = math.max(n, m);
    final band = math.max(10, (maxLen * bandRatio).round());

    // DP matrix with cost of aligning a[i] to b[j].
    final cost = List.generate(
      n + 1,
      (_) => List<double>.filled(m + 1, double.infinity),
    );
    cost[0][0] = 0;

    for (var i = 1; i <= n; i++) {
      // Only cells inside the band are reachable; everything else stays
      // infinite so the alignment cannot distort beyond the allowed warp.
      final center = (i / n) * m;
      final lo = math.max(1, (center - band).floor());
      final hi = math.min(m, (center + band).ceil());
      for (var j = lo; j <= hi; j++) {
        final cell = _euclidean(a[i - 1], b[j - 1]);
        cost[i][j] = cell +
            math.min(
              math.min(cost[i - 1][j], cost[i][j - 1]),
              cost[i - 1][j - 1],
            );
      }
    }

    final total = cost[n][m];
    if (total.isInfinite) return double.infinity;
    final pathLength = n + m;
    return total / pathLength;
  }

  static double _euclidean(List<double> x, List<double> y) {
    final k = math.min(x.length, y.length);
    var sum = 0.0;
    for (var i = 0; i < k; i++) {
      final d = x[i] - y[i];
      sum += d * d;
    }
    return math.sqrt(sum);
  }
}