import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pocketbase/pocketbase.dart';
import '../models/contact_model.dart';
import '../services/pocketbase_sync_service.dart';

class QRScannerDialog extends StatefulWidget {
  final VoidCallback onContactAdded;

  const QRScannerDialog({
    super.key,
    required this.onContactAdded,
  });

  @override
  State<QRScannerDialog> createState() => _QRScannerDialogState();
}

class _QRScannerDialogState extends State<QRScannerDialog> {
  final MobileScannerController controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  bool _hasScanned = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<String?> _showNameInputDialog(BuildContext context, String defaultName) async {
    final textController = TextEditingController(text: defaultName == 'Adlos Mitglied' ? '' : defaultName);
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E2E),
        title: const Row(
          children: [
            Icon(Icons.person_add, color: Color(0xFF6366F1)),
            SizedBox(width: 8),
            Text('Mitglied benennen', style: TextStyle(color: Colors.white, fontSize: 18)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Gescannter Adlos-QR-Code erkannt! Gib den Namen des Kontakts für deinen Kalender ein:',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: textController,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Name der Person',
                labelStyle: const TextStyle(color: Colors.white70),
                hintText: 'z.B. Mama, Papa, Peter...',
                filled: true,
                fillColor: const Color(0xFF2A2A3D),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('Überspringen'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6366F1)),
            onPressed: () => Navigator.pop(ctx, textController.text.trim()),
            child: const Text('Speichern', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _onDetect(BarcodeCapture capture) async {
    if (_hasScanned) return;
    final List<Barcode> barcodes = capture.barcodes;
    for (final barcode in barcodes) {
      final String? rawValue = barcode.rawValue;
      if (rawValue != null && rawValue.isNotEmpty) {
        setState(() => _hasScanned = true);
        controller.stop();

        try {
          final Map<String, dynamic> parsed = jsonDecode(rawValue);
          final action = parsed['action']?.toString() ?? '';

          if (action == 'adlos_group') {
            final id = parsed['id']?.toString() ?? 'grp_${DateTime.now().millisecondsSinceEpoch}';
            final name = parsed['name']?.toString() ?? 'Adlos Gruppe';
            final List membersList = parsed['members'] is List ? parsed['members'] : [];
            final List<String> memberIds = membersList.map((m) => m['id']?.toString() ?? '').where((s) => s.isNotEmpty).toList();

            // Füge alle Gruppenmitglieder als Einzelkontakte hinzu
            for (final m in membersList) {
              if (m is Map) {
                final mId = m['id']?.toString() ?? '';
                final mName = m['name']?.toString() ?? '';
                if (mId.isNotEmpty && mName.isNotEmpty) {
                  await ContactModel.addContact(mId, mName, 'https://pocket.nextbee.org');
                }
              }
            }

            // Füge die Gruppe selbst als Gruppen-Kontakt hinzu
            await ContactModel.addContact(id, name, 'https://pocket.nextbee.org', isGroup: true, memberIds: memberIds);
            widget.onContactAdded();

            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Gruppe "$name" mit ${memberIds.length} Mitgliedern hinzugefügt!'),
                  backgroundColor: Colors.amber.shade800,
                ),
              );
              Navigator.pop(context);
            }
            return;
          }

          if (action == 'adlos_invite' || action == 'chad_invite' || action == 'adlos_contact') {
            String id = parsed['creator_id']?.toString() ?? parsed['id']?.toString() ?? '';
            String name = parsed['creator_name']?.toString() ?? parsed['name']?.toString() ?? '';
            final serverUrl = parsed['server_url']?.toString() ?? parsed['home_server']?.toString() ?? 'https://pocket.nextbee.org';
            final inviteId = parsed['invite_id']?.toString() ?? '';

            // 1. Versuche Einladungsdetails direkt aus PocketBase zu beziehen
            if (inviteId.isNotEmpty) {
              try {
                final pb = PocketBase(serverUrl);
                final record = await pb.collection('invites').getOne(inviteId);
                final cName = record.getStringValue('creator_name');
                final cId = record.getStringValue('creator_id');
                if (cName.isNotEmpty) name = cName;
                if (cId.isNotEmpty) id = cId;
              } catch (e) {
                debugPrint("Konnte Einladungsdaten nicht von PocketBase abrufen: $e");
              }
            }

            if (id.isEmpty) {
              id = 'adlos_user_${DateTime.now().millisecondsSinceEpoch}';
            }

            // 2. Wenn der Name unbekannt ist, frage den Nutzer interaktiv nach dem Namen!
            if (name.isEmpty || name == 'Adlos Mitglied') {
              if (mounted) {
                final enteredName = await _showNameInputDialog(context, name);
                if (enteredName != null && enteredName.isNotEmpty) {
                  name = enteredName;
                } else if (name.isEmpty) {
                  name = 'Adlos Mitglied';
                }
              }
            }

            await ContactModel.addContact(id, name, serverUrl);
            await PocketBaseSyncService.instance.sendPairingHandshake(id, name, serverUrl);
            widget.onContactAdded();

            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Mitglied "$name" via Adlos QR-Code hinzugefügt und gegenseitig verknüpft!'),
                  backgroundColor: Colors.green,
                ),
              );
              Navigator.pop(context);
            }
            return;
          }
        } catch (_) {
          // Plain text fallback or custom contact format
          String name = rawValue.length > 20 ? rawValue.substring(0, 20) : rawValue;
          final id = 'adlos_qr_${rawValue.hashCode}';

          if (mounted) {
            final enteredName = await _showNameInputDialog(context, name);
            if (enteredName != null && enteredName.isNotEmpty) {
              name = enteredName;
            }
          }

          await ContactModel.addContact(id, name, 'https://pocket.nextbee.org');
          widget.onContactAdded();

          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Kontakt "$name" hinzugefügt!'),
                backgroundColor: Colors.green,
              ),
            );
            Navigator.pop(context);
          }
          return;
        }

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Ungültiges Adlos QR-Code-Format!'),
              backgroundColor: Colors.redAccent,
            ),
          );
          setState(() => _hasScanned = false);
          controller.start();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('Adlos QR-Code Scannen'),
        backgroundColor: const Color(0xFF1E1E2E),
        elevation: 0,
        actions: [
          IconButton(
            icon: ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, state, child) {
                return Icon(
                  state.torchState == TorchState.on ? Icons.flash_on : Icons.flash_off,
                  color: Colors.amber,
                );
              },
            ),
            onPressed: () => controller.toggleTorch(),
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: controller,
            onDetect: _onDetect,
          ),
          Center(
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFF6366F1), width: 3),
                borderRadius: BorderRadius.circular(20),
                color: Colors.transparent,
              ),
            ),
          ),
          Positioned(
            bottom: 40,
            left: 20,
            right: 20,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E2E).withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Text(
                'Halte die Kamera über den QR-Code in der Adlos App, um ein Mitglied oder eine Gruppe im Kalender hinzuzufügen.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
