import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

const double _earthR = 6371.0;

class NewCell {
  const NewCell(this.city, this.lat, this.lon);
  final String city;
  final double lat;
  final double lon;
}

const List<NewCell> _karnataka = [
  NewCell('Mysuru', 12.2958, 76.6394),
  NewCell('Mangaluru', 12.9141, 74.8560),
  NewCell('Hubballi', 15.3647, 75.1240),
  NewCell('Belagavi', 15.8497, 74.4977),
  NewCell('Kalaburagi', 17.3297, 76.8343),
  NewCell('Davanagere', 14.4644, 75.9218),
  NewCell('Tumakuru', 13.3409, 77.1010),
  NewCell('Shivamogga', 13.9299, 75.5681),
  NewCell('Ballari', 15.1394, 76.9214),
  NewCell('Vijayapura', 16.8302, 75.7100),
  NewCell('Bidar', 17.9229, 77.5175),
  NewCell('Raichur', 16.2055, 77.3557),
  NewCell('Udupi', 13.3409, 74.7421),
  NewCell('Hassan', 13.0072, 76.0962),
  NewCell('Kolar', 13.1367, 78.1296),
  NewCell('Mandya', 12.5223, 76.8954),
  NewCell('Chikkamagaluru', 13.3161, 75.7720),
  NewCell('Chitradurga', 14.2244, 76.4008),
  NewCell('Bagalkot', 16.1872, 75.6970),
  NewCell('Gadag', 15.4291, 75.6327),
  NewCell('Karwar', 14.8136, 74.1296),
  NewCell('Chamarajanagar', 11.9260, 76.9400),
  NewCell('Madikeri', 12.4244, 75.7382),
  NewCell('Ramanagara', 12.7198, 77.2820),
];

const List<NewCell> _india = [
  NewCell('Chandigarh', 30.7333, 76.7794),
  NewCell('Amritsar', 31.6340, 74.8723),
  NewCell('Jalandhar', 31.3260, 75.5762),
  NewCell('Bathinda', 30.2110, 74.9455),
  NewCell('Dehradun', 30.3165, 78.0322),
  NewCell('Shimla', 31.1048, 77.1734),
  NewCell('Jammu', 32.7266, 74.8570),
  NewCell('Ambala', 30.3782, 76.7767),
  NewCell('Hisar', 29.1492, 75.7217),
  NewCell('Panipat', 29.3909, 76.9635),
  NewCell('Rohtak', 28.8955, 76.6066),
  NewCell('Sonipat', 28.9931, 77.0151),
  NewCell('Ranchi', 23.3441, 85.3096),
  NewCell('Dhanbad', 23.7957, 86.4304),
  NewCell('Jamshedpur', 22.8046, 86.2029),
  NewCell('Rourkela', 22.2604, 84.8536),
  NewCell('Bhubaneswar', 20.2961, 85.8245),
  NewCell('Cuttack', 20.4625, 85.8828),
  NewCell('Guwahati', 26.1408, 91.7903),
  NewCell('Dibrugarh', 27.4728, 94.9120),
  NewCell('Silchar', 24.8333, 92.7789),
  NewCell('Thiruvananthapuram', 8.5241, 76.9366),
  NewCell('Kochi', 9.9312, 76.2673),
  NewCell('Kozhikode', 11.2588, 75.7804),
  NewCell('Kollam', 8.8932, 76.6141),
  NewCell('Madurai', 9.9252, 78.1198),
  NewCell('Coimbatore', 11.0168, 76.9558),
  NewCell('Tiruchirappalli', 10.7905, 78.7047),
  NewCell('Salem', 11.6643, 78.1460),
  NewCell('Vellore', 12.9165, 79.1325),
  NewCell('Thanjavur', 10.7870, 79.1378),
  NewCell('Vijayawada', 16.5062, 80.6480),
  NewCell('Guntur', 16.3067, 80.4365),
  NewCell('Warangal', 17.9689, 79.5941),
  NewCell('Tirupati', 13.6288, 79.4192),
  NewCell('Raipur', 21.2514, 81.6296),
  NewCell('Bilaspur', 22.0797, 82.1409),
  NewCell('Aurangabad', 19.8762, 75.3433),
  NewCell('Amravati', 20.9333, 77.7500),
  NewCell('Jabalpur', 23.1815, 79.9864),
  NewCell('Gwalior', 26.2183, 78.1828),
  NewCell('Ujjain', 23.1793, 75.7849),
  NewCell('Jodhpur', 26.2389, 73.0243),
  NewCell('Udaipur', 24.5854, 73.7125),
  NewCell('Kota', 25.2138, 75.8648),
  NewCell('Bikaner', 28.0229, 73.3119),
  NewCell('Ajmer', 26.4499, 74.6399),
  NewCell('Prayagraj', 25.4358, 81.8463),
  NewCell('Gorakhpur', 26.7606, 83.3732),
  NewCell('Bareilly', 28.3670, 79.4304),
  NewCell('Moradabad', 28.8386, 78.7733),
  NewCell('Aligarh', 27.8974, 78.0880),
  NewCell('Mathura', 27.4924, 77.6737),
  NewCell('Saharanpur', 29.9640, 77.5460),
  NewCell('Jhansi', 25.4484, 78.5685),
  NewCell('Puducherry', 11.9416, 79.8083),
  NewCell('Panaji', 15.4909, 73.8278),
  NewCell('Shillong', 25.5788, 91.8933),
  NewCell('Imphal', 24.8170, 93.9368),
  NewCell('Agartala', 23.8315, 91.2868),
  NewCell('Aizawl', 23.7271, 92.7176),
  NewCell('Kohima', 25.6751, 94.1086),
  NewCell('Gangtok', 27.3389, 88.6065),
  NewCell('Itanagar', 27.0844, 93.6057),
];

