import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pocketbase_sync_service.dart';

class AppInterlockingService {
  static const MethodChannel _channel = MethodChannel('com.example.adlos/interlocking');

  static final AppInterlockingService instance = AppInterlockingService._internal();
  AppInterlockingService._internal();

  /// Fragt das Profil der jeweils installierten Partner-App (Adlos / Superapp) ab
  Future<Map<String, String>?> getSiblingProfile() async {
    try {
      final result = await _channel.invokeMethod('getSiblingProfile');
      if (result is Map) {
        final username = result['username']?.toString().trim() ?? '';
        final contactId = result['my_contact_id']?.toString().trim() ?? '';
        final serverUrl = result['server_url']?.toString().trim() ?? '';
        final contactsJson = result['contacts_json']?.toString().trim() ?? '';
        final tasksJson = result['scheduled_tasks_json']?.toString().trim() ?? '';

        final prefs = await SharedPreferences.getInstance();
        if (contactsJson.isNotEmpty && contactsJson != '[]') {
          await prefs.setString('contacts_list', contactsJson);
          await prefs.setString('adlos_contacts_list', contactsJson);
        }
        if (tasksJson.isNotEmpty && tasksJson != '[]') {
          await prefs.setString('scheduled_tasks', tasksJson);
        }
        if (contactId.isNotEmpty) {
          await prefs.setString('my_contact_id', contactId);
        }
        if (username.isNotEmpty) {
          await prefs.setString('username', username);
          await prefs.setString('my_username', username);
        }
        if (serverUrl.isNotEmpty) {
          await prefs.setString('server_url', serverUrl);
        }

        if (username.isNotEmpty) {
          return {
            'username': username,
            'my_contact_id': contactId,
            'server_url': serverUrl,
            'contacts_json': contactsJson,
            'scheduled_tasks_json': tasksJson,
          };
        }
      }
    } catch (_) {}
    return null;
  }

  /// Prüft beim Start, ob ein Profil aus der Adlos App übernommen werden kann und zeigt gegebenenfalls den Dialog
  Future<void> checkAndPromptProfileImport(
    BuildContext context, {
    required VoidCallback onProfileImported,
  }) async {
    final profile = await getSiblingProfile();
    if (profile == null) return;

    final String siblingName = profile['username'] ?? '';
    final String siblingId = profile['my_contact_id'] ?? '';

    if (siblingName.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final bool alreadyPrompted = prefs.getBool('prompted_import_$siblingName') ?? false;
    final String currentName = PocketBaseSyncService.instance.myUsername;

    final bool shouldPrompt = (currentName == 'Kalender Nutzer' || currentName.isEmpty) || (!alreadyPrompted && currentName != siblingName);
    if (shouldPrompt) {
      await prefs.setBool('prompted_import_$siblingName', true);

      if (!context.mounted) return;

      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E1E2E),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.link, color: Color(0xFF6366F1)),
              SizedBox(width: 10),
              Text('Adlos-Profil gefunden', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'In der Adlos App wurde der Name "$siblingName" gefunden.',
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 12),
              const Text(
                'Möchtest du diesen Namen für deinen Kalender übernehmen?',
                style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Nein, anderer Name', style: TextStyle(color: Colors.white54)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6366F1),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () async {
                await PocketBaseSyncService.instance.updateUsername(siblingName);
                if (siblingId.isNotEmpty) {
                  await prefs.setString('my_contact_id', siblingId);
                }
                onProfileImported();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Namen übernehmen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
    }
  }
}
