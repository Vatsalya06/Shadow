import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../app/routes.dart';
import '../../core/widgets/shell_app_bar.dart';
import 'heatmap_overlay.dart';

/// Safe-map tab: live GPS tracking with automatic travel-mode detection,
/// crime-risk heatmap overlay, road-risk routing, and one-tap SOS.
class MapScreen extends StatefulWidget {
  static const route = '/map';

  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

enum AutoTravelMode { driving, riding, walking }

class _MapScreenState extends State<MapScreen> {
  final MapController _mapController = MapController();

  LatLng _currentLocation = const LatLng(12.9300, 77.6850);
  double _currentSpeedKmh = 0.0;
  LatLng _autoDestination = const LatLng(12.9360, 77.6980);
  AutoTravelMode _autoTravelMode = AutoTravelMode.walking;
  List<LatLng> _routePoints = [];
  double _safetyScore = 100.0;
  bool _isLoading = false;
  bool _isDarkMode = false;
  bool _isHeatmapVisible = true;
  List<CircleMarker> _riskMarkers = [];
  StreamSubscription<Position>? _positionStream;

  final List<LatLng> _nationalSafeHubs = [
    const LatLng(12.9360, 77.6980), // Bengaluru Safe Hub
    const LatLng(28.6139, 77.2090), // New Delhi Safe Hub
    const LatLng(19.0760, 72.8777), // Mumbai Safe Hub
    const LatLng(17.3850, 78.4867), // Hyderabad Safe Hub
    const LatLng(22.5726, 88.3639), // Kolkata Safe Hub
  ];

  final List<CircleMarker> _safetyHeatmapZones = <CircleMarker>[
    CircleMarker(
      point: const LatLng(12.9320, 77.6880),
      radius: 350,
      useRadiusInMeter: true,
      color: const Color(0x66F44336),
      borderColor: const Color(0xFFF44336),
      borderStrokeWidth: 2,
    ),
    CircleMarker(
      point: const LatLng(12.9280, 77.6920),
      radius: 400,
      useRadiusInMeter: true,
      color: const Color(0x66FF9800),
      borderColor: const Color(0xFFFF9800),
      borderStrokeWidth: 2,
    ),
    CircleMarker(
      point: const LatLng(28.6300, 77.2200),
      radius: 800,
      useRadiusInMeter: true,
      color: const Color(0x66F44336),
      borderColor: const Color(0xFFF44336),
      borderStrokeWidth: 2,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _loadRiskData();
    _startLiveTrackingAndAutoRouting();
  }

  @override
  void dispose() {
    _positionStream?.cancel();
    super.dispose();
  }

  Future<void> _loadRiskData() async {
    try {
      final String response =
          await rootBundle.loadString('assets/risk_interpolator.json');
      final Map<String, dynamic> data = json.decode(response);
      final List<dynamic> cells = data['cells'] ?? [];

      final List<CircleMarker> loadedMarkers = [];
      for (final cell in cells) {
        final double lat = (cell['lat'] as num).toDouble();
        final double lng = (cell['lon'] as num).toDouble();
        final List<dynamic> levels = cell['levels'] as List<dynamic>? ?? const [];
        final List<dynamic> scores = cell['scores'] as List<dynamic>? ?? const [];

        final Map<int, int> levelCounts = {};
        for (final lvl in levels) {
          final int l = (lvl as num).toInt();
          if (l < 0) continue;
          levelCounts[l] = (levelCounts[l] ?? 0) + 1;
        }

        int modalLevel = 4;
        if (levelCounts.isNotEmpty) {
          int modalCount = -1;
          levelCounts.forEach((lvl, count) {
            if (count > modalCount || (count == modalCount && lvl > modalLevel)) {
              modalLevel = lvl;
              modalCount = count;
            }
          });
        }

        double maxScore = 0.0;
        for (final s in scores) {
          final double v = (s as num).toDouble();
          if (v > maxScore) maxScore = v;
        }

        final Color color = switch (modalLevel) {
          0 => Colors.green.withValues(alpha: 0.4),
          1 => Colors.orange.withValues(alpha: 0.4),
          2 => Colors.red.withValues(alpha: 0.45),
          3 => Colors.redAccent.withValues(alpha: 0.6),
          _ => Colors.grey.withValues(alpha: 0.4),
        };

        loadedMarkers.add(
          CircleMarker(
            point: LatLng(lat, lng),
            radius: 10.0 + (maxScore.clamp(0.0, 6.0) * 2.5),
            color: color,
            useRadiusInMeter: false,
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _riskMarkers = loadedMarkers;
      });
    } catch (e) {
      debugPrint('Error loading risk data: $e');
    }
  }

  Future<void> _startLiveTrackingAndAutoRouting() async {
    if (!mounted) return;
    setState(() => _isLoading = true);

    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      if (mounted) {
        _showSnackBar('Location disabled. Using default position.');
      }
      _calculateAutoSafeRoute(_currentLocation);
      if (mounted) {
        setState(() => _isLoading = false);
      }
      return;
    }

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) {
        if (mounted) {
          _showSnackBar('Location permission denied.');
        }
        _calculateAutoSafeRoute(_currentLocation);
        if (mounted) {
          setState(() => _isLoading = false);
        }
        return;
      }
    }

