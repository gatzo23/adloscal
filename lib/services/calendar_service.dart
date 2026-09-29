import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../models/calendar_event.dart';
import '../models/contact_model.dart';
import 'encryption_helper.dart';

class CalendarService {
  static const String _storageKey = 'adlos_calendar_events_v1';
  static const String _viewModeKey = 'adlos_calendar_view_mode';

  static CalendarService? _instance;
  static CalendarService get instance => _instance ??= CalendarService();

  final FlutterLocalNotificationsPlugin _notificationsPlugin = FlutterLocalNotificationsPlugin();
  FlutterLocalNotificationsPlugin get notificationsPlugin => _notificationsPlugin;

  CalendarService() {
    _initNotifications();
  }

  Future<void> _initNotifications() async {
    try {
      const androidSettings = AndroidInitializationSettings('@mipmap/launcher_icon');
      const darwinSettings = DarwinInitializationSettings();
      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
        macOS: darwinSettings,
      );
      await _notificationsPlugin.initialize(initSettings);
    } catch (e) {
      debugPrint("Fehler beim Initialisieren der Notifications: $e");
    }
  }

  /// Lädt den bevorzugten Ansichtsmodus (Standard: 'day').
  Future<String> getSavedViewMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_viewModeKey) ?? 'day';
    } catch (e) {
      debugPrint("Fehler beim Laden des Ansichtsmodus: $e");
      return 'day';
    }
  }

  /// Speichert den ausgewählten Ansichtsmodus persistent.
  Future<void> saveViewMode(String mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_viewModeKey, mode);
    } catch (e) {
      debugPrint("Fehler beim Speichern des Ansichtsmodus: $e");
    }
  }

  /// Lädt alle Kalendereinträge.
  /// WICHTIG: Es werden ausschließlich Einträge übernommen/angezeigt,
  /// die von gescannten/gekoppelten Personen stammen oder diesen zugewiesen sind!
  Future<List<CalendarEvent>> loadEvents() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    final List<CalendarEvent> rawEvents = [];
    final String? jsonStr = prefs.getString(_storageKey);

    // 1. Lokale AdlosCal Events laden
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final List<dynamic> list = jsonDecode(jsonStr);
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            rawEvents.add(CalendarEvent.fromJson(item));
          }
        }
      } catch (e) {
        debugPrint("Fehler beim Parsen der Kalendereinträge: $e");
      }
    }

    final List<CalendarEvent> allEvents = [];
    for (final evt in rawEvents) {
      String cleanTitle = evt.title;
      if (EncryptionHelper.isEncryptedBase64(cleanTitle)) {
        final decrypted = await EncryptionHelper.decryptWithAnyKey(cleanTitle);
        cleanTitle = EncryptionHelper.sanitizeTitle(decrypted);
      }
      allEvents.add(evt.copyWith(title: cleanTitle));
    }

    // 2. Adlos-Aufgaben aus scheduled_tasks automatisch importieren
    final String? adlosTasksJson = prefs.getString('scheduled_tasks');
    if (adlosTasksJson != null && adlosTasksJson.isNotEmpty) {
      try {
        final List<dynamic> adlosTasks = jsonDecode(adlosTasksJson);
        for (final task in adlosTasks) {
          if (task is Map) {
            String rawTitle = task['title']?.toString() ??
                task['name']?.toString() ??
                task['task']?.toString() ??
                task['text']?.toString() ??
                task['description']?.toString() ??
                'Aufgabe';
            if (EncryptionHelper.isEncryptedBase64(rawTitle)) {
              rawTitle = await EncryptionHelper.decryptWithAnyKey(rawTitle);
            }
            final String cleanTitle = EncryptionHelper.sanitizeTitle(rawTitle);
            final String dueStr = task['due']?.toString() ?? task['date']?.toString() ?? '';
            final DateTime? due = DateTime.tryParse(dueStr);
            if (due != null) {
              final taskId = 'adlos_task_${due.millisecondsSinceEpoch}_${cleanTitle.hashCode.abs()}';
              if (!allEvents.any((e) => e.id == taskId || (e.title == cleanTitle && e.startDateTime == due))) {
                String creator = task['creator']?.toString() ??
                    task['creator_name']?.toString() ??
                    task['sender']?.toString() ??
                    task['assignedTo']?.toString() ??
                    task['person']?.toString() ??
                    '';
                if (creator.isEmpty) {
                  creator = prefs.getString('username') ?? prefs.getString('my_username') ?? 'Adlos App';
                }
                await ContactModel.addContactFromAdlosTask('c_${creator.hashCode.abs()}', creator, '');
                allEvents.add(CalendarEvent(
                  id: taskId,
                  title: cleanTitle,
                  description: task['description']?.toString() ?? 'Aus Adlos übernommen',
                  startDateTime: due,
                  endDateTime: due.add(const Duration(hours: 1)),
                  reminderMinutes: 30,
                  creatorId: 'adlos_app',
                  creatorName: creator,
                  locationName: task['locationName']?.toString() ?? task['location']?.toString(),
                  latitude: task['latitude'] is num ? (task['latitude'] as num).toDouble() : (task['latitude'] != null ? double.tryParse(task['latitude'].toString()) : null),
                  longitude: task['longitude'] is num ? (task['longitude'] as num).toDouble() : (task['longitude'] != null ? double.tryParse(task['longitude'].toString()) : null),
                ));
              }
            }
          }
        }
      } catch (e) {
        debugPrint("Fehler beim Importieren der Adlos-Aufgaben: $e");
      }
    }

    final contacts = await ContactModel.getContacts();
    final Set<String> validContactIdentifiers = {};
    for (final c in contacts) {
      if (c.id.isNotEmpty) validContactIdentifiers.add(c.id);
      if (c.name.isNotEmpty) {
        validContactIdentifiers.add(c.name);
        validContactIdentifiers.add(c.name.toLowerCase());
      }
    }

    final myContactId = prefs.getString('my_contact_id') ?? '';
    final myUsername = prefs.getString('username') ?? prefs.getString('my_username') ?? '';

    final deletedIds = await getDeletedEventIds();

    // Filtern: Eigene erstelle Termine, angemeldeter Nutzertyp, empfangene Aufgaben ODER gekoppelte Kontakte
    final List<CalendarEvent> validList = allEvents.where((evt) {
      if (deletedIds.contains(evt.id)) {
        return false;
      }
      if (evt.title.contains('==:') ||
          (evt.title.contains(':') && evt.title.length > 35) ||
          evt.title.startsWith('Mga9') ||
          evt.title.startsWith('70Nm') ||
          evt.title.contains('==') ||
          evt.title.toLowerCase().contains('[entschlüsselung') ||
          evt.title.toLowerCase().contains('fehlgeschlagen]')) {
        return false;
      }

      if (evt.creatorId == 'cal_me' ||
          evt.creatorId == 'me' ||
          evt.creatorId == 'adlos_app' ||
          evt.creatorId.isEmpty ||
          (myContactId.isNotEmpty && evt.creatorId == myContactId) ||
          (myUsername.isNotEmpty && evt.creatorName.toLowerCase() == myUsername.toLowerCase())) {
        return true;
      }
      if (evt.id.startsWith('pb_task_') || evt.id.startsWith('adlos_task_') || evt.id.startsWith('dl_') || evt.id.startsWith('evt_')) {
        return true;
      }
      if (validContactIdentifiers.contains(evt.creatorId) || validContactIdentifiers.contains(evt.creatorId.toLowerCase())) {
        return true;
      }
      final bool hasPairedMember = evt.assignedMemberIds.any((id) => validContactIdentifiers.contains(id) || validContactIdentifiers.contains(id.toLowerCase()));
      final bool hasPairedGroup = evt.assignedGroupIds.any((id) => validContactIdentifiers.contains(id) || validContactIdentifiers.contains(id.toLowerCase()));
      return hasPairedMember || hasPairedGroup;
    }).toList();

    // Deduplizieren von Events mit identischem Titel und gleichem Startzeitpunkt
    final Map<String, CalendarEvent> uniqueMap = {};
    for (final evt in validList) {
      final key = '${evt.title.trim().toLowerCase()}_${evt.startDateTime.year}-${evt.startDateTime.month}-${evt.startDateTime.day}_${evt.startDateTime.hour}:${evt.startDateTime.minute}';
      if (!uniqueMap.containsKey(key)) {
        uniqueMap[key] = evt;
      }
    }
    final deduplicatedEvents = uniqueMap.values.toList();
    deduplicatedEvents.sort((a, b) => a.startDateTime.compareTo(b.startDateTime));
    return deduplicatedEvents;
  }

  /// Speichert die kompletten Kalendereinträge
  Future<void> saveEvents(List<CalendarEvent> events) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final jsonStr = jsonEncode(events.map((e) => e.toJson()).toList());
      await prefs.setString(_storageKey, jsonStr);
    } catch (e) {
      debugPrint("Fehler beim Speichern der Kalendereinträge: $e");
    }
  }

  /// Fügt ein neues Event hinzu oder aktualisiert ein bestehendes und plant Erinnerungen
  Future<void> addOrUpdateEvent(CalendarEvent event) async {
    final events = await loadEvents();
    final index = events.indexWhere((e) => e.id == event.id);
    if (index >= 0) {
      events[index] = event;
    } else {
      events.add(event);
    }
    await saveEvents(events);
    await scheduleReminderNotification(event);
  }

  /// Plant eine lokale Benachrichtigung für das Event entsprechend der Vorwarnzeit (0, 30, 60, 90, 1440 Min)
  Future<void> scheduleReminderNotification(CalendarEvent event) async {
    try {
      final DateTime reminderTime = event.startDateTime.subtract(Duration(minutes: event.reminderMinutes));
      if (reminderTime.isBefore(DateTime.now())) return;

      const androidDetails = AndroidNotificationDetails(
        'adlos_cal_reminders',
        'Kalender Erinnerungen',
        channelDescription: 'Benachrichtigungen für bevorstehende Termine und Aufgaben',
        importance: Importance.max,
        priority: Priority.high,
        icon: '@mipmap/launcher_icon',
        playSound: true,
        enableVibration: true,
      );
      const details = NotificationDetails(android: androidDetails);

      final notificationId = event.id.hashCode.abs() % 100000;
      final timeMsg = event.reminderMinutes == 0
          ? 'Pünktlich zum Start'
          : '${event.reminderMinutes} Minuten vorher';

      debugPrint("Erinnerung $notificationId geplant für ${event.title} um $reminderTime ($timeMsg)");
      await _notificationsPlugin.show(
        notificationId,
        'Erinnerung: ${event.title}',
        'Start: ${event.startDateTime.hour}:${event.startDateTime.minute} Uhr ($timeMsg)',
        details,
      );
    } catch (e) {
      debugPrint("Fehler beim Planen der Erinnerung: $e");
    }
  }

  static const String _deletedKeysStorageKey = 'adlos_calendar_deleted_event_ids';

  Future<Set<String>> getDeletedEventIds() async {
    final prefs = await SharedPreferences.getInstance();
    final List<String> list = prefs.getStringList(_deletedKeysStorageKey) ?? [];
    return list.toSet();
  }

  /// Löscht ein Event anhand der ID aus Speicher, Benachrichtigungen und Adlos-Aufgaben
  Future<void> deleteEvent(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final deleted = await getDeletedEventIds();
    deleted.add(id);
    await prefs.setStringList(_deletedKeysStorageKey, deleted.toList());

    final events = await loadEvents();
    events.removeWhere((e) => e.id == id);
    await saveEvents(events);

    try {
      final notifId = id.hashCode.abs() % 100000;
      await _notificationsPlugin.cancel(notifId);
    } catch (_) {}

    // Aus scheduled_tasks löschen, falls es eine Adlos-Aufgabe war
    final String? adlosTasksJson = prefs.getString('scheduled_tasks');
    if (adlosTasksJson != null && adlosTasksJson.isNotEmpty) {
      try {
        final List<dynamic> adlosTasks = jsonDecode(adlosTasksJson);
        adlosTasks.removeWhere((task) {
          if (task is Map) {
            final dueStr = task['due']?.toString() ?? task['date']?.toString() ?? '';
            final due = DateTime.tryParse(dueStr);
            final rawTitle = task['title']?.toString() ?? task['name']?.toString() ?? task['task']?.toString() ?? task['text']?.toString() ?? '';
            if (due != null) {
              final taskId = 'adlos_task_${due.millisecondsSinceEpoch}_${rawTitle.hashCode.abs()}';
              if (taskId == id || id.contains('${due.millisecondsSinceEpoch}')) return true;
            }
            if (task['id']?.toString() == id) return true;
          }
          return false;
        });
        await prefs.setString('scheduled_tasks', jsonEncode(adlosTasks));
      } catch (_) {}
    }
  }

  /// Löscht ALLE gespeicherten Kalendereinträge und Aufgaben dauerhaft
  Future<void> clearAllEvents() async {
    final prefs = await SharedPreferences.getInstance();
    final events = await loadEvents();
    final deleted = await getDeletedEventIds();
    for (final e in events) {
      deleted.add(e.id);
    }
    await prefs.setStringList(_deletedKeysStorageKey, deleted.toList());

    await prefs.remove(_storageKey);
    await prefs.remove('scheduled_tasks');
    try {
      await _notificationsPlugin.cancelAll();
    } catch (_) {}
  }

  /// Markiert ein Event als erledigt/unerledigt
  Future<void> toggleEventCompletion(String id, bool completed) async {
    final events = await loadEvents();
    final index = events.indexWhere((e) => e.id == id);
    if (index >= 0) {
      events[index] = events[index].copyWith(isCompleted: completed);
      await saveEvents(events);
    }
  }
}
