import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../models/contact_model.dart';
import '../services/pocketbase_sync_service.dart';

class QRInviteDialog extends StatefulWidget {
  final String myName;

  const QRInviteDialog({
    super.key,
    required this.myName,
  });

  @override
  State<QRInviteDialog> createState() => _QRInviteDialogState();
}

class _QRInviteDialogState extends State<QRInviteDialog> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<ContactModel> _contacts = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadContacts();
  }

  void _loadContacts() async {
    final list = await ContactModel.getContacts();
    if (mounted) {
      setState(() {
        _contacts = list;
      });
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String myId = PocketBaseSyncService.instance.myContactId.isEmpty
        ? 'cal_user_1001'
        : PocketBaseSyncService.instance.myContactId;
    final String displayName = widget.myName.isEmpty ? 'Kalender Nutzer' : widget.myName;

    final personalPayload = jsonEncode({
      'action': 'adlos_contact',
      'id': myId,
      'name': displayName,
      'server_url': 'https://pocket.nextbee.org',
    });

    final groupPayload = jsonEncode({
      'action': 'adlos_group',
      'id': 'grp_family_101',
      'name': 'Familie & Freunde',
      'is_group': true,
      'members': _contacts.map((c) => {'id': c.id, 'name': c.name}).toList(),
    });

    return Dialog(
      backgroundColor: const Color(0xFF1E1E2E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TabBar(
              controller: _tabController,
              indicatorColor: const Color(0xFF6366F1),
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white54,
              tabs: const [
                Tab(text: 'Mein Personen-QR'),
                Tab(text: 'Gruppen-QR'),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 330,
              child: TabBarView(
                controller: _tabController,
                children: [
                  // Personal Tab
                  Column(
                    children: [
                      const Text(
                        'Dieser QR-Code verbindet dich direkt mit anderen Kalendern & Adlos-Nutzern (ohne DB-Eintrag).',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: QrImageView(
                          data: personalPayload,
                          version: QrVersions.auto,
                          size: 190.0,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        displayName,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ],
                  ),
                  // Group Tab
                  Column(
                    children: [
                      const Text(
                        'Scanne diesen Gruppen-QR-Code, um eine gemeinsame Kalender-Gruppe mit allen Mitgliedern zu erstellen.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: QrImageView(
                          data: groupPayload,
                          version: QrVersions.auto,
                          size: 190.0,
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Gruppe: Familie & Freunde',
                        style: TextStyle(color: Colors.amber, fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6366F1),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () => Navigator.pop(context),
                child: const Text('Schließen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
