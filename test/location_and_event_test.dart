import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:adlos_calendar/models/calendar_event.dart';
import 'package:adlos_calendar/services/location_service.dart';
import 'package:adlos_calendar/components/osm_map_preview.dart';

void main() {
  group('CalendarEvent Location Tests', () {
    test('CalendarEvent stores and serializes location fields correctly', () {
      final now = DateTime.now();
      final event = CalendarEvent(
        id: 'test_1',
        title: 'Meeting at Brandenburg Gate',
        startDateTime: now,
        endDateTime: now.add(const Duration(hours: 1)),
        creatorId: 'creator_1',
        creatorName: 'Kai',
        locationName: 'Pariser Platz, 10117 Berlin',
        latitude: 52.516275,
        longitude: 13.377704,
      );

      expect(event.hasLocation, isTrue);
      expect(event.hasCoordinates, isTrue);
      expect(event.locationName, 'Pariser Platz, 10117 Berlin');
      expect(event.latitude, 52.516275);
      expect(event.longitude, 13.377704);

      final json = event.toJson();
      expect(json['locationName'], 'Pariser Platz, 10117 Berlin');
      expect(json['latitude'], 52.516275);
      expect(json['longitude'], 13.377704);

      final reconstructed = CalendarEvent.fromJson(json);
      expect(reconstructed.id, event.id);
      expect(reconstructed.title, event.title);
      expect(reconstructed.locationName, event.locationName);
      expect(reconstructed.latitude, event.latitude);
      expect(reconstructed.longitude, event.longitude);
      expect(reconstructed.hasLocation, isTrue);
      expect(reconstructed.hasCoordinates, isTrue);
    });

    test('CalendarEvent copyWith correctly overrides location fields', () {
      final now = DateTime.now();
      final original = CalendarEvent(
        id: 'test_2',
        title: 'Doctor Appointment',
        startDateTime: now,
        endDateTime: now.add(const Duration(hours: 1)),
        creatorId: 'c1',
        creatorName: 'Kai',
      );

      expect(original.hasLocation, isFalse);

      final updated = original.copyWith(
        locationName: 'Arztpraxis Dr. Schmidt',
        latitude: 53.5511,
        longitude: 9.9937,
      );

      expect(updated.hasLocation, isTrue);
      expect(updated.hasCoordinates, isTrue);
      expect(updated.locationName, 'Arztpraxis Dr. Schmidt');
      expect(updated.latitude, 53.5511);
      expect(updated.longitude, 9.9937);
    });

    test('LocationSearchResult parsed from JSON correctly', () {
      final json = {
        'display_name': 'Alexanderplatz, Mitte, Berlin, 10178, Deutschland',
        'lat': '52.521918',
        'lon': '13.413215',
        'type': 'square',
      };

      final result = LocationSearchResult.fromJson(json);
      expect(result.displayName, contains('Alexanderplatz'));
      expect(result.latitude, closeTo(52.5219, 0.001));
      expect(result.longitude, closeTo(13.4132, 0.001));
      expect(result.type, 'square');
    });
  });

  group('OsmMapPreview Widget Tests', () {
    testWidgets('OsmMapPreview renders with coordinates and attribution', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OsmMapPreview(
              latitude: 52.5200,
              longitude: 13.4050,
              locationName: 'Berlin Fernsehturm',
              height: 200,
              showRouteButton: true,
            ),
          ),
        ),
      );

      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      expect(find.text('Route'), findsOneWidget);
      expect(find.byIcon(Icons.location_on), findsOneWidget);
    });
  });
}
