import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../core/widgets/shell_app_bar.dart';
import '../safety/risk/corridor_monitor.dart';
import '../safety/risk/risk_data_store.dart';
import '../safety/risk/safe_route_service.dart';
import 'heatmap_overlay.dart';

/// One geocoded search result (nominatim).
class _PlaceResult {
  const _PlaceResult({required this.label, required this.point});

  final String label;
  final LatLng point;
}

String _formatDistanceKm(double distanceKm) => distanceKm < 1
    ? '${(distanceKm * 1000).round()} m'
    : '${distanceKm.toStringAsFixed(1)} km';

/// One route returned by the routing engine, scored against the risk grid.
///
/// [id] and the rich summary fields (max/dominant level, per-level counts,
/// sample count) come from the integrate-asmitha-data route scorer; they
/// default to empty/unknown on the legacy fallback path where no risk
/// data was loaded yet.
class _ScoredRoute {
  _ScoredRoute({
    required this.id,
    required this.points,
    required this.safetyScore,
    required this.distanceKm,
    required this.durationSec,
    this.maxLevel,
    this.dominantLevel,
    this.levelCounts = const {},
    this.sampleCount = 0,
  });

  final String id;
  final List<LatLng> points;
  final double safetyScore;
  final double distanceKm;
  final double durationSec;
  final int? maxLevel;
  final int? dominantLevel;
  final Map<int, int> levelCounts;
  final int sampleCount;

  Color get color {
    if (safetyScore >= 80.0) return Colors.green;
    if (safetyScore >= 50.0) return Colors.orange;
    return Colors.red;
  }

  String get maxLevelLabel =>
      maxLevel == null ? 'Unknown' : RiskSample.levelKeys[maxLevel!];

  String get dominantLevelLabel =>
      dominantLevel == null ? 'Unknown' : RiskSample.levelKeys[dominantLevel!];

  int countFor(int level) => levelCounts[level] ?? 0;

  String get summaryLabel {
    final score = 'Safe ${safetyScore.toStringAsFixed(0)}/100';
    return '$score • ${_formatDistanceKm(distanceKm)} • '
        '${_formatDuration(durationSec)}';
  }
}

String _formatDuration(double sec) {
  if (sec >= 3600) {
    final h = (sec / 3600).floor();
    final m = ((sec % 3600) / 60).round();
    return '$h h $m m';
  }
  return '${(sec / 60).ceil()} min';
}

/// Safe-map tab: live GPS tracking with automatic travel-mode detection,
/// crime-risk heatmap overlay, Google-Maps style destination search and
/// safest-route routing, and one-tap SOS.
class MapScreen extends StatefulWidget {
  static const route = '/map';

  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

enum AutoTravelMode { driving, riding, walking }

class _MapScreenState extends State<MapScreen> {
  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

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

  // ---- User-set destination (Google-Maps style) --------------------------
  LatLng? _destination;
  String _destinationLabel = '';
  bool _hasCustomDestination = false;
  List<_PlaceResult> _placeSuggestions = [];
  bool _showSuggestions = false;
  bool _searchingPlaces = false;
  List<_ScoredRoute> _routeCandidates = [];
  int _selectedRouteIndex = 0;
  int _routeRequestSeq = 0;
  DateTime _lastRouteAt = DateTime.fromMillisecondsSinceEpoch(0);

  // ---- Risk scoring backend ----------------------------------------------
  final RiskDataStore _riskStore = RiskDataStore();
  RouteRiskService? _riskService;

