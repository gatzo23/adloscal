import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ContactModel {
  final String id;
  final String name;
  final String serverUrl;
  final bool isGroup;
  final List<String>? memberIds;
  final String? avatarBase64;
  final int colorValue;

  static const List<int> distinctColors = [
    0xFF6366F1, // Indigo
    0xFF10B981, // Emerald Green
    0xFFF59E0B, // Amber Orange
    0xFFEF4444, // Coral Red
    0xFF8B5CF6, // Deep Purple
    0xFF06B6D4, // Bright Cyan
    0xFFEC4899, // Hot Pink
    0xFF84CC16, // Lime Green
    0xFF0284C7, // Ocean Blue
    0xFFF97316, // Sunset Orange
    0xFFD946EF, // Magenta
    0xFF14B8A6, // Teal
  ];

  ContactModel({
    required this.id,
    required this.name,
    required this.serverUrl,
    this.isGroup = false,
    this.memberIds,
    this.avatarBase64,
    int? colorValue,
  }) : colorValue = colorValue ?? distinctColors[id.hashCode.abs() % distinctColors.length];

  factory ContactModel.fromJson(Map<String, dynamic> json, [int defaultIndex = 0]) {
    final String cId = json['id'] ?? '';
    final int assignedColor = json['color_value'] is int
        ? json['color_value']
        : distinctColors[(cId.isNotEmpty ? cId.hashCode.abs() : defaultIndex) % distinctColors.length];

    final List<String>? members = json['member_ids'] is List
        ? (json['member_ids'] as List).map((e) => e.toString()).toList()
        : null;

    return ContactModel(
      id: cId,
      name: json['name'] ?? '',
      serverUrl: json['server_url'] ?? '',
      isGroup: json['is_group'] ?? false,
      memberIds: members,
      avatarBase64: json['avatar_base64'],
      colorValue: assignedColor,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'server_url': serverUrl,
        'is_group': isGroup,
        if (memberIds != null) 'member_ids': memberIds,
        'color_value': colorValue,
        if (avatarBase64 != null) 'avatar_base64': avatarBase64,
      };

  /// Liest alle in der Adlos App (chad) vorhandenen Kontakte
  static Future<List<ContactModel>> getAdlosAppContacts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final List<ContactModel> list = [];
    final String? jsonStr = prefs.getString('contacts_list');
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final List decoded = jsonDecode(jsonStr);
        for (int i = 0; i < decoded.length; i++) {
          final item = decoded[i];
          if (item is Map) {
            final Map<String, dynamic> map = Map<String, dynamic>.from(item);
            list.add(ContactModel.fromJson(map, i));
          }
        }
      } catch (_) {}
    }
    return list;
  }

  static Future<List<ContactModel>> getContacts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final List<ContactModel> list = [];
    final Set<String> addedIds = {};

    void parseJsonStr(String? jsonStr) {
      if (jsonStr == null || jsonStr.isEmpty) return;
      try {
        final List decoded = jsonDecode(jsonStr);
        for (int i = 0; i < decoded.length; i++) {
          final item = decoded[i];
          if (item is Map) {
            final Map<String, dynamic> map = Map<String, dynamic>.from(item);
            final String cId = map['id']?.toString() ?? map['contact_id']?.toString() ?? map['sender_id']?.toString() ?? '';
            final String cName = map['name']?.toString() ?? map['username']?.toString() ?? map['display_name']?.toString() ?? map['sender_name']?.toString() ?? map['sender']?.toString() ?? '';
            final String normName = cName.replaceAll(RegExp(r'[^a-zA-Z]'), '').toLowerCase();
            final String identifier = cId.isNotEmpty ? cId : normName;
            if (identifier.isNotEmpty && !addedIds.contains(identifier) && (normName.isEmpty || !addedIds.contains(normName))) {
              addedIds.add(identifier);
              if (normName.isNotEmpty) addedIds.add(normName);
              list.add(ContactModel.fromJson({
                'id': cId.isNotEmpty ? cId : 'c_${cName.hashCode.abs()}',
                'name': cName.isNotEmpty ? cName : 'Adlos-Mitglied',
                'server_url': map['server_url'] ?? map['home_server'] ?? '',
                'is_group': map['is_group'] ?? false,
                'color_value': map['color_value'],
                'avatar_base64': map['avatar_base64'],
              }, i));
            }
          }
        }
      } catch (_) {}
    }

    // Zuerst offizielle Adlos-Kontakte aus contacts_list laden (PocketBase IDs)
    parseJsonStr(prefs.getString('contacts_list'));
    parseJsonStr(prefs.getString('adlos_contacts_list'));

    // Dann explizite AdlosCal-Kontakte aus adlos_calendar_contacts_v2 ergänzen
    parseJsonStr(prefs.getString('adlos_calendar_contacts_v2'));

    return list;
  }

  static Future<bool> saveContacts(List<ContactModel> contacts) async {
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = jsonEncode(contacts.map((e) => e.toJson()).toList());
    await prefs.setString('adlos_calendar_contacts_v2', jsonStr);
    await prefs.setString('contacts_list', jsonStr);
    await prefs.setString('adlos_contacts_list', jsonStr);
    return true;
  }

  static Future<bool> addContactFromAdlosTask(
    String id,
    String name,
    String sUrl,
  ) async {
    if (id.isEmpty && name.isEmpty) return false;
    final contacts = await getContacts();
    final cleanName = name.trim().isEmpty ? 'Adlos-Mitglied' : name.trim();
    final normName = cleanName.replaceAll(RegExp(r'[^a-zA-Z]'), '').toLowerCase();
    final existing = contacts.firstWhere(
      (c) {
        if (id.isNotEmpty && c.id == id) return true;
        final cNorm = c.name.replaceAll(RegExp(r'[^a-zA-Z]'), '').toLowerCase();
        return cNorm.isNotEmpty && normName.isNotEmpty && (cNorm == normName || cNorm.startsWith(normName) || normName.startsWith(cNorm));
      },
      orElse: () => ContactModel(id: '', name: '', serverUrl: ''),
    );
    if (existing.id.isNotEmpty) {
      return false; // Kein Duplikat anlegen!
    }
    return await addContact(id.isNotEmpty ? id : 'c_${cleanName.hashCode.abs()}', cleanName, sUrl);
  }

  static Future<bool> addContact(
    String id,
    String name,
    String sUrl, {
    bool isGroup = false,
    List<String>? memberIds,
    String? avatarBase64,
  }) async {
    final contacts = await getContacts();
    final index = contacts.indexWhere((c) => c.id == id);

    // Eindeutige Farbe für neues Mitglied bestimmen, um Farbdopplung zu vermeiden
    int assignedColor = distinctColors[contacts.length % distinctColors.length];

    if (index >= 0) {
      contacts[index] = ContactModel(
        id: id,
        name: name,
        serverUrl: sUrl,
        isGroup: isGroup,
        memberIds: memberIds ?? contacts[index].memberIds,
        avatarBase64: avatarBase64 ?? contacts[index].avatarBase64,
        colorValue: contacts[index].colorValue,
      );
    } else {
      contacts.add(ContactModel(
        id: id,
        name: name,
        serverUrl: sUrl,
        isGroup: isGroup,
        memberIds: memberIds,
        avatarBase64: avatarBase64,
        colorValue: assignedColor,
      ));
    }
    await saveContacts(contacts);

    // Synchronisiere den Kontakt direkt mit contacts_list & active_chats für die Adlos App (chad)
    try {
      final prefs = await SharedPreferences.getInstance();
      final String existingContactsJson = prefs.getString('contacts_list') ?? '[]';
      final List<dynamic> contactsList = jsonDecode(existingContactsJson);
      final cIdx = contactsList.indexWhere((item) => item is Map && item['id'] == id);
      final newContactMap = {
        'id': id,
        'name': name,
        'server_url': sUrl,
        'is_group': isGroup,
      };
      if (cIdx >= 0) {
        contactsList[cIdx] = newContactMap;
      } else {
        contactsList.add(newContactMap);
      }
      await prefs.setString('contacts_list', jsonEncode(contactsList));

      final activeChats = prefs.getStringList('active_chats') ?? [];
      if (!activeChats.contains(id)) {
        activeChats.add(id);
        await prefs.setStringList('active_chats', activeChats);
      }
    } catch (e) {
      debugPrint("Fehler beim Synchronisieren des Kontakts in Adlos contacts_list: $e");
    }

    return index < 0;
  }
}
