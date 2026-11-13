import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../core/widgets/shell_app_bar.dart';
import 'low_battery_alert.dart';

/// Full-screen picker for the SOS/low-battery ETA destination. Choose a
/// location either by searching (Nominatim) or by tapping the map — no more
/// typing raw longitude/latitude.
class DestinationPickerScreen extends StatefulWidget {
  const DestinationPickerScreen({super.key, this.initial});

  final DestinationPin? initial;

  @override
  State<DestinationPickerScreen> createState() => _DestinationPickerScreenState();
}

class _PlaceResult {
  const _PlaceResult({required this.label, required this.point});

  final String label;
  final LatLng point;
}

class _DestinationPickerScreenState extends State<DestinationPickerScreen> {
  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _labelController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  LatLng? _selected;
  String _label = '';
  List<_PlaceResult> _placeSuggestions = [];
  bool _showSuggestions = false;
  bool _searchingPlaces = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _selected = LatLng(initial.latitude, initial.longitude);
      _label = (initial.label?.isNotEmpty ?? false) ? initial.label! : '';
      _searchController.text = _label;
      _labelController.text = _label;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _labelController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _searchPlaces(String q) async {
    if (q.trim().isEmpty) {
      setState(() => _showSuggestions = false);
      return;
    }
    setState(() => _searchingPlaces = true);

    try {
      final url = Uri.parse(
        'https://nominatim.openstreetmap.org/search?format=json'
        '&limit=6&addressdetails=0&q=${Uri.encodeQueryComponent(q)}',
      );
      final response = await http.get(url, headers: const {
        'User-Agent': 'shadow_safety_app (personal safety app)',
      });
      if (response.statusCode != 200) {
        if (mounted) setState(() => _showSuggestions = false);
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
    } catch (_) {
      if (mounted) setState(() => _showSuggestions = false);
    } finally {
      if (mounted) setState(() => _searchingPlaces = false);
    }
  }

  void _selectPlace(_PlaceResult result) {
    _searchFocus.unfocus();
    setState(() {
      _selected = result.point;
      _label = result.label;
      _searchController.text = result.label;
      _labelController.text = result.label;
      _showSuggestions = false;
      _placeSuggestions = [];
    });
    _mapController.move(result.point, math.max(_mapController.camera.zoom, 14.0));
  }

  void _onMapTap(LatLng point) {
    _searchFocus.unfocus();
    setState(() {
      _selected = point;
      _label = 'Selected location';
      _searchController.text =
          '${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}';
      _showSuggestions = false;
    });
  }

  void _confirm() {
    final point = _selected;
    if (point == null) return;
    Navigator.of(context).pop(
      DestinationPin(
        latitude: point.latitude,
        longitude: point.longitude,
        label: _label.isEmpty ? null : _label,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final tileUrl = isDark
        ? 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png'
        : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

    return Scaffold(
      appBar: const ShellAppBar(
        title: 'Set destination',
        subtitle: 'Used for your journey ETA',
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _selected ?? const LatLng(15.30, 75.70),
              initialZoom: _selected == null ? 6.0 : 14.0,
              onTap: (_, point) => _onMapTap(point),
            ),
            children: [
              TileLayer(
                urlTemplate: tileUrl,
                userAgentPackageName: 'com.shadow.shadow_safety',
              ),
              if (_selected case final LatLng point?)
                MarkerLayer(
                  markers: [
                    Marker(
                      point: point,
                      width: 44,
                      height: 44,
                      alignment: Alignment.topCenter,
                      child: const Icon(
                        Icons.location_on,
                        color: Colors.red,
                        size: 44,
                      ),
                    ),
                  ],
                ),
            ],
          ),
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Column(
              children: [
                TextField(
                  controller: _searchController,
                  focusNode: _searchFocus,
                  onChanged: _searchPlaces,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search for a location',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchingPlaces
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : (_searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {
                                    _showSuggestions = false;
                                    _placeSuggestions = [];
                                  });
                                },
                              )
                            : null),
                    filled: true,
                    fillColor: theme.colorScheme.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(28),
                    ),
                  ),
                ),
                if (_showSuggestions)
                  Card(
                    margin: const EdgeInsets.only(top: 4),
                    elevation: 4,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _placeSuggestions.length,
                        itemBuilder: (context, i) {
                          final result = _placeSuggestions[i];
                          return ListTile(
                            leading: const Icon(Icons.place_outlined),
                            title: Text(
                              result.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => _selectPlace(result),
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Card(
              elevation: 4,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _selected == null
                          ? 'Search or tap the map to choose a destination.'
                          : '${_selected!.latitude.toStringAsFixed(5)}, '
                              '${_selected!.longitude.toStringAsFixed(5)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _labelController,
                      enabled: _selected != null,
                      decoration: const InputDecoration(
                        labelText: 'Label (e.g. Home)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      onChanged: (v) => _label = v.trim(),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _selected == null ? null : _confirm,
                        icon: const Icon(Icons.check),
                        label: const Text('Use this location'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}