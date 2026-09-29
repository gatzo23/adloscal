import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:pocketbase/pocketbase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/calendar_event.dart';
import '../models/contact_model.dart';
import 'app_interlocking_service.dart';
import 'calendar_service.dart';
import 'encryption_helper.dart';

class PocketBaseSyncService {
  static PocketBaseSyncService? _instance;
  static PocketBaseSyncService get instance => _instance ??= PocketBaseSyncService();

  PocketBase? _pbClient;
  String _myContactId = '';
  String _myUsername = '';
  String _serverUrl = 'https://pocket.nextbee.org';

  VoidCallback? onDataChanged;

  String get myContactId => _myContactId;
  String get myUsername => _myUsername;

  Timer? _pollTimer;

  Future<void> init({VoidCallback? onDataChanged}) async {
    this.onDataChanged = onDataChanged;
    await reloadUsername();

    final prefs = await SharedPreferences.getInstance();
    _myContactId = prefs.getString('my_contact_id') ?? '';
    if (_myContactId.isEmpty) {
      _myContactId = 'c_${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
      await prefs.setString('my_contact_id', _myContactId);
    }

    _serverUrl = prefs.getString('server_url') ?? 'https://pocket.nextbee.org';

    _pbClient = PocketBase(_serverUrl);
    startRealtimeSync();
    startPollingSync();
  }