double _rad(double deg) => deg * math.pi / 180.0;

double _distKm(double lat1, double lon1, double lat2, double lon2) {
  final dLat = _rad(lat2 - lat1);
  final dLon = _rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) +
      math.cos(_rad(lat1)) *
          math.cos(_rad(lat2)) *
          math.pow(math.sin(dLon / 2), 2);
  return 2 * _earthR * math.asin(math.sqrt(a));
}

int _band(double v, double q25, double q50, double q75) {
  if (v <= q25) return 0;
  if (v <= q50) return 1;
  if (v <= q75) return 2;
  return 3;
}

void main() {
  final path = 'assets/risk_interpolator.json';
  final Map<String, dynamic> data =
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;
  final List<dynamic> cells = data['cells'] as List<dynamic>;
  final List<Map<String, dynamic>> baseCells =
      cells.cast<Map<String, dynamic>>().toList();

  final power = (data['power'] as num).toDouble();
  final nNeighbors = (data['n_neighbors'] as num).toInt();
  final maxRadiusKm = (data['max_radius_km'] as num).toDouble();
  final t = data['level_thresholds'] as Map<String, dynamic>;
  final q25 = (t['q25'] as num).toDouble();
  final q50 = (t['q50'] as num).toDouble();
  final q75 = (t['q75'] as num).toDouble();

  final existingKeys = cells.map((c) => c['grid_cell'] as String).toSet();

  var added = 0;
  for (final nc in [..._karnataka, ..._india]) {
    final key = '${nc.lat.toStringAsFixed(2)}_${nc.lon.toStringAsFixed(2)}';
    if (existingKeys.contains(key)) continue;

    final dists = <double>[];
    for (var i = 0; i < baseCells.length; i++) {
      dists.add(_distKm(
        nc.lat,
        nc.lon,
        (baseCells[i]['lat'] as num).toDouble(),
        (baseCells[i]['lon'] as num).toDouble(),
      ));
    }
    final order = List<int>.generate(baseCells.length, (i) => i)
      ..sort((a, b) => dists[a].compareTo(dists[b]));
    final near = order
        .take(nNeighbors)
        .where((i) => dists[i] <= maxRadiusKm)
        .toList();
    final nearFinal = near.isEmpty ? order.take(1).toList() : near;

    final weights = <double>[];
    for (final i in nearFinal) {
      weights.add(1.0 / (math.pow(dists[i], power) + 1e-3));
    }
    final wSum = weights.fold(0.0, (a, b) => a + b);

    final scores = <double>[];
    final levels = <int>[];
    for (var slot = 0; slot < 168; slot++) {
      double wv = 0.0, sw = 0.0;
      for (var k = 0; k < nearFinal.length; k++) {
        final s = (baseCells[nearFinal[k]]['scores'] as List)[slot] as num;
        if (s <= 0) continue;
        wv += weights[k] * s;
        sw += weights[k];
      }
      if (sw <= 0) {
        scores.add(0.0);
        levels.add(-1);
      } else {
        final est = double.parse((wv / sw).toStringAsFixed(4));
        scores.add(est);
        levels.add(_band(est, q25, q50, q75));
      }
    }

    cells.add({
      'grid_cell': key,
      'city': nc.city,
      'lat': nc.lat,
      'lon': nc.lon,
      'scores': scores,
      'levels': levels,
    });
    existingKeys.add(key);
    added++;
  }

  File(path)
      .writeAsStringSync(const JsonEncoder.withIndent('    ').convert(data));
  stdout.writeln('Added $added cells. Total cells: ${cells.length}');
}