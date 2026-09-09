import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

const Map<int, Color> _heatLevelColors = {
  0: Color(0xFF4CAF50),
  1: Color(0xFFFF9800),
  2: Color(0xFFF44336),
  3: Color(0xFFFF1744),
};

const List<double> _radiusKmByLevel = [25.0, 50.0, 75.0, 100.0];
const List<String> _levelLabels = ['Low', 'Medium', 'High', 'Critical'];

class HeatmapCell {
  const HeatmapCell({
    required this.lat,
    required this.lon,
    required this.modalLevel,
    required this.peakScore,
  });

  final double lat;
  final double lon;
  final int modalLevel;
  final double peakScore;
}

class HeatmapOverlay extends StatefulWidget {
  const HeatmapOverlay({super.key});

  @override
  State<HeatmapOverlay> createState() => _HeatmapOverlayState();
}

class _HeatmapOverlayState extends State<HeatmapOverlay> {
  List<HeatmapCell>? _cells;

  @override
  void initState() {
    super.initState();
    _loadCells();
  }

  Future<void> _loadCells() async {
    try {
      final String response =
          await rootBundle.loadString('assets/risk_interpolator.json');
      final Map<String, dynamic> data = json.decode(response);
      final List<dynamic> cells = data['cells'] ?? [];

      final List<HeatmapCell> parsed = [];
      for (final cell in cells) {
        final double lat = (cell['lat'] as num).toDouble();
        final double lon = (cell['lon'] as num).toDouble();
        final List<dynamic> levels = cell['levels'] as List<dynamic>? ?? const [];
        final List<dynamic> scores = cell['scores'] as List<dynamic>? ?? const [];

        final Map<int, int> levelCounts = {};
        for (final lvl in levels) {
          final int l = (lvl as num).toInt();
          if (l < 0) continue;
          levelCounts[l] = (levelCounts[l] ?? 0) + 1;
        }
        if (levelCounts.isEmpty) continue;

        int modalLevel = 0;
        int modalCount = -1;
        levelCounts.forEach((lvl, count) {
          if (count > modalCount || (count == modalCount && lvl > modalLevel)) {
            modalLevel = lvl;
            modalCount = count;
          }
        });

        double peakScore = 0.0;
        for (final s in scores) {
          final double v = (s as num).toDouble();
          if (v > peakScore) peakScore = v;
        }

        parsed.add(
          HeatmapCell(
            lat: lat,
            lon: lon,
            modalLevel: modalLevel,
            peakScore: peakScore,
          ),
        );
      }

      if (!mounted) return;
      setState(() => _cells = parsed);
    } catch (e) {
      debugPrint("Error loading heatmap data: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    final cells = _cells;
    if (cells == null || cells.isEmpty) return const SizedBox.shrink();
    final camera = MapCamera.of(context);
    return IgnorePointer(
      child: CustomPaint(
        painter: _RiskHeatmapPainter(camera: camera, cells: cells),
        size: Size.infinite,
      ),
    );
  }
}

class _RiskHeatmapPainter extends CustomPainter {
  _RiskHeatmapPainter({required this.camera, required this.cells});

  final MapCamera camera;
  final List<HeatmapCell> cells;

  static const double _metersPerDegree = 111320.0;
  static const double _minPeakScore = 3.5;
  static const double _peakScoreRange = 1.5;

  double _metersPerPixelAt(LatLng center) {
    final Offset a = camera.getOffsetFromOrigin(center);
    final Offset b = camera.getOffsetFromOrigin(
      LatLng(center.latitude + 0.01, center.longitude),
    );
    final double screenDelta = (b - a).distance;
    if (screenDelta <= 0) return 0;
    return (_metersPerDegree * 0.01) / screenDelta;
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final cell in cells) {
      final int level = cell.modalLevel;
      final Color? base = _heatLevelColors[level];
      if (base == null) continue;

      final LatLng center = LatLng(cell.lat, cell.lon);
      final Offset position = camera.getOffsetFromOrigin(center);
      final double metersPerPixel = _metersPerPixelAt(center);
      if (metersPerPixel <= 0) continue;

      final double radiusPx = _radiusKmByLevel[level] * 1000.0 / metersPerPixel;
      if (radiusPx < 1) continue;

      final double intensity =
          ((cell.peakScore - _minPeakScore) / _peakScoreRange).clamp(0.35, 1.0);

      final Rect rect = Rect.fromCircle(center: position, radius: radiusPx);
      final Paint paint = Paint()
        ..shader = RadialGradient(
          colors: [
            base.withValues(alpha: 0.55 * intensity),
            base.withValues(alpha: 0.28 * intensity),
            base.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.45, 1.0],
          tileMode: TileMode.clamp,
        ).createShader(rect);
      canvas.drawCircle(position, radiusPx, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _RiskHeatmapPainter oldDelegate) =>
      oldDelegate.camera != camera || oldDelegate.cells != cells;
}

class HeatmapLegend extends StatelessWidget {
  const HeatmapLegend({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Crime Risk Heatmap',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
          ),
          const SizedBox(height: 6),
          for (var level = 0; level < _heatLevelColors.length; level++)
            _LegendRow(
              color: _heatLevelColors[level]!,
              label: _levelLabels[level],
            ),
        ],
      ),
    );
  }
}

class _LegendRow extends StatelessWidget {
  const _LegendRow({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(fontSize: 11)),
        ],
      ),
    );
  }
}