  void startPollingSync() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
      await fetchHistoricalMessages();
    });
  }

  Future<String> reloadUsername() async {
    try {
      await AppInterlockingService.instance.getSiblingProfile();
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final adlosContactId = prefs.getString('my_contact_id');
    if (adlosContactId != null && adlosContactId.trim().isNotEmpty) {
      _myContactId = adlosContactId.trim();
    }
    final adlosName = prefs.getString('username');
    if (adlosName != null && adlosName.trim().isNotEmpty) {
      _myUsername = adlosName.trim();
      await prefs.setString('my_username', _myUsername);
    } else {
      _myUsername = prefs.getString('my_username') ?? 'Kalender Nutzer';
    }
    return _myUsername;
  }

  Future<void> updateUsername(String newName) async {
    _myUsername = newName.trim().isEmpty ? 'Kalender Nutzer' : newName.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('username', _myUsername);
    await prefs.setString('my_username', _myUsername);
    final adlosContactId = prefs.getString('my_contact_id');
    if (adlosContactId != null && adlosContactId.trim().isNotEmpty) {
      _myContactId = adlosContactId.trim();
    }
    onDataChanged?.call();
  }

  Future<void> fetchHistoricalMessages() async {
    if (_pbClient == null) return;
    try {
      final result = await _pbClient!.collection('messages').getList(
        sort: '-created',
        perPage: 30,
      );

      bool hasNew = false;
      for (final record in result.items.reversed) {
        final added = await _processIncomingRecord(record);
        if (added) hasNew = true;
      }
      if (hasNew) {
        onDataChanged?.call();
      }
    } catch (e) {
      debugPrint("Fehler beim Laden historischer Nachrichten: $e");
    }
  }

  Future<bool> _processIncomingRecord(RecordModel record) async {
    final type = record.getStringValue('type');
    final text = record.getStringValue('text');
    final sender = record.getStringValue('sender');

    // 1. Handshake-Nachrichten verarbeiten
    if (type == 'handshake') {
      try {
        final handshakeData = jsonDecode(text);
        final String senderId = handshakeData['sender_id'] ?? '';
        final String senderName = handshakeData['sender_name'] ?? sender;
        final String sUrl = handshakeData['server_url'] ?? _serverUrl;
        final String roomKey = handshakeData['room_key'] ?? '';

        if (senderId.isNotEmpty && senderId != _myContactId) {
          final derivedRoomId = EncryptionHelper.deriveRoomId(_myContactId, senderId);
          if (roomKey.isNotEmpty) {
            await EncryptionHelper.saveRoomKey(derivedRoomId, roomKey);
          }
          await ContactModel.addContact(senderId, senderName, sUrl);

          final prefs = await SharedPreferences.getInstance();
          final activeChats = prefs.getStringList('active_chats') ?? [];
          if (!activeChats.contains(senderId)) {
            activeChats.add(senderId);
            await prefs.setStringList('active_chats', activeChats);
          }
        }
      } catch (err) {
        debugPrint("Fehler beim Verarbeiten des Handshakes: $err");
      }
      return false;
    }

    // 2. Aufgaben-Nachrichten (type: 'task') verarbeiten
    if (type == 'task') {
      final roomIdStr = record.getStringValue('room');
      String decryptedText = await EncryptionHelper.decryptWithAnyKey(text, roomId: roomIdStr);

      Map<String, dynamic> taskData = {};
      try {
        taskData = jsonDecode(decryptedText);
      } catch (_) {
        // Nicht in gueltiges JSON entschluesselbar -> alte / fremde Chiffre -> IGNORIEREN!
        return false;
      }

      final String rawTitle = taskData['title']?.toString() ??
          taskData['name']?.toString() ??
          taskData['task']?.toString() ??
          taskData['text']?.toString() ??
          '';

      final String title = EncryptionHelper.sanitizeTitle(rawTitle);
      if (title.isEmpty ||
          title.contains('==:') ||
          (title.contains(':') && title.length > 35) ||
          title.startsWith('Mga9') ||
          title.startsWith('70Nm')) {
        return false;
      }

      final String dateStr = taskData['date']?.toString() ?? taskData['due']?.toString() ?? '';
      if (dateStr.isEmpty) {
        return false;
      }

      final parsedDate = DateTime.tryParse(dateStr);
      if (parsedDate == null) {
        return false;
      }

      final String recordSender = record.getStringValue('sender');
      String senderName = taskData['sender_name']?.toString() ??
          taskData['creator_name']?.toString() ??
          taskData['sender']?.toString() ??
          recordSender;
      if (senderName.trim().isEmpty) senderName = 'Adlos-Mitglied';

      String senderId = taskData['sender_id']?.toString() ??
          taskData['creator_id']?.toString() ??
          recordSender;
      if (senderId.trim().isEmpty) senderId = 'c_${senderName.hashCode.abs()}';

      final String roomKey = taskData['room_key']?.toString() ?? '';
      final String roomId = record.getStringValue('room');
      if (roomKey.isNotEmpty && roomId.isNotEmpty) {
        await EncryptionHelper.saveRoomKey(roomId, roomKey);
      }

      // Absender automatisch zu Kontakten hinzufuegen (falls nicht man selbst)
      if (senderId != _myContactId && senderName != _myUsername) {
        await ContactModel.addContact(senderId, senderName, _serverUrl);
      }

      // Zugewiesene Personen zu Kontakten hinzufuegen
      final List<String> assignedMemberIds = [];
      final rawAssigned = taskData['assignedTo'] ?? taskData['assignedToIds'] ?? taskData['persons'] ?? taskData['members'];
      if (rawAssigned is List) {
        for (final p in rawAssigned) {
          final pStr = p.toString().trim();
          if (pStr.isNotEmpty) {
            if (pStr != _myUsername) {
              await ContactModel.addContactFromAdlosTask('c_${pStr.hashCode.abs()}', pStr, _serverUrl);
            }
            final currentContacts = await ContactModel.getContacts();
            final match = currentContacts.firstWhere(
              (c) => c.id == pStr || c.name.toLowerCase() == pStr.toLowerCase(),
              orElse: () => ContactModel(id: '', name: '', serverUrl: ''),
            );
            if (match.id.isNotEmpty) {
              assignedMemberIds.add(match.id);
            }
          }
        }
      }

      final String timeStr = taskData['time']?.toString() ?? '12:00';
      int hour = 12;
      int minute = 0;
      if (timeStr.contains(':')) {
        final timeParts = timeStr.split(':');
        hour = int.tryParse(timeParts[0]) ?? 12;
        minute = int.tryParse(timeParts[1]) ?? 0;
      }
      final startDate = DateTime(parsedDate.year, parsedDate.month, parsedDate.day, hour, minute);

      final eventId = 'pb_task_${record.id}';
      final deletedIds = await CalendarService.instance.getDeletedEventIds();
      if (deletedIds.contains(eventId)) {
        return false;
      }
      final newEvent = CalendarEvent(
        id: eventId,
        title: title,
        description: taskData['description']?.toString() ?? 'Zugewiesen von $senderName',
        startDateTime: startDate,
        endDateTime: startDate.add(const Duration(hours: 1)),
        assignedMemberIds: assignedMemberIds,
        creatorId: senderId,
        creatorName: senderName,
        reminderMinutes: 30,
        locationName: taskData['locationName']?.toString() ?? taskData['location']?.toString(),
        latitude: taskData['latitude'] is num
            ? (taskData['latitude'] as num).toDouble()
            : (taskData['latitude'] != null ? double.tryParse(taskData['latitude'].toString()) : null),
        longitude: taskData['longitude'] is num
            ? (taskData['longitude'] as num).toDouble()
            : (taskData['longitude'] != null ? double.tryParse(taskData['longitude'].toString()) : null),
      );

      await CalendarService.instance.addOrUpdateEvent(newEvent);
      await _showTaskNotification(title, senderName);
      return true;
    }
    return false;
  }

  Future<void> _showTaskNotification(String title, String senderName) async {
    try {
      final plugin = CalendarService.instance.notificationsPlugin;
      final androidDetails = AndroidNotificationDetails(
        'adloscal_task_channel_v1',
        'AdlosCal Termine',
        channelDescription: 'Benachrichtigungen bei neuen Aufgaben und Terminen',
        importance: Importance.max,
        priority: Priority.high,
        icon: '@mipmap/launcher_icon',
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 500, 250, 500]),
      );
      final details = NotificationDetails(android: androidDetails);
      await plugin.show(
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
        '📌 Neuer Termin: $title',
        'Erhalten von: $senderName',
        details,
      );
    } catch (e) {
      debugPrint("Fehler beim Anzeigen der Benachrichtigung: $e");
    }
  }

  final Map<String, PocketBase> _activeSyncClients = {};

  /// Startet SSE Listener und laedt historische Nachrichten von allen Servern
  Future<void> startRealtimeSync() async {
    final contacts = await ContactModel.getContacts();
    final Set<String> serverUrls = {_serverUrl};
    for (final c in contacts) {
      if (c.serverUrl.isNotEmpty && c.serverUrl.startsWith('http')) {
        serverUrls.add(c.serverUrl);
      }
    }

    final prefs = await SharedPreferences.getInstance();
    final cJson = prefs.getString('contacts_list') ?? '[]';
    try {
      final List decoded = jsonDecode(cJson);
      for (final item in decoded) {
        if (item is Map) {
          final sUrl = item['server_url']?.toString() ?? '';
          if (sUrl.isNotEmpty && sUrl.startsWith('http')) {
            serverUrls.add(sUrl);
          }
        }
      }
    } catch (_) {}

    for (final url in serverUrls) {
      if (!_activeSyncClients.containsKey(url)) {
        try {
          final client = PocketBase(url);
          _activeSyncClients[url] = client;

          try {
            final result = await client.collection('messages').getList(sort: '-created', perPage: 100);
            for (final record in result.items.reversed) {
              await _processIncomingRecord(record);
            }
          } catch (_) {}

          await client.collection('messages').subscribe('*', (e) async {
            if (e.record != null) {
              await _processIncomingRecord(e.record!);
              onDataChanged?.call();
            }
          });
        } catch (e) {
          debugPrint("Fehler beim Abonnieren von $url in AdlosCal: $e");
        }
      }
    }
  }

  /// Sendet beim Scannen eines QR-Codes einen automatischen Pairing-Handshake an den Zielkontakt
  Future<void> sendPairingHandshake(String targetId, String targetName, String targetServerUrl) async {
    try {
      final roomId = EncryptionHelper.deriveRoomId(_myContactId, targetId);
      var roomKey = await EncryptionHelper.getRoomKey(roomId);
      if (roomKey.isEmpty) {
        roomKey = EncryptionHelper.generateRandomKey();
        await EncryptionHelper.saveRoomKey(roomId, roomKey);
      }

      final handshakePayload = jsonEncode({
        'type': 'handshake',
        'sender_id': _myContactId,
        'sender_name': _myUsername,
        'server_url': _serverUrl,
        'room_key': roomKey,
      });

      if (_pbClient != null) {
        final newRecord = await _pbClient!.collection('messages').create(body: {
          'room': roomId,
          'type': 'handshake',
          'text': handshakePayload,
          'sender': _myUsername,
        });

        try {
          await _pbClient!.collection('messages').update(newRecord.id, body: {
            'updated': DateTime.now().toIso8601String(),
          });
        } catch (_) {}
      }

      // Synchronisiere Kontakt auch in Adlos SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final activeChats = prefs.getStringList('active_chats') ?? [];
      if (!activeChats.contains(targetId)) {
        activeChats.add(targetId);
        await prefs.setStringList('active_chats', activeChats);
      }

      startRealtimeSync();
    } catch (e) {
      debugPrint("Fehler beim Senden des Pairing-Handshakes: $e");
    }
  }

  /// Sendet eine Aufgabe/Termin als 'task'-Nachricht über PocketBase an alle zugewiesenen Personen
  Future<void> sendTaskNotification(CalendarEvent event) async {
    if (_pbClient == null) return;

    try {
      await reloadUsername();
      final contacts = await ContactModel.getContacts();
      List<ContactModel> targetContacts = contacts.where((c) => event.assignedMemberIds.contains(c.id) || event.assignedGroupIds.contains(c.id)).toList();
      if (targetContacts.isEmpty) {
        targetContacts = contacts.where((c) => c.id != _myContactId).toList();
      }

      if (targetContacts.isEmpty) {
        final prefs = await SharedPreferences.getInstance();
        final cJson = prefs.getString('contacts_list') ?? '[]';
        try {
          final List decoded = jsonDecode(cJson);
          for (final item in decoded) {
            if (item is Map) {
              final cId = item['id']?.toString() ?? '';
              final cName = item['name']?.toString() ?? 'Adlos-Mitglied';
              final sUrl = item['server_url']?.toString() ?? _serverUrl;
              if (cId.isNotEmpty && cId != _myContactId) {
                targetContacts.add(ContactModel(id: cId, name: cName, serverUrl: sUrl));
              }
            }
          }
        } catch (_) {}
      }

      for (final contact in targetContacts) {
        if (!contact.isGroup) {
          final roomId = EncryptionHelper.deriveRoomId(_myContactId, contact.id);
          var roomKey = await EncryptionHelper.getRoomKey(roomId);

          final dateStr = '${event.startDateTime.year}-${event.startDateTime.month.toString().padLeft(2, '0')}-${event.startDateTime.day.toString().padLeft(2, '0')}';
          final timeStr = '${event.startDateTime.hour.toString().padLeft(2, '0')}:${event.startDateTime.minute.toString().padLeft(2, '0')}';

          final taskPayload = jsonEncode({
            'type': 'task',
            'title': event.title,
            'date': dateStr,
            'time': timeStr,
            'sender_id': _myContactId,
            'sender_name': _myUsername,
            'server_url': _serverUrl,
            'room_key': roomKey,
            'assignedTo': [contact.name],
            'assignedToIds': [contact.id],
            if (event.locationName != null && event.locationName!.isNotEmpty) 'locationName': event.locationName,
            if (event.latitude != null) 'latitude': event.latitude,
            if (event.longitude != null) 'longitude': event.longitude,
          });

          String textToSend = EncryptionHelper.encryptText(taskPayload, roomKey);

          final msgBody = {
            'room': roomId,
            'type': 'task',
            'text': textToSend,
            'sender': _myUsername,
          };

          debugPrint("ADLOSCAL_TASK_SEND: sending title='${event.title}' to contact '${contact.name}' (id=${contact.id}, server=${contact.serverUrl}). MyId=$_myContactId, RoomId=$roomId");
          await _pbClient!.collection('messages').create(body: msgBody);

          // Falls contact.serverUrl gesetzt ist und sich vom eigenen Server unterscheidet:
          if (contact.serverUrl.isNotEmpty && contact.serverUrl != _serverUrl && contact.serverUrl.startsWith('http')) {
            try {
              final targetPb = PocketBase(contact.serverUrl);
              await targetPb.collection('messages').create(body: msgBody);
            } catch (errTarget) {
              debugPrint("Fehler beim Senden an Zielserver ${contact.serverUrl}: $errTarget");
            }
          }

          // Contact in active_chats eintragen, damit der Chat in Adlos App immer sichtbar ist
          final prefs = await SharedPreferences.getInstance();
          final activeChats = prefs.getStringList('active_chats') ?? [];
          if (!activeChats.contains(contact.id)) {
            activeChats.add(contact.id);
            await prefs.setStringList('active_chats', activeChats);
          }
        }
      }
    } catch (e) {
      debugPrint("Fehler beim Senden der Aufgaben-Nachricht: $e");
    }
  }
}
