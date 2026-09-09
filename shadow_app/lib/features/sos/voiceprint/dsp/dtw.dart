import 'dart:math' as math;

/// Dynamic Time Warping (DTW) distance between two MFCC trajectories.
///
/// Lets a shorter/longer utterance of the same phrase still match, and is
/// robust to small timing differences between the enrolled sample and a
/// live utterance. A small normalized distance means "same phrase, same
/// voice"' a large distance means it is someone else, or a different phrase.
class Dtw {
  /// Cumulative-cost DTW. Returns the total cost normalized by path length
  /// so that short and long utterances are comparable.
  static double distance(List<List<double>> a, List<List<double>> b) {
    if (a.isEmpty || b.isEmpty) return double.infinity;

    final n = a.length;
    final m = b.length;

    // DP matrix with cost of aligning a[i] to b[j].
    final cost = List.generate(
      n + 1,
      (_) => List<double>.filled(m + 1, double.infinity),
    );
    cost[0][0] = 0;

    for (var i = 1; i <= n; i++) {
      for (var j = 1; j <= m; j++) {
        final cell = _euclidean(a[i - 1], b[j - 1]);
        cost[i][j] = cell +
            math.min(
              math.min(cost[i - 1][j], cost[i][j - 1]),
              cost[i - 1][j - 1],
            );
      }
    }

    final total = cost[n][m];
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