import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import '../models/calendar_event.dart';
import '../models/contact_model.dart';
import 'calendar_service.dart';

import 'encryption_helper.dart';

class DeepLinkService {
  static DeepLinkService? _instance;
  static DeepLinkService get instance => _instance ??= DeepLinkService();

  final AppLinks _appLinks = AppLinks();
  StreamSubscription<Uri>? _linkSubscription;
  VoidCallback? onTaskImported;

  void init({VoidCallback? onTaskImported}) async {
    this.onTaskImported = onTaskImported;

    // 1. Initial Deep Link beim Kaltstart der App
    try {
      final initialUri = await _appLinks.getInitialLink();
      if (initialUri != null) {
        await _handleUri(initialUri);
      }
    } catch (e) {
      debugPrint("Fehler beim Abrufen des initialen Deep Links: $e");
    }

    // 2. Stream für Deep Links (wenn die App im Hintergrund läuft oder aufgerufen wird)
    _linkSubscription = _appLinks.uriLinkStream.listen((uri) async {
      await _handleUri(uri);
    }, onError: (err) {
      debugPrint("Fehler im Deep Link Stream: $err");
    });
  }

  Future<void> _handleUri(Uri uri) async {
    debugPrint("Deep Link empfangen: $uri");
    if (uri.scheme == 'adloscal' || uri.host == 'add_task') {
      final title = uri.queryParameters['title'] ??
          uri.queryParameters['name'] ??
          uri.queryParameters['task'] ??
          uri.queryParameters['text'] ??
          'Neue Aufgabe';
      final dateStr = uri.queryParameters['date'] ?? uri.queryParameters['due'] ?? '';
      final timeStr = uri.queryParameters['time'] ?? '12:00';
      final personsStr = uri.queryParameters['persons'] ?? uri.queryParameters['assignedTo'] ?? '';

      DateTime startDate = DateTime.now();
      if (dateStr.isNotEmpty) {
        final parsedDate = DateTime.tryParse(dateStr);
        if (parsedDate != null) {
          int hour = 12;
          int minute = 0;
          if (timeStr.contains(':')) {
            final parts = timeStr.split(':');
            hour = int.tryParse(parts[0]) ?? 12;
            minute = int.tryParse(parts[1]) ?? 0;
          }
          startDate = DateTime(parsedDate.year, parsedDate.month, parsedDate.day, hour, minute);
        }
      }

      final cleanTitle = EncryptionHelper.sanitizeTitle(title);

      // Prüfen, ob Termin bereits existiert (Deduplizierung mit Realtime-Sync)
      final existingEvents = await CalendarService.instance.loadEvents();
      final bool alreadyExists = existingEvents.any((e) {
        final bool sameTitle = e.title.toLowerCase() == cleanTitle.toLowerCase();
        final bool sameTime = e.startDateTime.difference(startDate).inMinutes.abs() <= 2;
        return sameTitle && sameTime;
      });

      if (alreadyExists) {
        debugPrint("Aufgabe aus Deep Link existiert bereits im Kalender: $cleanTitle");
        onTaskImported?.call();
        return;
      }

      // Gekoppelte Personen & Gruppen ermitteln
      final List<String> personNames = personsStr.split(',').where((s) => s.isNotEmpty).toList();
      final contacts = await ContactModel.getContacts();
      final List<String> assignedMemberIds = [];
      for (final name in personNames) {
        final match = contacts.firstWhere(
          (c) => c.name.toLowerCase() == name.toLowerCase(),
          orElse: () => ContactModel(id: '', name: '', serverUrl: ''),
        );
        if (match.id.isNotEmpty) {
          assignedMemberIds.add(match.id);
        }
      }

      final locationName = uri.queryParameters['location'] ?? uri.queryParameters['locationName'];
      final lat = double.tryParse(uri.queryParameters['lat'] ?? uri.queryParameters['latitude'] ?? '');
      final lon = double.tryParse(uri.queryParameters['lon'] ?? uri.queryParameters['longitude'] ?? '');

      final eventId = 'dl_${startDate.millisecondsSinceEpoch}_${cleanTitle.hashCode.abs()}';
      final event = CalendarEvent(
        id: eventId,
        title: cleanTitle,
        description: 'Aus Adlos übernommen',
        startDateTime: startDate,
        endDateTime: startDate.add(const Duration(hours: 1)),
        assignedMemberIds: assignedMemberIds,
        creatorId: 'adlos_app',
        creatorName: personNames.isNotEmpty ? personNames.first : 'Adlos App',
        reminderMinutes: 30,
        locationName: locationName,
        latitude: lat,
        longitude: lon,
      );

      await CalendarService.instance.addOrUpdateEvent(event);
      debugPrint("Aufgabe aus Deep Link $eventId hinzugefügt: $cleanTitle für $startDate");
      onTaskImported?.call();
    }
  }

  void dispose() {
    _linkSubscription?.cancel();
  }
}