    if (!mounted) return;

    try {
      final Position initialPosition = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      );
      _updateUserLocationAndRoute(initialPosition);

      _positionStream = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        ),
      ).listen((Position position) {
        _updateUserLocationAndRoute(position);
      });
    } catch (e) {
      if (mounted) {
        _showSnackBar('Unable to access GPS location: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _updateUserLocationAndRoute(Position pos) {
    if (!mounted) return;
    final userLatLng = LatLng(pos.latitude, pos.longitude);
    final speedKmh = (pos.speed * 3.6).clamp(0.0, 150.0);

    final AutoTravelMode detectedMode;
    if (speedKmh < 7.0) {
      detectedMode = AutoTravelMode.walking;
    } else if (speedKmh <= 35.0) {
      detectedMode = AutoTravelMode.riding;
    } else {
      detectedMode = AutoTravelMode.driving;
    }

    setState(() {
      _currentLocation = userLatLng;
      _currentSpeedKmh = speedKmh;
      _autoTravelMode = detectedMode;
      _autoDestination = _findNearestSafeHub(userLatLng);
    });

    _mapController.move(userLatLng, _mapController.camera.zoom);
    _calculateAutoSafeRoute(userLatLng);
  }

  LatLng _findNearestSafeHub(LatLng userLocation) {
    const Distance distance = Distance();
    LatLng nearest = _nationalSafeHubs.first;
    double minDistance = double.infinity;

    for (final hub in _nationalSafeHubs) {
      final double d = distance.as(LengthUnit.Meter, userLocation, hub);
      if (d < minDistance) {
        minDistance = d;
        nearest = hub;
      }
    }
    return nearest;
  }

  String _getOsrmProfile() {
    switch (_autoTravelMode) {
      case AutoTravelMode.walking:
        return 'foot';
      case AutoTravelMode.riding:
        return 'bike';
      case AutoTravelMode.driving:
        return 'driving';
    }
  }

  Future<void> _calculateAutoSafeRoute(LatLng origin) async {
    final destination = _autoDestination;
    final profile = _getOsrmProfile();

    final url = Uri.parse(
      'https://router.project-osrm.org/route/v1/$profile/'
      '${origin.longitude},${origin.latitude};'
      '${destination.longitude},${destination.latitude}?overview=full&geometries=geojson',
    );

    try {
      final response = await http.get(url);
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final routes = data['routes'];

        if (routes is! List || routes.isEmpty) {
          if (mounted) {
            _showSnackBar('No safe route available for the selected mode.');
          }
          return;
        }

        final route = routes.first;
        final geometry = route['geometry'];
        final coordinates = geometry['coordinates'];

        if (coordinates is! List || coordinates.isEmpty) {
          if (mounted) {
            _showSnackBar('Route data is incomplete.');
          }
          return;
        }

        final points = coordinates
            .map((coord) => LatLng(coord[1].toDouble(), coord[0].toDouble()))
            .toList();

        final score = _calculateRouteSafetyScore(points);

        if (!mounted) return;
        setState(() {
          _routePoints = points;
          _safetyScore = score;
        });
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar('Routing service error: $e');
      }
    }
  }

  double _calculateRouteSafetyScore(List<LatLng> points) {
    const Distance distance = Distance();
    double deductions = 0.0;

    for (final point in points) {
      for (final zone in _safetyHeatmapZones) {
        final double distMeters = distance.as(LengthUnit.Meter, point, zone.point);
        if (distMeters <= zone.radius) {
          final double weight = _autoTravelMode == AutoTravelMode.walking ? 1.8 : 1.2;
          deductions += weight;
        }
      }
    }

    return (100.0 - deductions).clamp(0.0, 100.0);
  }

  Color _getRouteColor() {
    if (_safetyScore >= 80.0) return Colors.green;
    if (_safetyScore >= 50.0) return Colors.orange;
    return Colors.red;
  }

  String _getModeText(AutoTravelMode mode) {
    switch (mode) {
      case AutoTravelMode.driving:
        return 'Car Mode';
      case AutoTravelMode.riding:
        return 'Scooty/Bike Mode';
      case AutoTravelMode.walking:
        return 'Walking Mode';
    }
  }

  void _onSosPressed() {
    context.go(AppRoutes.sos);
  }

  void _zoomIn() {
    _mapController.move(_mapController.camera.center, _mapController.camera.zoom + 1.0);
  }

  void _zoomOut() {
    _mapController.move(_mapController.camera.center, _mapController.camera.zoom - 1.0);
  }

  void _recenterToUser() {
    _mapController.move(_currentLocation, 15.0);
  }

  void _showSnackBar(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final tileUrl = _isDarkMode
        ? 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png'
        : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

    return Scaffold(
      appBar: ShellAppBar(
        title: 'Safe Map',
        showBackButton: false,
        actions: [
          IconButton(
            icon: Icon(_isHeatmapVisible ? Icons.blur_on : Icons.blur_off),
            tooltip: 'Toggle Risk Heatmap',
            onPressed: () => setState(() => _isHeatmapVisible = !_isHeatmapVisible),
          ),
          IconButton(
            icon: Icon(_isDarkMode ? Icons.light_mode : Icons.dark_mode),
            tooltip: 'Toggle Night Mode',
            onPressed: () => setState(() => _isDarkMode = !_isDarkMode),
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: const MapOptions(
              initialCenter: LatLng(15.30, 75.70),
              initialZoom: 6.0,
            ),
            children: [
              TileLayer(
                urlTemplate: tileUrl,
                userAgentPackageName: 'com.shadow.shadow_safety',
              ),
              if (_isHeatmapVisible) const HeatmapOverlay(),
              CircleLayer(circles: _safetyHeatmapZones),
              CircleLayer(circles: _riskMarkers),
              if (_routePoints.isNotEmpty)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _routePoints,
                      strokeWidth: 4.0,
                      color: _getRouteColor(),
                    ),
                  ],
                ),
            ],
          ),
          if (_isLoading)
            const Center(child: CircularProgressIndicator()),
          if (_isHeatmapVisible)
            const Positioned(
              left: 16,
              bottom: 16,
              child: HeatmapLegend(),
            ),
          Positioned(
            left: 16,
            top: 16,
            child: _TravelStatusCard(
              modeText: _getModeText(_autoTravelMode),
              speedKmh: _currentSpeedKmh,
              safetyScore: _safetyScore,
            ),
          ),
          Positioned(
            right: 16,
            bottom: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FloatingActionButton.small(
                  heroTag: 'zoom_in',
                  onPressed: _zoomIn,
                  child: const Icon(Icons.add),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'zoom_out',
                  onPressed: _zoomOut,
                  child: const Icon(Icons.remove),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.small(
                  heroTag: 'recenter',
                  onPressed: _recenterToUser,
                  child: const Icon(Icons.my_location),
                ),
              ],
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Align(
              alignment: Alignment.bottomCenter,
              child: FloatingActionButton.extended(
                heroTag: 'sos_fab',
                backgroundColor: Colors.redAccent,
                foregroundColor: Colors.white,
                icon: const Icon(Icons.sos),
                label: const Text('SOS'),
                onPressed: _onSosPressed,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TravelStatusCard extends StatelessWidget {
  final String modeText;
  final double speedKmh;
  final double safetyScore;

  const _TravelStatusCard({
    required this.modeText,
    required this.speedKmh,
    required this.safetyScore,
  });

  @override
  Widget build(BuildContext context) {
    final scoreColor = safetyScore >= 80.0
        ? Colors.green
        : safetyScore >= 50.0
            ? Colors.orange
            : Colors.red;
    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              modeText,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              'Speed ${speedKmh.toStringAsFixed(1)} km/h',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Route safety ',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Text(
                  '${safetyScore.toStringAsFixed(0)}/100',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: scoreColor, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}