  // Corridor/geofence monitoring (from integrate-asmitha-data): watches the
  // live position against the selected route and the risk grid.
  final CorridorMonitor _corridorMonitor = CorridorMonitor();
  CorridorMonitorStatus _corridorStatus = CorridorMonitorStatus.unknown;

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
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _loadRiskData() async {
    try {
      final String response = await rootBundle.loadString(
        'assets/risk_interpolator.json',
      );
      // Feed the same risk grid to the route scorer so heatmap and routing
      // agree on where danger is.
      _riskStore.ingestDatasetJson(response);
      _riskService = RouteRiskService(store: _riskStore);

      final Map<String, dynamic> data = json.decode(response);
      final List<dynamic> cells = data['cells'] ?? [];

      final List<CircleMarker> loadedMarkers = [];
      for (final cell in cells) {
        final double lat = (cell['lat'] as num).toDouble();
        final double lng = (cell['lon'] as num).toDouble();
        final List<dynamic> levels =
            cell['levels'] as List<dynamic>? ?? const [];
        final List<dynamic> scores =
            cell['scores'] as List<dynamic>? ?? const [];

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
            if (count > modalCount ||
                (count == modalCount && lvl > modalLevel)) {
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
      // Routes calculated before the risk data finished loading were
      // scored with the legacy heuristic — rescore them now (branch-style).
      unawaited(_rescoreCurrentRoute());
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
      _routeToDestinationOrHub(_currentLocation);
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
        _routeToDestinationOrHub(_currentLocation);
        if (mounted) {
          setState(() => _isLoading = false);
        }
        return;
      }
    }

    if (!mounted) return;

    try {
      final Position initialPosition = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      _updateUserLocationAndRoute(initialPosition);

      _positionStream =
          Geolocator.getPositionStream(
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
      if (!_hasCustomDestination) {
        _autoDestination = _findNearestSafeHub(userLatLng);
      }
    });

    _mapController.move(userLatLng, _mapController.camera.zoom);
    _routeToDestinationOrHub(userLatLng);
    _updateCorridorStatus(userLatLng);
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

  /// Routes to the user's chosen destination, or the nearest safe hub when no
  /// destination has been picked. Throttled so the OSRM API is not hammered on
  /// every GPS tick.
  void _routeToDestinationOrHub(LatLng origin) {
    final target = _destination ?? _autoDestination;
    final now = DateTime.now();
    if (now.difference(_lastRouteAt) < const Duration(seconds: 12) &&
        _routeCandidates.isNotEmpty) {
      return;
    }
    _lastRouteAt = now;
    _calculateSafeRoute(origin, target);
  }

  Future<void> _calculateSafeRoute(LatLng origin, LatLng destination) async {
    final seq = ++_routeRequestSeq;
    if (mounted) {
      setState(() => _isLoading = true);
    }

    final url = Uri.parse(
      'https://router.project-osrm.org/route/v1/${_getOsrmProfile()}/'
      '${origin.longitude},${origin.latitude};'
      '${destination.longitude},${destination.latitude}'
      '?overview=full&geometries=geojson&alternatives=3',
    );

    try {
      final response = await http.get(url);
      if (seq != _routeRequestSeq) return;
      if (response.statusCode != 200) {
        if (mounted) {
          _showSnackBar('Routing service error (${response.statusCode}).');
        }
        return;
      }

      final data = json.decode(response.body);
      final routes = data['routes'];

      if (routes is! List || routes.isEmpty) {
        if (mounted) {
          _showSnackBar('No route available for the selected mode.');
        }
        return;
      }

      final List<_ScoredRoute> candidates = [];
      for (var i = 0; i < routes.length; i++) {
        final route = routes[i];
        final geometry = route['geometry'] as Map<String, dynamic>?;
        final coordinates =
            geometry?['coordinates'] as List<dynamic>? ?? const [];

        if (coordinates.isEmpty) continue;

        final points = coordinates
            .map((coord) => LatLng(coord[1].toDouble(), coord[0].toDouble()))
            .toList();

        final distanceKm =
            ((route['distance'] as num?)?.toDouble() ?? 0) / 1000;
        final durationSec = (route['duration'] as num?)?.toDouble() ?? 0;

        double score;
        int? maxLevel;
        int? dominantLevel;
        Map<int, int> levelCounts = const {};
        var sampleCount = 0;
        final service = _riskService;
        if (service != null && _riskStore.cellCount > 0) {
          final result = await service.scoreRoute([
            for (final p in points) (p.latitude, p.longitude),
          ]);
          score = result.safetyScore;
          maxLevel = result.maxLevel;
          dominantLevel = result.dominantLevel;
          levelCounts = result.levelCounts;
          sampleCount = result.sampleCount;
        } else {
          // No risk grid loaded yet — fall back to the local zone heuristic.
          // _rescoreCurrentRoute() re-scores properly once data loads.
          score = _calculateRouteSafetyScore(points);
        }
        if (seq != _routeRequestSeq) return;

        candidates.add(
          _ScoredRoute(
            id: 'R${i + 1}',
            points: points,
            safetyScore: score,
            distanceKm: distanceKm,
            durationSec: durationSec,
            maxLevel: maxLevel,
            dominantLevel: dominantLevel,
            levelCounts: levelCounts,
            sampleCount: sampleCount,
          ),
        );
      }

      if (candidates.isEmpty) {
        if (mounted) _showSnackBar('Route data is incomplete.');
        return;
      }

      // Safest route first (branch ranking: safety, then lower max risk,
      // then shorter duration).
      candidates.sort(_compareScoredRoutes);

      if (!mounted) return;
      setState(() {
        _routeCandidates = candidates;
        _selectedRouteIndex = 0;
        _routePoints = candidates.first.points;
        _safetyScore = candidates.first.safetyScore;

        // Open the map to fit the whole journey.
        _fitToPoints([origin, destination]);
      });
      _updateCorridorStatus(_currentLocation);
    } catch (e) {
      if (seq == _routeRequestSeq && mounted) {
        _showSnackBar('Routing service error: $e');
      }
    } finally {
      if (seq == _routeRequestSeq && mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _fitToPoints(List<LatLng> points) {
    var minLat = points.first.latitude;
    var maxLat = points.first.latitude;
    var minLng = points.first.longitude;
    var maxLng = points.first.longitude;
    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    final center = LatLng((minLat + maxLat) / 2, (minLng + maxLng) / 2);

    // Approximate zoom from the bounding box (latitude dominates in ratio).
    final latSpan = (maxLat - minLat).abs();
    final lngSpan = (maxLng - minLng).abs();
    final span = latSpan > lngSpan ? latSpan : lngSpan;
    if (span <= 0) {
      _mapController.move(center, 14.0);
      return;
    }
    // 360 / span with a clamp, so very short trips don't over-zoom the tiles.
    final zoom = (math.log(360.0 / span) / math.ln2 - 0.5).clamp(4.0, 17.0);
    _mapController.move(center, zoom);
  }

  double _calculateRouteSafetyScore(List<LatLng> points) {
    const Distance distance = Distance();
    double deductions = 0.0;

    for (final point in points) {
      for (final zone in _safetyHeatmapZones) {
        final double distMeters = distance.as(
          LengthUnit.Meter,
          point,
          zone.point,
        );
        if (distMeters <= zone.radius) {
          final double weight = _autoTravelMode == AutoTravelMode.walking
              ? 1.8
              : 1.2;
          deductions += weight;
        }
      }
    }

    return (100.0 - deductions).clamp(0.0, 100.0);
  }

  /// Route ranking from integrate-asmitha-data: safest first, then lower
  /// maximum risk level, then shorter duration.
  static int _compareScoredRoutes(_ScoredRoute a, _ScoredRoute b) {
    final bySafety = b.safetyScore.compareTo(a.safetyScore);
    if (bySafety != 0) return bySafety;
    final byMax = (a.maxLevel ?? -1).compareTo(b.maxLevel ?? -1);
    if (byMax != 0) return byMax;
    return a.durationSec.compareTo(b.durationSec);
  }

  /// Re-scores already-calculated candidates once risk data is available,
  /// preserving the user's selected route by id (branch behaviour).
  Future<void> _rescoreCurrentRoute() async {
    final service = _riskService;
    if (service == null || _routeCandidates.isEmpty) return;
    final selectedId = _routeCandidates[_selectedRouteIndex].id;

    final rescored = <_ScoredRoute>[];
    for (final candidate in _routeCandidates) {
      final result = await service.scoreRoute([
        for (final p in candidate.points) (p.latitude, p.longitude),
      ]);
      rescored.add(
        _ScoredRoute(
          id: candidate.id,
          points: candidate.points,
          safetyScore: result.safetyScore,
          distanceKm: candidate.distanceKm,
          durationSec: candidate.durationSec,
          maxLevel: result.maxLevel,
          dominantLevel: result.dominantLevel,
          levelCounts: result.levelCounts,
          sampleCount: result.sampleCount,
        ),
      );
    }
    if (!mounted) return;

    rescored.sort(_compareScoredRoutes);
    var newIndex = rescored.indexWhere((r) => r.id == selectedId);
    if (newIndex < 0) newIndex = 0;
    setState(() {
      _routeCandidates = rescored;
      _selectedRouteIndex = newIndex;
      _routePoints = rescored[newIndex].points;
      _safetyScore = rescored[newIndex].safetyScore;
    });
    _updateCorridorStatus(_currentLocation);
  }

  /// Geofence/corridor check at [location] against the selected route;
  /// shows a snackbar when the monitor emits a new alert.
  void _updateCorridorStatus(LatLng location) {
    final status = _corridorMonitor.evaluate(
      lat: location.latitude,
      lon: location.longitude,
      route: [for (final p in _routePoints) (p.latitude, p.longitude)],
      store: _riskStore,
    );
    if (!mounted) return;
    setState(() => _corridorStatus = status);
    if (status.alertKind != null) {
      _showSnackBar(status.message);
    }
  }

  // ---- Destination search & selection -------------------------------------

  Future<void> _searchPlaces(String query) async {
    final q = query.trim();
    if (q.isEmpty) {
      setState(() {
        _placeSuggestions = [];
        _showSuggestions = false;
      });
      return;
    }
    setState(() => _searchingPlaces = true);

    try {
      final url = Uri.parse(
        'https://nominatim.openstreetmap.org/search?format=json'
        '&limit=6&addressdetails=0&q=${Uri.encodeQueryComponent(q)}',
      );
      final response = await http.get(
        url,
        headers: const {
          'User-Agent': 'shadow_safety_app (personal safety app)',
        },
      );
      if (response.statusCode != 200) {
        if (mounted) _showSnackBar('Search service unavailable.');
        return;
      }
      final list = json.decode(response.body) as List<dynamic>;
      final results = <_PlaceResult>[
        for (final e in list)
          _PlaceResult(
            label: (e['display_name'] as String?) ?? 'Unknown place',
            point: LatLng(
              double.parse(e['lat'].toString()),
              double.parse(e['lon'].toString()),
            ),
          ),
      ];
      if (!mounted) return;
      setState(() {
        _placeSuggestions = results;
        _showSuggestions = results.isNotEmpty;
      });
    } catch (e) {
      if (mounted) _showSnackBar('Search error: $e');
    } finally {
      if (mounted) setState(() => _searchingPlaces = false);
    }
  }

  Future<void> _setDestination(LatLng dest, {String label = ''}) async {
    _searchFocus.unfocus();
    setState(() {
      _destination = dest;
      _destinationLabel = label.isNotEmpty ? label : 'Selected location';
      _hasCustomDestination = true;
      _showSuggestions = false;
      _placeSuggestions = [];
      _searchController.text = _destinationLabel;
      _selectedRouteIndex = 0;
    });
    await _calculateSafeRoute(_currentLocation, dest);
  }

  void _clearDestination() {
    _searchController.clear();
    setState(() {
      _destination = null;
      _destinationLabel = '';
      _hasCustomDestination = false;
      _showSuggestions = false;
      _placeSuggestions = [];
      _selectedRouteIndex = 0;
      _routeCandidates = [];
      _routePoints = [];
    });
    _routeToDestinationOrHub(_currentLocation);
  }

  void _selectRoute(int index) {
    if (index < 0 || index >= _routeCandidates.length) return;
    setState(() {
      _selectedRouteIndex = index;
      final route = _routeCandidates[index];
      _routePoints = route.points;
      _safetyScore = route.safetyScore;
    });
    _updateCorridorStatus(_currentLocation);
  }

  void _onMapLongPress(TapPosition tapPosition, LatLng point) {
    _setDestination(point);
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
    _mapController.move(
      _mapController.camera.center,
      _mapController.camera.zoom + 1.0,
    );
  }

  void _zoomOut() {
    _mapController.move(
      _mapController.camera.center,
      _mapController.camera.zoom - 1.0,
    );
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
        subtitle: 'Risk-aware routes and safety heatmap',
        actions: [
          IconButton(
            icon: Icon(_isHeatmapVisible ? Icons.blur_on : Icons.blur_off),
            tooltip: 'Toggle Risk Heatmap',
            onPressed: () =>
                setState(() => _isHeatmapVisible = !_isHeatmapVisible),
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
            options: MapOptions(
              initialCenter: const LatLng(15.30, 75.70),
              initialZoom: 6.0,
              onLongPress: _onMapLongPress,
            ),
            children: [
              TileLayer(
                urlTemplate: tileUrl,
                userAgentPackageName: 'com.shadow.shadow_safety',
              ),
              if (_isHeatmapVisible) const HeatmapOverlay(),
              CircleLayer(circles: _safetyHeatmapZones),
              CircleLayer(circles: _riskMarkers),
              if (_routeCandidates.length > 1)
                PolylineLayer(
                  polylines: [
                    for (var i = 0; i < _routeCandidates.length; i++)
                      if (i != _selectedRouteIndex)
                        Polyline(
                          points: _routeCandidates[i].points,
                          strokeWidth: 4.0,
                          color: _isDarkMode
                              ? Colors.white54
                              : Colors.grey.withValues(alpha: 0.6),
                        ),
                  ],
                ),
              if (_routePoints.isNotEmpty)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: _routePoints,
                      strokeWidth: 5.0,
                      color: _safetyScore >= 80.0
                          ? Colors.green
                          : _safetyScore >= 50.0
                          ? Colors.orange
                          : Colors.red,
                    ),
                  ],
                ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: _currentLocation,
                    width: 34,
                    height: 34,
                    alignment: Alignment.topCenter,
                    child: Container(
                      decoration: const BoxDecoration(
                        color: Colors.blue,
                        shape: BoxShape.circle,
                        border: Border.fromBorderSide(
                          BorderSide(color: Colors.white, width: 3),
                        ),
                      ),
                    ),
                  ),
                  if (_destination case final LatLng dest?)
                    Marker(
                      point: dest,
                      width: 40,
                      height: 40,
                      alignment: Alignment.topCenter,
                      child: const Icon(
                        Icons.location_on,
                        color: Colors.red,
                        size: 40,
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (_isLoading) const Center(child: CircularProgressIndicator()),
          _DestinationSearchBar(
            controller: _searchController,
            focusNode: _searchFocus,
            searching: _searchingPlaces,
            suggestions: _placeSuggestions,
            showSuggestions: _showSuggestions,
            hasDestination: _hasCustomDestination,
            destinationLabel: _destinationLabel,
            isDarkMode: _isDarkMode,
            onChanged: _searchPlaces,
            onSelected: (result) =>
                _setDestination(result.point, label: result.label),
            onClear: _clearDestination,
            onTapMap: () {
              _searchFocus.unfocus();
              if (mounted) setState(() => _showSuggestions = false);
            },
          ),
          if (_isHeatmapVisible)
            const Positioned(left: 16, bottom: 16, child: HeatmapLegend()),
          // Hidden while destination suggestions are open — the (now taller)
          // card sits right where the suggestion list drops down and would
          // cover the address options.
          if (!_showSuggestions)
            Positioned(
              left: 16,
              top: 76,
              child: RepaintBoundary(
                child: _TravelStatusCard(
                  modeText: _getModeText(_autoTravelMode),
                  speedKmh: _currentSpeedKmh,
                  safetyScore: _safetyScore,
                  maxLevelLabel: _routeCandidates.isEmpty
                      ? null
                      : _routeCandidates[_selectedRouteIndex].maxLevelLabel,
                  dominantLevelLabel: _routeCandidates.isEmpty
                      ? null
                      : _routeCandidates[_selectedRouteIndex]
                            .dominantLevelLabel,
                  sampleCount: _routeCandidates.isEmpty
                      ? 0
                      : _routeCandidates[_selectedRouteIndex].sampleCount,
                  levelCounts: _routeCandidates.isEmpty
                      ? const {}
                      : _routeCandidates[_selectedRouteIndex].levelCounts,
                  corridorStatus: _corridorStatus,
                  showCorridor: _routePoints.isNotEmpty,
                ),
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
          if (_hasCustomDestination && _routeCandidates.isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              bottom: 96,
              child: _RouteInfoCard(
                destinationLabel: _destinationLabel,
                options: _routeCandidates,
                selectedIndex: _selectedRouteIndex,
                onSelect: _selectRoute,
                onClear: _clearDestination,
                isDarkMode: _isDarkMode,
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
          // Tap-away layer to close the suggestion list.
          if (_showSuggestions)
            Positioned.fill(
              child: GestureDetector(
                onTap: () {
                  _searchFocus.unfocus();
                  setState(() => _showSuggestions = false);
                },
                child: const SizedBox.expand(),
              ),
            ),
        ],
      ),
    );
  }
}

/// Top destination search bar with live suggestions.
class _DestinationSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool searching;
  final List<_PlaceResult> suggestions;
  final bool showSuggestions;
  final bool hasDestination;
  final String destinationLabel;
  final bool isDarkMode;
  final ValueChanged<String> onChanged;
  final ValueChanged<_PlaceResult> onSelected;
  final VoidCallback onClear;
  final VoidCallback onTapMap;

  const _DestinationSearchBar({
    required this.controller,
    required this.focusNode,
    required this.searching,
    required this.suggestions,
    required this.showSuggestions,
    required this.hasDestination,
    required this.destinationLabel,
    required this.isDarkMode,
    required this.onChanged,
    required this.onSelected,
    required this.onClear,
    required this.onTapMap,
  });

  @override
  Widget build(BuildContext context) {
    final surface = isDarkMode ? AppColors.surfaceDark : Colors.white;
    final onSurface = isDarkMode
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;

    return Positioned(
      left: 16,
      right: 16,
      top: 10,
      child: Material(
        elevation: 3,
        borderRadius: BorderRadius.circular(AppRadius.md),
        color: surface,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const SizedBox(width: 12),
                Icon(Icons.search, color: onSurface.withValues(alpha: 0.6)),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    textCapitalization: TextCapitalization.words,
                    onChanged: onChanged,
                    onTap: () => onTapMap(),
                    onSubmitted: (value) {
                      if (suggestions.isNotEmpty) {
                        onSelected(suggestions.first);
                      }
                    },
                    style: TextStyle(color: onSurface),
                    decoration: InputDecoration(
                      hintText: 'Search destination',
                      hintStyle: TextStyle(
                        color: onSurface.withValues(alpha: 0.5),
                      ),
                      border: InputBorder.none,
                      filled: false,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                if (searching)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: onSurface.withValues(alpha: 0.6),
                      ),
                    ),
                  )
                else if (hasDestination || controller.text.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear destination',
                    icon: const Icon(Icons.close),
                    color: onSurface.withValues(alpha: 0.7),
                    onPressed: () => onClear(),
                  ),
                const SizedBox(width: 8),
              ],
            ),
            if (showSuggestions)
              Divider(height: 1, color: onSurface.withValues(alpha: 0.15)),
            if (showSuggestions)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: suggestions.length,
                  itemBuilder: (context, index) {
                    final result = suggestions[index];
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.place_outlined, size: 20),
                      title: Text(
                        result.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: onSurface),
                      ),
                      onTap: () => onSelected(result),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Bottom card showing the selected route summary plus the ranked route
/// options (safer first, tappable — from integrate-asmitha-data).
class _RouteInfoCard extends StatelessWidget {
  final String destinationLabel;
  final List<_ScoredRoute> options;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onClear;
  final bool isDarkMode;

  const _RouteInfoCard({
    required this.destinationLabel,
    required this.options,
    required this.selectedIndex,
    required this.onSelect,
    required this.onClear,
    required this.isDarkMode,
  });

  _ScoredRoute get _selected => options[selectedIndex];

  @override
  Widget build(BuildContext context) {
    final surface = isDarkMode ? AppColors.surfaceDark : Colors.white;
    final onSurface = isDarkMode
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;
    final selected = _selected;

    return Material(
      elevation: 4,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      color: surface,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.flag, color: selected.color),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        destinationLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.titleSmall.copyWith(
                          color: onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        selected.summaryLabel,
                        style: TextStyle(fontSize: 12, color: onSurface),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Clear destination',
                  icon: const Icon(Icons.close, size: 18),
                  color: onSurface.withValues(alpha: 0.7),
                  onPressed: onClear,
                ),
              ],
            ),
            if (options.length > 1) ...[
              const SizedBox(height: 8),
              Text(
                'Route options (safer first)',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: onSurface,
                ),
              ),
              const SizedBox(height: 4),
              for (var i = 0; i < options.length && i < 3; i++)
                _RouteOptionTile(
                  option: options[i],
                  selected: i == selectedIndex,
                  textColor: onSurface,
                  onTap: () => onSelect(i),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One ranked route option row (branch tile): id, score, distance,
/// duration and maximum risk level; tappable to select.
class _RouteOptionTile extends StatelessWidget {
  const _RouteOptionTile({
    required this.option,
    required this.selected,
    required this.textColor,
    required this.onTap,
  });

  final _ScoredRoute option;
  final bool selected;
  final Color textColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = option.color;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? color : textColor.withValues(alpha: 0.15),
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle : Icons.route,
              size: 14,
              color: color,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${option.id}  ${option.safetyScore.toStringAsFixed(0)}  '
                '${_formatDistanceKm(option.distanceKm)}  '
                '${_formatDuration(option.durationSec)}',
                style: TextStyle(fontSize: 11, color: textColor),
              ),
            ),
            Text(
              option.maxLevelLabel,
              style: TextStyle(
                fontSize: 10,
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Corridor status strip (branch banner): off-route / risk-zone state with
/// distance from the planned route and the current zone label.
class _CorridorStatusBanner extends StatelessWidget {
  const _CorridorStatusBanner({required this.status});

  final CorridorMonitorStatus status;

  @override
  Widget build(BuildContext context) {
    final Color color;
    final IconData icon;
    if (!status.isOnRoute) {
      color = Colors.red;
      icon = Icons.alt_route;
    } else if (status.currentRiskLevel == 3) {
      color = const Color(0xFFB71C1C);
      icon = Icons.warning_amber_rounded;
    } else if (status.currentRiskLevel == 2) {
      color = Colors.deepOrange;
      icon = Icons.warning_amber_rounded;
    } else {
      color = Colors.green;
      icon = Icons.verified_user;
    }

    final distanceText = status.distanceFromRouteMeters > 0
        ? ' (${status.distanceFromRouteMeters.toStringAsFixed(0)} m)'
        : '';
    // No width: double.infinity here: this banner sits in a loose-width
    // Positioned card, where an infinite width breaks Flex layout of the
    // whole card (Row below already expands to the available width).
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      // Flexible (not Expanded) + min main axis: this banner lives inside a
      // Visibility(maintainSize: false), which lays hidden children out
      // with unbounded width — an Expanded child can never be sized there
      // and silently collapses the whole banner on-device.
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '${status.message}$distanceText  Zone: ${status.riskLabel}',
              style: TextStyle(
                fontSize: 10,
                color: color,
                fontWeight: FontWeight.w600,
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

  // Rich route-risk summary (integrate-asmitha-data): shown when a scored
  // route exists; null/zero on the legacy fallback path.
  final String? maxLevelLabel;
  final String? dominantLevelLabel;
  final int sampleCount;
  final Map<int, int> levelCounts;

  // Corridor monitoring banner (integrate-asmitha-data).
  final CorridorMonitorStatus corridorStatus;
  final bool showCorridor;

  const _TravelStatusCard({
    required this.modeText,
    required this.speedKmh,
    required this.safetyScore,
    this.maxLevelLabel,
    this.dominantLevelLabel,
    this.sampleCount = 0,
    this.levelCounts = const {},
    this.corridorStatus = CorridorMonitorStatus.unknown,
    this.showCorridor = false,
  });

  int _countFor(int level) => levelCounts[level] ?? 0;

  @override
  Widget build(BuildContext context) {
    final scoreColor = safetyScore >= 80.0
        ? Colors.green
        : safetyScore >= 50.0
        ? Colors.orange
        : Colors.red;
    final bodySmall = Theme.of(context).textTheme.bodySmall;
    return Card(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(modeText, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text('Speed ${speedKmh.toStringAsFixed(1)} km/h', style: bodySmall),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Route safety ', style: bodySmall),
                Text(
                  '${safetyScore.toStringAsFixed(0)}/100',
                  style: bodySmall?.copyWith(
                    color: scoreColor,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            // Always-present subtrees toggled with Visibility (stable element
            // tree): conditionally inserting these children when the route
            // calculation landed made them paint at the card top on-device.
            Visibility(
              visible: sampleCount > 0,
              maintainSize: false,
              maintainAnimation: true,
              maintainState: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 4),
                  Text(
                    'Max risk: ${maxLevelLabel ?? 'Unknown'}  '
                    'Dominant: ${dominantLevelLabel ?? 'Unknown'}',
                    style: bodySmall,
                  ),
                  Text(
                    'Samples: $sampleCount  '
                    'C:${_countFor(3)} H:${_countFor(2)} '
                    'M:${_countFor(1)} L:${_countFor(0)}',
                    style: bodySmall,
                  ),
                ],
              ),
            ),
            Visibility(
              visible: showCorridor,
              maintainSize: false,
              maintainAnimation: true,
              maintainState: true,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _CorridorStatusBanner(status: corridorStatus),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
