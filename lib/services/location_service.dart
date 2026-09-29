import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

class LocationSearchResult {
  final String displayName;
  final double latitude;
  final double longitude;
  final String? type;

  LocationSearchResult({
    required this.displayName,
    required this.latitude,
    required this.longitude,
    this.type,
  });

  factory LocationSearchResult.fromJson(Map<String, dynamic> json) {
    return LocationSearchResult(
      displayName: json['display_name']?.toString() ?? '',
      latitude: double.tryParse(json['lat']?.toString() ?? '0') ?? 0.0,
      longitude: double.tryParse(json['lon']?.toString() ?? '0') ?? 0.0,
      type: json['type']?.toString(),
    );
  }
}

class LocationService {
  LocationService._();
  static final LocationService instance = LocationService._();

  static const String _userAgent = 'AdlosCal/1.0 (info@adlos.app)';

  /// Sucht Adressen und Orte über die OpenStreetMap Nominatim API
  Future<List<LocationSearchResult>> searchPlaces(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.length < 2) return [];

    try {
      final uri = Uri.parse(
        'https://nominatim.openstreetmap.org/search?q=${Uri.encodeComponent(cleanQuery)}&format=json&addressdetails=1&limit=6&accept-language=de',
      );

      final response = await http.get(uri, headers: {
        'User-Agent': _userAgent,
      }).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final List<dynamic> data = jsonDecode(response.body);
        return data
            .map((item) => LocationSearchResult.fromJson(item as Map<String, dynamic>))
            .where((res) => res.latitude != 0.0 && res.longitude != 0.0)
            .toList();
      }
    } catch (e) {
      debugPrint('Fehler bei OpenStreetMap-Ortssuche: $e');
    }
    return [];
  }

  /// Ermittelt die lesbare Adresse anhand von Koordinaten (Reverse Geocoding)
  Future<String?> reverseGeocode(double lat, double lon) async {
    try {
      final uri = Uri.parse(
        'https://nominatim.openstreetmap.org/reverse?lat=$lat&lon=$lon&format=json&accept-language=de',
      );

      final response = await http.get(uri, headers: {
        'User-Agent': _userAgent,
      }).timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final Map<String, dynamic> data = jsonDecode(response.body);
        return data['display_name']?.toString();
      }
    } catch (e) {
      debugPrint('Fehler bei OpenStreetMap Reverse-Geocoding: $e');
    }
    return null;
  }

  /// Berechnet direkt die Route zum Ziel (bevorzugt installierte OSM-Apps, sonst System-Navi)
  Future<bool> startRouteNavigation({
    required double latitude,
    required double longitude,
    String? title,
  }) async {
    // 1. Prüfe auf OpenStreetMap Apps (OsmAnd)
    // OsmAnd Navigations-URL
    final osmandNavUri = Uri.parse('osmandmaps://navigate?lat=$latitude&lon=$longitude');
    if (await canLaunchUrl(osmandNavUri)) {
      final launched = await launchUrl(osmandNavUri, mode: LaunchMode.externalApplication);
      if (launched) return true;
    }

    // 2. Prüfe auf Organic Maps (beliebte OSM Offline-Navi-App)
    final omRouteUri = Uri.parse('om://route?daddr=$latitude,$longitude');
    if (await canLaunchUrl(omRouteUri)) {
      final launched = await launchUrl(omRouteUri, mode: LaunchMode.externalApplication);
      if (launched) return true;
    }

    // 3. Wenn auf iOS: Apple Maps Route oder Google Maps
    if (!kIsWeb && Platform.isIOS) {
      final appleMapsUri = Uri.parse('maps://?daddr=$latitude,$longitude&dirflg=d');
      if (await canLaunchUrl(appleMapsUri)) {
        final launched = await launchUrl(appleMapsUri, mode: LaunchMode.externalApplication);
        if (launched) return true;
      }
    }

    // 4. Auf Android: geo-Intent oder Google Navigation
    if (!kIsWeb && Platform.isAndroid) {
      final geoRouteUri = Uri.parse('google.navigation:q=$latitude,$longitude');
      if (await canLaunchUrl(geoRouteUri)) {
        final launched = await launchUrl(geoRouteUri, mode: LaunchMode.externalApplication);
        if (launched) return true;
      }

      final geoUri = Uri.parse('geo:$latitude,$longitude?q=$latitude,$longitude(${Uri.encodeComponent(title ?? "Ziel")})');
      if (await canLaunchUrl(geoUri)) {
        final launched = await launchUrl(geoUri, mode: LaunchMode.externalApplication);
        if (launched) return true;
      }
    }

    // 5. Fallback: OpenStreetMap Web-Routing
    final osmWebRouteUri = Uri.parse(
      'https://www.openstreetmap.org/directions?engine=fossgis_osrm_car&route=;$latitude,$longitude',
    );
    return await launchUrl(osmWebRouteUri, mode: LaunchMode.externalApplication);
  }

  /// Öffnet den Standort explizit in einer OpenStreetMap-kompatiblen App (OsmAnd, Organic Maps oder OSM Web)
  Future<bool> openInOpenStreetMapApp({
    required double latitude,
    required double longitude,
    String? title,
  }) async {
    // OsmAnd
    final osmandUri = Uri.parse('osmandmaps://?lat=$latitude&lon=$longitude&z=16');
    if (await canLaunchUrl(osmandUri)) {
      final launched = await launchUrl(osmandUri, mode: LaunchMode.externalApplication);
      if (launched) return true;
    }

    // Organic Maps
    final omUri = Uri.parse('om://point?ll=$latitude,$longitude&n=${Uri.encodeComponent(title ?? "Standort")}');
    if (await canLaunchUrl(omUri)) {
      final launched = await launchUrl(omUri, mode: LaunchMode.externalApplication);
      if (launched) return true;
    }

    // OpenStreetMap im Browser
    final osmWebUri = Uri.parse('https://www.openstreetmap.org/?mlat=$latitude&mlon=$longitude#map=16/$latitude/$longitude');
    return await launchUrl(osmWebUri, mode: LaunchMode.externalApplication);
  }

  /// Zeigt ein praktisches Auswahlmenü für Navigation & Kartenaktionen an
  void showLocationActionsModal({
    required BuildContext context,
    required double latitude,
    required double longitude,
    required String locationName,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Icon(Icons.location_on, color: Colors.tealAccent, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      locationName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(color: Colors.white12),
              const SizedBox(height: 8),

              // Option 1: Route berechnen (Navigation)
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.cyanAccent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.directions, color: Colors.cyanAccent),
                ),
                title: const Text('Route berechnen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                subtitle: const Text('Navigation mit OsmAnd, Apple Maps oder Google Maps starten', style: TextStyle(color: Colors.white60, fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  startRouteNavigation(
                    latitude: latitude,
                    longitude: longitude,
                    title: locationName,
                  );
                },
              ),

              // Option 2: In OpenStreetMap App öffnen
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF7EBC6F).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.map, color: Color(0xFF7EBC6F)),
                ),
                title: const Text('In OpenStreetMap öffnen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                subtitle: const Text('In OsmAnd, Organic Maps oder openstreetmap.org anzeigen', style: TextStyle(color: Colors.white60, fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  openInOpenStreetMapApp(
                    latitude: latitude,
                    longitude: longitude,
                    title: locationName,
                  );
                },
              ),

              // Option 3: Adresse kopieren
              ListTile(
                leading: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.amberAccent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.copy, color: Colors.amberAccent),
                ),
                title: const Text('Adresse kopieren', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                subtitle: const Text('In die Zwischenablage kopieren', style: TextStyle(color: Colors.white60, fontSize: 12)),
                onTap: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(text: locationName));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Adresse in Zwischenablage kopiert!'),
                      backgroundColor: Colors.teal,
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
            ],
          ),
        );
      },
    );
  }
}
