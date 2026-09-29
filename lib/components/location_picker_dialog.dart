import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../services/location_service.dart';

class LocationPickResult {
  final String locationName;
  final double latitude;
  final double longitude;

  LocationPickResult({
    required this.locationName,
    required this.latitude,
    required this.longitude,
  });
}

class LocationPickerDialog extends StatefulWidget {
  final String? initialLocationName;
  final double? initialLatitude;
  final double? initialLongitude;

  const LocationPickerDialog({
    super.key,
    this.initialLocationName,
    this.initialLatitude,
    this.initialLongitude,
  });

  static Future<LocationPickResult?> show(
    BuildContext context, {
    String? initialLocationName,
    double? initialLatitude,
    double? initialLongitude,
  }) {
    return showDialog<LocationPickResult>(
      context: context,
      builder: (ctx) => LocationPickerDialog(
        initialLocationName: initialLocationName,
        initialLatitude: initialLatitude,
        initialLongitude: initialLongitude,
      ),
    );
  }

  @override
  State<LocationPickerDialog> createState() => _LocationPickerDialogState();
}

class _LocationPickerDialogState extends State<LocationPickerDialog> {
  final TextEditingController _searchController = TextEditingController();
  final MapController _mapController = MapController();

  LatLng? _selectedPoint;
  String _selectedName = '';
  List<LocationSearchResult> _searchResults = [];
  bool _isSearching = false;
  bool _isReverseGeocoding = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialLatitude != null && widget.initialLongitude != null) {
      _selectedPoint = LatLng(widget.initialLatitude!, widget.initialLongitude!);
      _selectedName = widget.initialLocationName ?? '';
      _searchController.text = _selectedName;
    } else {
      // Standard: Berlin Zentrum als Ausgangspunkt, falls nichts hinterlegt
      _selectedPoint = const LatLng(52.520008, 13.404954);
      if (widget.initialLocationName != null && widget.initialLocationName!.isNotEmpty) {
        _searchController.text = widget.initialLocationName!;
        _triggerSearch(widget.initialLocationName!);
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _triggerSearch(String query) async {
    if (query.trim().isEmpty) return;
    setState(() {
      _isSearching = true;
      _searchResults = [];
    });

    final results = await LocationService.instance.searchPlaces(query);

    if (mounted) {
      setState(() {
        _isSearching = false;
        _searchResults = results;
      });

      if (results.isNotEmpty) {
        final first = results.first;
        final newPoint = LatLng(first.latitude, first.longitude);
        setState(() {
          _selectedPoint = newPoint;
          _selectedName = first.displayName;
        });
        _mapController.move(newPoint, 15.0);
      }
    }
  }

  Future<void> _onMapTapped(LatLng point) async {
    setState(() {
      _selectedPoint = point;
      _isReverseGeocoding = true;
    });

    final address = await LocationService.instance.reverseGeocode(
      point.latitude,
      point.longitude,
    );

    if (mounted) {
      setState(() {
        _isReverseGeocoding = false;
        if (address != null && address.isNotEmpty) {
          _selectedName = address;
          _searchController.text = address;
        } else {
          _selectedName = '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';
          _searchController.text = _selectedName;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1E1E2E),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
          maxWidth: 600,
        ),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.only(top: 16, left: 16, right: 16, bottom: 8),
              child: Row(
                children: [
                  const Icon(Icons.add_location_alt, color: Colors.tealAccent, size: 24),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Standort auf OpenStreetMap wählen',
                      style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.grey),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // Suchfeld
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: TextField(
                controller: _searchController,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                textInputAction: TextInputAction.search,
                onSubmitted: _triggerSearch,
                decoration: InputDecoration(
                  hintText: 'Adresse, Ort oder POI suchen...',
                  hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                  prefixIcon: const Icon(Icons.search, color: Colors.tealAccent, size: 20),
                  suffixIcon: _isSearching
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.tealAccent),
                          ),
                        )
                      : IconButton(
                          icon: const Icon(Icons.arrow_forward, color: Colors.tealAccent),
                          onPressed: () => _triggerSearch(_searchController.text),
                        ),
                  filled: true,
                  fillColor: const Color(0xFF2A2A3D),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),

            // Suchergebnis-Vorschläge
            if (_searchResults.isNotEmpty)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                constraints: const BoxConstraints(maxHeight: 140),
                decoration: BoxDecoration(
                  color: const Color(0xFF2A2A3D),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white12),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _searchResults.length,
                  separatorBuilder: (_, _) => const Divider(color: Colors.white10, height: 1),
                  itemBuilder: (ctx, index) {
                    final item = _searchResults[index];
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.place, color: Colors.tealAccent, size: 18),
                      title: Text(
                        item.displayName,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        final pt = LatLng(item.latitude, item.longitude);
                        setState(() {
                          _selectedPoint = pt;
                          _selectedName = item.displayName;
                          _searchController.text = item.displayName;
                          _searchResults = [];
                        });
                        _mapController.move(pt, 15.5);
                      },
                    );
                  },
                ),
              ),

            // Hinweis zur Kartennutzung
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  const Icon(Icons.touch_app, color: Colors.white54, size: 14),
                  const SizedBox(width: 6),
                  Text(
                    _isReverseGeocoding
                        ? 'Adresse wird ermittelt...'
                        : 'Tippe auf die Karte, um den Pin zu verschieben',
                    style: TextStyle(
                      color: _isReverseGeocoding ? Colors.tealAccent : Colors.white54,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),

            // Interaktive OpenStreetMap Karte
            Expanded(
              child: Container(
                margin: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white24),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(
                    children: [
                      FlutterMap(
                        mapController: _mapController,
                        options: MapOptions(
                          initialCenter: _selectedPoint ?? const LatLng(52.52, 13.405),
                          initialZoom: 15.0,
                          onTap: (_, point) => _onMapTapped(point),
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'com.example.adlos.adlosCalendar',
                            maxZoom: 19,
                          ),
                          if (_selectedPoint != null)
                            MarkerLayer(
                              markers: [
                                Marker(
                                  point: _selectedPoint!,
                                  width: 50,
                                  height: 50,
                                  alignment: Alignment.topCenter,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(4),
                                        decoration: const BoxDecoration(
                                          color: Color(0xFFEF4444),
                                          shape: BoxShape.circle,
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black45,
                                              blurRadius: 4,
                                              offset: Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: const Icon(
                                          Icons.location_on,
                                          color: Colors.white,
                                          size: 24,
                                        ),
                                      ),
                                      Container(
                                        width: 3,
                                        height: 6,
                                        color: const Color(0xFFEF4444),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),

                      // OSM Lizenzhinweis
                      Positioned(
                        bottom: 4,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            '© OpenStreetMap contributors',
                            style: TextStyle(color: Colors.white70, fontSize: 9),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Gewählter Ort Textanzeige
            if (_selectedName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    const Icon(Icons.check_circle, color: Colors.tealAccent, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _selectedName,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),

            // Aktionen: Abbrechen / Standort übernehmen
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        side: const BorderSide(color: Colors.white24),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Abbrechen'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      icon: const Icon(Icons.check, color: Colors.white, size: 18),
                      label: const Text(
                        'Übernehmen',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                      onPressed: _selectedPoint == null
                          ? null
                          : () {
                              final name = _selectedName.isNotEmpty
                                  ? _selectedName
                                  : _searchController.text.trim();
                              Navigator.pop(
                                context,
                                LocationPickResult(
                                  locationName: name.isNotEmpty
                                      ? name
                                      : '${_selectedPoint!.latitude.toStringAsFixed(4)}, ${_selectedPoint!.longitude.toStringAsFixed(4)}',
                                  latitude: _selectedPoint!.latitude,
                                  longitude: _selectedPoint!.longitude,
                                ),
                              );
                            },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
