import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/calendar_event.dart';
import '../models/contact_model.dart';
import '../services/calendar_service.dart';
import '../services/pocketbase_sync_service.dart';
import '../services/deep_link_service.dart';
import '../services/app_interlocking_service.dart';
import '../components/qr_scanner_dialog.dart';
import '../components/qr_invite_dialog.dart';
import '../services/location_service.dart';
import '../components/osm_map_preview.dart';
import '../components/location_picker_dialog.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  DateTime _selectedDate = DateTime.now();
  String _viewMode = 'day'; // 'day', 'week', 'month', 'agenda'
  List<CalendarEvent> _events = [];
  List<ContactModel> _contacts = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
    PocketBaseSyncService.instance.init(onDataChanged: _refreshData);
    DeepLinkService.instance.init(onTaskImported: _refreshData);
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);
    await PocketBaseSyncService.instance.reloadUsername();
    final savedMode = await CalendarService.instance.getSavedViewMode();
    final events = await CalendarService.instance.loadEvents();
    final contacts = await ContactModel.getContacts();

    if (mounted) {
      setState(() {
        _viewMode = savedMode;
        _events = events;
        _contacts = contacts;
        _isLoading = false;
      });

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          AppInterlockingService.instance.checkAndPromptProfileImport(
            context,
            onProfileImported: _refreshData,
          );
        }
      });
    }
  }

  Future<void> _refreshData() async {
    await PocketBaseSyncService.instance.reloadUsername();
    final events = await CalendarService.instance.loadEvents();
    final contacts = await ContactModel.getContacts();
    if (mounted) {
      setState(() {
        _events = events;
        _contacts = contacts;
      });
    }
  }

  void _changeViewMode(String mode) {
    setState(() {
      _viewMode = mode;
    });
    CalendarService.instance.saveViewMode(mode);
  }

  void _goToToday() {
    setState(() {
      _selectedDate = DateTime.now();
    });
  }

  void _navigateDate(int delta) {
    setState(() {
      if (_viewMode == 'day') {
        _selectedDate = _selectedDate.add(Duration(days: delta));
      } else if (_viewMode == 'week') {
        _selectedDate = _selectedDate.add(Duration(days: delta * 7));
      } else if (_viewMode == 'month') {
        _selectedDate = DateTime(_selectedDate.year, _selectedDate.month + delta, 1);
      } else {
        _selectedDate = _selectedDate.add(Duration(days: delta));
      }
    });
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  List<DateTime> _daysInWeek(DateTime date) {
    final monday = date.subtract(Duration(days: date.weekday - 1));
    return List.generate(7, (i) => DateTime(monday.year, monday.month, monday.day + i));
  }

  List<CalendarEvent> _eventsForDate(DateTime date) {
    return _events.where((e) {
      return _isSameDay(e.startDateTime, date) ||
          (e.startDateTime.isBefore(date.add(const Duration(days: 1))) &&
              e.endDateTime.isAfter(date));
    }).toList();
  }

  // --- TERMIN ERSTELLEN & BEARBEITEN (MUSS-FELDER VALIDIERUNG & FOTO) ---
  void _showSelectAdlosContactDialog(StateSetter setModalState) async {
    final adlosContacts = await ContactModel.getAdlosAppContacts();
    if (!mounted) return;

    if (adlosContacts.isEmpty) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E1E2E),
          title: const Text('Keine Adlos-Kontakte gefunden', style: TextStyle(color: Colors.white, fontSize: 18)),
          content: const Text(
            'Es wurden noch keine Kontakte in der Adlos App gefunden. Bitte scanne zuerst einen QR-Code in der Adlos App oder in AdlosCal.',
            style: TextStyle(color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E2E),
        title: const Text('Person für Kalender freischalten', style: TextStyle(color: Colors.white, fontSize: 18)),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: adlosContacts.length,
            itemBuilder: (context, index) {
              final c = adlosContacts[index];
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: Color(c.colorValue),
                  child: Text(c.name.isNotEmpty ? c.name[0].toUpperCase() : '?', style: const TextStyle(color: Colors.white)),
                ),
                title: Text(c.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                subtitle: const Text('Klicken zum Freischalten im Kalender', style: TextStyle(color: Colors.white54, fontSize: 11)),
                onTap: () async {
                  await ContactModel.addContactFromAdlosTask(c.id, c.name, c.serverUrl);
                  final updated = await ContactModel.getContacts();
                  if (ctx.mounted) Navigator.pop(ctx);
                  setModalState(() {
                    _contacts = updated;
                  });
                  _refreshData();
                },
              );
            },
          ),
        ),
      ),
    );
  }

  void _showAddEditEventDialog({CalendarEvent? existingEvent}) async {
    await PocketBaseSyncService.instance.reloadUsername();
    final latestContacts = await ContactModel.getContacts();
    _contacts = latestContacts;

    final isEdit = existingEvent != null;
    final titleController = TextEditingController(text: existingEvent?.title ?? '');
    final descController = TextEditingController(text: existingEvent?.description ?? '');
    DateTime startDate = existingEvent?.startDateTime ?? _selectedDate;
    DateTime endDate = existingEvent?.endDateTime ?? startDate.add(const Duration(hours: 1));
    bool isAllDay = existingEvent?.isAllDay ?? false;
    int reminderMins = existingEvent?.reminderMinutes ?? 30;
    String? photoBase64 = existingEvent?.photoBase64;
    String? locationName = existingEvent?.locationName;
    double? latitude = existingEvent?.latitude;
    double? longitude = existingEvent?.longitude;
    final locationController = TextEditingController(text: locationName ?? '');
    bool isSearchingLocation = false;
    List<LocationSearchResult> locationSuggestions = [];

    final List<String> selectedMemberIds = List.from(existingEvent?.assignedMemberIds ?? []);
    final List<String> selectedGroupIds = List.from(existingEvent?.assignedGroupIds ?? []);

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E1E2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            // Bestimme die Farbe des Termins automatisch anhand der zugewiesenen Person
            int eventColor = 0xFF6366F1;
            if (selectedMemberIds.isNotEmpty) {
              final assignedContact = _contacts.firstWhere(
                (c) => c.id == selectedMemberIds.first,
                orElse: () => ContactModel(id: '', name: '', serverUrl: ''),
              );
              if (assignedContact.id.isNotEmpty) {
                eventColor = assignedContact.colorValue;
              }
            }

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                top: 20,
                left: 20,
                right: 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Icon(
                              isEdit ? Icons.edit_calendar : Icons.event_available,
                              color: Color(eventColor),
                              size: 28,
                            ),
                            const SizedBox(width: 10),
                            Text(
                              isEdit ? 'Termin bearbeiten' : 'Neuer Termin / Aufgabe',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.grey),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const Divider(color: Colors.white24, height: 24),

                    // MUSS-FELD 1: TITEL / NAME DES TERMINS
                    TextField(
                      controller: titleController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: 'Name der Aufgabe / Termins * (Pflichtfeld)',
                        labelStyle: const TextStyle(color: Colors.amberAccent),
                        hintText: 'z.B. Arzttermin, Müll rausbringen, Hausaufgaben',
                        hintStyle: const TextStyle(color: Colors.white38),
                        prefixIcon: Icon(Icons.assignment, color: Color(eventColor)),
                        filled: true,
                        fillColor: const Color(0xFF2A2A3D),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: Colors.amberAccent, width: 1),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // MUSS-FELD 2 & 3: PERSON(EN) ZUWEISEN
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Zugewiesene Person(en) *:',
                          style: TextStyle(color: Colors.amberAccent, fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        Row(
                          children: [
                            TextButton.icon(
                              icon: const Icon(Icons.person_add, size: 15, color: Colors.cyanAccent),
                              label: const Text('Aus Adlos', style: TextStyle(color: Colors.cyanAccent, fontSize: 12)),
                              onPressed: () => _showSelectAdlosContactDialog(setModalState),
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.qr_code_scanner, size: 15, color: Color(0xFF6366F1)),
                              label: const Text('QR-Scan', style: TextStyle(color: Color(0xFF6366F1), fontSize: 12)),
                              onPressed: () {
                                _openQRModal(context, () async {
                                  final updatedContacts = await ContactModel.getContacts();
                                  setModalState(() {
                                    _contacts = updatedContacts;
                                  });
                                });
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    _contacts.isEmpty
                        ? Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Colors.amberAccent.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.amberAccent.withValues(alpha: 0.5)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.info_outline, color: Colors.amberAccent),
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Text(
                                    'Noch kein Kalender-Mitglied zugewiesen. Wähle oben "Aus Adlos" oder "QR-Scan", um eine Person freizuschalten.',
                                    style: TextStyle(color: Colors.white70, fontSize: 12),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _contacts.map((contact) {
                              final isAssigned = contact.isGroup
                                  ? selectedGroupIds.contains(contact.id)
                                  : selectedMemberIds.contains(contact.id);
                              final contactColor = Color(contact.colorValue);

                              return FilterChip(
                                label: Text(contact.name),
                                avatar: CircleAvatar(
                                  backgroundColor: contactColor,
                                  child: Text(
                                    contact.name.isNotEmpty ? contact.name[0].toUpperCase() : '?',
                                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                selected: isAssigned,
                                selectedColor: contactColor.withValues(alpha: 0.5),
                                checkmarkColor: Colors.white,
                                side: BorderSide(color: contactColor, width: 1.5),
                                labelStyle: TextStyle(
                                  color: isAssigned ? Colors.white : Colors.white70,
                                  fontWeight: isAssigned ? FontWeight.bold : FontWeight.normal,
                                ),
                                backgroundColor: const Color(0xFF2A2A3D),
                                onSelected: (selected) {
                                  setModalState(() {
                                    if (contact.isGroup) {
                                      if (selected) {
                                        selectedGroupIds.add(contact.id);
                                      } else {
                                        selectedGroupIds.remove(contact.id);
                                      }
                                    } else {
                                      if (selected) {
                                        selectedMemberIds.add(contact.id);
                                      } else {
                                        selectedMemberIds.remove(contact.id);
                                      }
                                    }
                                  });
                                },
                              );
                            }).toList(),
                          ),
                    const SizedBox(height: 16),

                    // MUSS-FELD 4 & 5: DATUM UND UHRZEIT
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: startDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2035),
                              );
                              if (picked != null) {
                                setModalState(() {
                                  startDate = DateTime(
                                    picked.year,
                                    picked.month,
                                    picked.day,
                                    startDate.hour,
                                    startDate.minute,
                                  );
                                  if (endDate.isBefore(startDate)) {
                                    endDate = startDate.add(const Duration(hours: 1));
                                  }
                                });
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF2A2A3D),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Colors.amberAccent.withValues(alpha: 0.5)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('Datum * (Pflichtfeld)', style: TextStyle(color: Colors.amberAccent, fontSize: 11)),
                                  const SizedBox(height: 4),
                                  Text(
                                    DateFormat('dd.MM.yyyy').format(startDate),
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (!isAllDay) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: InkWell(
                              onTap: () async {
                                final time = await showTimePicker(
                                  context: context,
                                  initialTime: TimeOfDay.fromDateTime(startDate),
                                );
                                if (time != null) {
                                  setModalState(() {
                                    startDate = DateTime(
                                      startDate.year,
                                      startDate.month,
                                      startDate.day,
                                      time.hour,
                                      time.minute,
                                    );
                                    if (endDate.isBefore(startDate)) {
                                      endDate = startDate.add(const Duration(hours: 1));
                                    }
                                  });
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF2A2A3D),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: Colors.amberAccent.withValues(alpha: 0.5)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Uhrzeit * (Pflichtfeld)', style: TextStyle(color: Colors.amberAccent, fontSize: 11)),
                                    const SizedBox(height: 4),
                                    Text(
                                      DateFormat('HH:mm').format(startDate),
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 14),

                    // OPTIONALE BESCHREIBUNG
                    TextField(
                      controller: descController,
                      style: const TextStyle(color: Colors.white),
                      maxLines: 2,
                      decoration: InputDecoration(
                        labelText: 'Beschreibung / Notiz (optional)',
                        labelStyle: const TextStyle(color: Colors.white70),
                        prefixIcon: const Icon(Icons.notes, color: Colors.grey),
                        filled: true,
                        fillColor: const Color(0xFF2A2A3D),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // STANDORT / ORT (OPENSTREETMAP)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.location_on, color: Colors.tealAccent, size: 18),
                                SizedBox(width: 6),
                                Text(
                                  'Standort / Ort (OpenStreetMap)',
                                  style: TextStyle(color: Colors.tealAccent, fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                              ],
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.map, size: 16, color: Colors.tealAccent),
                              label: const Text('Auf Karte wählen', style: TextStyle(color: Colors.tealAccent, fontSize: 12)),
                              onPressed: () async {
                                final picked = await LocationPickerDialog.show(
                                  context,
                                  initialLocationName: locationName,
                                  initialLatitude: latitude,
                                  initialLongitude: longitude,
                                );
                                if (picked != null) {
                                  setModalState(() {
                                    locationName = picked.locationName;
                                    latitude = picked.latitude;
                                    longitude = picked.longitude;
                                    locationController.text = picked.locationName;
                                    locationSuggestions = [];
                                  });
                                }
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: locationController,
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            labelText: 'Adresse oder Ort eingeben',
                            labelStyle: const TextStyle(color: Colors.white70),
                            hintText: 'z.B. Alexanderplatz, Berlin oder Praxis Dr. Müller',
                            hintStyle: const TextStyle(color: Colors.white38),
                            prefixIcon: const Icon(Icons.place_outlined, color: Colors.tealAccent),
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isSearchingLocation)
                                  const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.tealAccent),
                                    ),
                                  )
                                else
                                  IconButton(
                                    icon: const Icon(Icons.search, color: Colors.tealAccent),
                                    tooltip: 'Ort suchen',
                                    onPressed: () async {
                                      final q = locationController.text.trim();
                                      if (q.length < 2) return;
                                      setModalState(() => isSearchingLocation = true);
                                      final results = await LocationService.instance.searchPlaces(q);
                                      setModalState(() {
                                        isSearchingLocation = false;
                                        locationSuggestions = results;
                                      });
                                    },
                                  ),
                                if (locationController.text.isNotEmpty || latitude != null)
                                  IconButton(
                                    icon: const Icon(Icons.clear, color: Colors.white54, size: 18),
                                    tooltip: 'Standort löschen',
                                    onPressed: () {
                                      setModalState(() {
                                        locationController.clear();
                                        locationName = null;
                                        latitude = null;
                                        longitude = null;
                                        locationSuggestions = [];
                                      });
                                    },
                                  ),
                              ],
                            ),
                            filled: true,
                            fillColor: const Color(0xFF2A2A3D),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onSubmitted: (val) async {
                            if (val.trim().length < 2) return;
                            setModalState(() => isSearchingLocation = true);
                            final results = await LocationService.instance.searchPlaces(val.trim());
                            setModalState(() {
                              isSearchingLocation = false;
                              locationSuggestions = results;
                            });
                          },
                        ),
                        if (locationSuggestions.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Container(
                            constraints: const BoxConstraints(maxHeight: 140),
                            decoration: BoxDecoration(
                              color: const Color(0xFF232336),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: Colors.tealAccent.withValues(alpha: 0.3)),
                            ),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: locationSuggestions.length,
                              separatorBuilder: (_, _) => const Divider(color: Colors.white10, height: 1),
                              itemBuilder: (ctx, idx) {
                                final s = locationSuggestions[idx];
                                return ListTile(
                                  dense: true,
                                  leading: const Icon(Icons.location_on, color: Colors.tealAccent, size: 18),
                                  title: Text(
                                    s.displayName,
                                    style: const TextStyle(color: Colors.white, fontSize: 12),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () {
                                    setModalState(() {
                                      locationName = s.displayName;
                                      latitude = s.latitude;
                                      longitude = s.longitude;
                                      locationController.text = s.displayName;
                                      locationSuggestions = [];
                                    });
                                  },
                                );
                              },
                            ),
                          ),
                        ],
                        if (latitude != null && longitude != null) ...[
                          const SizedBox(height: 10),
                          OsmMapPreview(
                            latitude: latitude!,
                            longitude: longitude!,
                            locationName: locationName,
                            height: 160,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 14),

                    // GANZTÄGIG SWITCH
                    SwitchListTile(
                      title: const Text('Ganztägiger Termin', style: TextStyle(color: Colors.white)),
                      value: isAllDay,
                      activeTrackColor: Color(eventColor),
                      contentPadding: EdgeInsets.zero,
                      onChanged: (val) {
                        setModalState(() {
                          isAllDay = val;
                        });
                      },
                    ),

                    // ERINNERUNG DROPDOWN (0, 30, 60, 90 Min, 1 Tag)
                    DropdownButtonFormField<int>(
                      initialValue: reminderMins,
                      dropdownColor: const Color(0xFF2A2A3D),
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        labelText: 'Erinnerung (Vorwarnzeit)',
                        labelStyle: const TextStyle(color: Colors.white70),
                        prefixIcon: const Icon(Icons.notifications_active, color: Colors.amber),
                        filled: true,
                        fillColor: const Color(0xFF2A2A3D),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('Pünktlich (0 Min. vorher)')),
                        DropdownMenuItem(value: 30, child: Text('30 Min. vorher')),
                        DropdownMenuItem(value: 60, child: Text('60 Min. vorher (1 Std.)')),
                        DropdownMenuItem(value: 90, child: Text('90 Min. vorher (1,5 Std.)')),
                        DropdownMenuItem(value: 1440, child: Text('1 Tag vorher')),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setModalState(() => reminderMins = val);
                        }
                      },
                    ),
                    const SizedBox(height: 16),

                    // KANN-FELD: FOTO ANHÄNGEN
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Foto anhängen (optional):',
                          style: TextStyle(color: Colors.white70, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.add_a_photo, size: 18, color: Colors.cyanAccent),
                          label: Text(photoBase64 != null ? 'Foto ändern' : 'Foto wählen'),
                          onPressed: () async {
                            final picker = ImagePicker();
                            final XFile? img = await picker.pickImage(
                              source: ImageSource.gallery,
                              maxWidth: 800,
                              maxHeight: 800,
                              imageQuality: 75,
                            );
                            if (img != null) {
                              final bytes = await img.readAsBytes();
                              setModalState(() {
                                photoBase64 = base64Encode(bytes);
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    if (photoBase64 != null && photoBase64!.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.memory(
                              base64Decode(photoBase64!),
                              height: 140,
                              width: double.infinity,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            top: 6,
                            right: 6,
                            child: CircleAvatar(
                              backgroundColor: Colors.black54,
                              child: IconButton(
                                icon: const Icon(Icons.delete, color: Colors.redAccent, size: 18),
                                onPressed: () {
                                  setModalState(() {
                                    photoBase64 = null;
                                  });
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    const SizedBox(height: 20),

                    // SPEICHERN BUTTON MIT VALIDIERUNG DER MUSS-FELDER
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.save, color: Colors.white),
                        label: Text(
                          isEdit ? 'Termin aktualisieren' : 'Termin eintragen',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Color(eventColor),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        ),
                        onPressed: () async {
                          final title = titleController.text.trim();
                          if (title.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Muss-Feld fehlt: Bitte Name / Titel der Aufgabe eingeben!'),
                                backgroundColor: Colors.redAccent,
                              ),
                            );
                            return;
                          }

                          if (selectedMemberIds.isEmpty && selectedGroupIds.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Muss-Feld fehlt: Bitte mindestens eine zugewiesene Person auswählen!'),
                                backgroundColor: Colors.redAccent,
                              ),
                            );
                            return;
                          }

                          final event = CalendarEvent(
                            id: existingEvent?.id ?? 'evt_${DateTime.now().millisecondsSinceEpoch}',
                            title: title,
                            description: descController.text.trim(),
                            startDateTime: startDate,
                            endDateTime: isAllDay
                                ? DateTime(startDate.year, startDate.month, startDate.day, 23, 59)
                                : endDate,
                            isAllDay: isAllDay,
                            assignedMemberIds: selectedMemberIds,
                            assignedGroupIds: selectedGroupIds,
                            creatorId: PocketBaseSyncService.instance.myContactId,
                            creatorName: PocketBaseSyncService.instance.myUsername,
                            reminderMinutes: reminderMins,
                            colorValue: eventColor,
                            photoBase64: photoBase64,
                            isCompleted: existingEvent?.isCompleted ?? false,
                            locationName: locationName != null && locationName!.isNotEmpty
                                ? locationName
                                : (locationController.text.trim().isNotEmpty
                                    ? locationController.text.trim()
                                    : null),
                            latitude: latitude,
                            longitude: longitude,
                          );

                          await CalendarService.instance.addOrUpdateEvent(event);
                          await PocketBaseSyncService.instance.sendTaskNotification(event);
                          _refreshData();

                          if (ctx.mounted) Navigator.pop(ctx);
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showEditProfileDialog() {
    final textController = TextEditingController(text: PocketBaseSyncService.instance.myUsername);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E2E),
        title: const Row(
          children: [
            Icon(Icons.person, color: Color(0xFF6366F1)),
            SizedBox(width: 8),
            Text('Dein Name im Kalender', style: TextStyle(color: Colors.white, fontSize: 18)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Dieser Name wird bei zugewiesenen Terminen und Nachrichten in der Adlos App angezeigt:',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: textController,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Dein Name',
                labelStyle: const TextStyle(color: Colors.white70),
                filled: true,
                fillColor: const Color(0xFF2A2A3D),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.download, size: 16, color: Color(0xFF6366F1)),
                label: const Text('Aus Adlos App importieren', style: TextStyle(color: Color(0xFF6366F1), fontSize: 12, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Color(0xFF6366F1)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                onPressed: () async {
                  final profile = await AppInterlockingService.instance.getSiblingProfile();
                  if (profile != null && profile['username'] != null && profile['username']!.isNotEmpty) {
                    textController.text = profile['username']!;
                    if (profile['my_contact_id'] != null && profile['my_contact_id']!.isNotEmpty) {
                      final prefs = await SharedPreferences.getInstance();
                      await prefs.setString('my_contact_id', profile['my_contact_id']!);
                    }
                  } else {
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('Kein Name in Adlos App gefunden. Bitte zuerst Adlos App öffnen & Name eingeben.')),
                      );
                    }
                  }
                },
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF6366F1)),
            onPressed: () async {
              final newName = textController.text.trim();
              if (newName.isNotEmpty) {
                await PocketBaseSyncService.instance.updateUsername(newName);
                _refreshData();
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Speichern', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _openQRModal(BuildContext context, VoidCallback onContactsUpdated) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1E1E2E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (bContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Adlos QR-Code Schnittstelle',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Scanne Personen oder Gruppen aus der Adlos App ein. Den Mitgliedern wird automatisch eine eigene, eindeutige Farbe zugewiesen.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.qr_code_scanner, color: Colors.white),
                        label: const Text(
                          'QR-Code scannen',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          backgroundColor: const Color(0xFF6366F1),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () {
                          Navigator.pop(bContext);
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => QRScannerDialog(
                                onContactAdded: () {
                                  onContactsUpdated();
                                  _refreshData();
                                },
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.qr_code, color: Colors.white),
                        label: const Text('Mein QR-Code', style: TextStyle(color: Colors.white)),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: const BorderSide(color: Colors.white38),
                        ),
                        onPressed: () {
                          Navigator.pop(bContext);
                          showDialog(
                            context: context,
                            builder: (ctx) => QRInviteDialog(myName: PocketBaseSyncService.instance.myUsername),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // --- MAIN BUILD & VIEWS ---

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF12121A),
      appBar: AppBar(
        titleSpacing: 8,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/app_icon.png',
                width: 26,
                height: 26,
              ),
            ),
            const SizedBox(width: 8),
            const Flexible(
              child: Text(
                'AdlosCal',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.white),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF1E1E2E),
        elevation: 0,
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 2.0),
            child: InkWell(
              onTap: _showEditProfileDialog,
              borderRadius: BorderRadius.circular(16),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.person, size: 14, color: Colors.white),
                    const SizedBox(width: 4),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 75),
                      child: Text(
                        PocketBaseSyncService.instance.myUsername,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          IconButton(
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(),
            icon: const Icon(Icons.qr_code_scanner, color: Colors.white70, size: 20),
            onPressed: () => _openQRModal(context, _refreshData),
          ),
          PopupMenuButton<String>(
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(),
            icon: const Icon(Icons.more_vert, color: Colors.white70, size: 20),
            color: const Color(0xFF1E1E2E),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            onSelected: (value) async {
              if (value == 'refresh') {
                await _refreshData();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Kalenderdaten aktualisiert'), backgroundColor: Color(0xFF6366F1)),
                  );
                }
              } else if (value == 'clear_all') {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    backgroundColor: const Color(0xFF1E1E2E),
                    title: const Text('Alle Termine löschen?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    content: const Text(
                      'Möchtest du wirklich ALLE gespeicherten Test-Termine und Aufgaben unwiderruflich löschen?',
                      style: TextStyle(color: Colors.white70),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogCtx, false),
                        child: const Text('Abbrechen', style: TextStyle(color: Colors.white54)),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                        onPressed: () => Navigator.pop(dialogCtx, true),
                        child: const Text('Alle löschen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                );
                if (confirm == true) {
                  await CalendarService.instance.clearAllEvents();
                  await _refreshData();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Alle Termine wurden gelöscht'), backgroundColor: Colors.redAccent),
                    );
                  }
                }
              }
            },
            itemBuilder: (popupCtx) => [
              const PopupMenuItem(
                value: 'refresh',
                child: Row(
                  children: [
                    Icon(Icons.refresh, color: Colors.white70, size: 18),
                    SizedBox(width: 10),
                    Text('Aktualisieren', style: TextStyle(color: Colors.white)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'clear_all',
                child: Row(
                  children: [
                    Icon(Icons.delete_sweep, color: Colors.redAccent, size: 18),
                    SizedBox(width: 10),
                    Text('Alle Termine löschen', style: TextStyle(color: Colors.redAccent)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          _buildHeader(),
          _buildViewSelector(),
          _buildContactsBar(),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF6366F1)))
                : _buildSelectedView(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: const Color(0xFF6366F1),
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text('Neuer Termin', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        onPressed: () => _showAddEditEventDialog(),
      ),
    );
  }

  Widget _buildHeader() {
    final title = _viewMode == 'month'
        ? DateFormat('MMMM yyyy', 'de_DE').format(_selectedDate)
        : DateFormat('EEEE, d. MMMM yyyy', 'de_DE').format(_selectedDate);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E2E),
        border: Border(bottom: BorderSide(color: Colors.white12)),
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left, color: Colors.white),
            onPressed: () => _navigateDate(-1),
          ),
          Expanded(
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right, color: Colors.white),
            onPressed: () => _navigateDate(1),
          ),
          const SizedBox(width: 6),
          ActionChip(
            avatar: const Icon(Icons.today, size: 16, color: Colors.white),
            label: const Text('Heute', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            backgroundColor: const Color(0xFF6366F1),
            onPressed: _goToToday,
          ),
        ],
      ),
    );
  }

  Widget _buildViewSelector() {
    return Container(
      color: const Color(0xFF1E1E2E),
      padding: const EdgeInsets.only(left: 16, right: 16, bottom: 12),
      child: Row(
        children: [
          _modeButton('day', 'Tag', Icons.view_day),
          const SizedBox(width: 8),
          _modeButton('week', 'Woche', Icons.view_week),
          const SizedBox(width: 8),
          _modeButton('month', 'Monat', Icons.calendar_month),
          const SizedBox(width: 8),
          _modeButton('agenda', 'Agenda', Icons.list_alt),
        ],
      ),
    );
  }

  Widget _modeButton(String modeKey, String label, IconData icon) {
    final isSelected = _viewMode == modeKey;
    return Expanded(
      child: InkWell(
        onTap: () => _changeViewMode(modeKey),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF6366F1) : const Color(0xFF2A2A3D),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: isSelected ? Colors.white : Colors.white60),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: isSelected ? Colors.white : Colors.white60,
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContactsBar() {
    return Container(
      color: const Color(0xFF1E1E2E),
      padding: const EdgeInsets.only(left: 16, right: 16, bottom: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            InkWell(
              onTap: () => _openQRModal(context, _refreshData),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF6366F1).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF6366F1)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.qr_code_scanner, size: 14, color: Color(0xFF6366F1)),
                    SizedBox(width: 4),
                    Text('+ Koppeln', style: TextStyle(color: Color(0xFF6366F1), fontSize: 11, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (_contacts.isEmpty)
              const Text(
                'Keine Kontakte gekoppelt',
                style: TextStyle(color: Colors.white38, fontSize: 11, fontStyle: FontStyle.italic),
              )
            else
              ..._contacts.map((c) {
                final color = Color(c.colorValue);
                return Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: color.withValues(alpha: 0.7)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                        radius: 5,
                        backgroundColor: color,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        c.name,
                        style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectedView() {
    switch (_viewMode) {
      case 'day':
        return _buildDayView();
      case 'week':
        return _buildWeekView();
      case 'month':
        return _buildMonthView();
      case 'agenda':
      default:
        return _buildAgendaView();
    }
  }

  // 1. TAGESANSICHT (Day View)
  Widget _buildDayView() {
    final dayEvents = _eventsForDate(_selectedDate);
    final now = DateTime.now();
    final isToday = _isSameDay(_selectedDate, now);

    return ListView.builder(
      itemCount: 24,
      itemBuilder: (context, hour) {
        final hourEvents = dayEvents.where((e) => e.startDateTime.hour == hour).toList();

        return Container(
          height: 64,
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.white10)),
          ),
          child: Stack(
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 55,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8.0, top: 4.0),
                      child: Text(
                        '${hour.toString().padLeft(2, '0')}:00',
                        style: const TextStyle(color: Colors.white38, fontSize: 11),
                      ),
                    ),
                  ),
                  const VerticalDivider(color: Colors.white10, width: 1),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: hourEvents.map((evt) => _buildEventBarTile(evt)).toList(),
                    ),
                  ),
                ],
              ),
              if (isToday && now.hour == hour)
                Positioned(
                  top: (now.minute / 60.0) * 64,
                  left: 50,
                  right: 0,
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(color: Colors.redAccent, shape: BoxShape.circle),
                      ),
                      Expanded(
                        child: Container(height: 2, color: Colors.redAccent),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  // 2. WOCHENANSICHT (Week View)
  Widget _buildWeekView() {
    final days = _daysInWeek(_selectedDate);

    return Column(
      children: [
        Container(
          color: const Color(0xFF1E1E2E),
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: days.map((day) {
              final isSelected = _isSameDay(day, _selectedDate);
              final isToday = _isSameDay(day, DateTime.now());
              final dayEventsCount = _eventsForDate(day).length;

              return Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _selectedDate = day),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: isSelected ? const Color(0xFF6366F1) : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      children: [
                        Text(
                          DateFormat('EEE', 'de_DE').format(day),
                          style: TextStyle(
                            color: isSelected ? Colors.white : Colors.white60,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: isToday && !isSelected ? Colors.amber.withValues(alpha: 0.3) : Colors.transparent,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${day.day}',
                            style: TextStyle(
                              color: isSelected ? Colors.white : (isToday ? Colors.amber : Colors.white),
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (dayEventsCount > 0)
                          Container(
                            margin: const EdgeInsets.only(top: 2),
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(color: Colors.greenAccent, shape: BoxShape.circle),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const Divider(color: Colors.white12, height: 1),

        Expanded(
          child: _eventsForDate(_selectedDate).isEmpty
              ? _buildEmptyState('Keine Termine für den ${DateFormat('dd.MM.yyyy').format(_selectedDate)}')
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: _eventsForDate(_selectedDate).map((e) => _buildEventCard(e)).toList(),
                ),
        ),
      ],
    );
  }

  // 3. MONATSANSICHT (Month View)
  Widget _buildMonthView() {
    final firstDayOfMonth = DateTime(_selectedDate.year, _selectedDate.month, 1);
    final daysInMonthCount = DateTime(_selectedDate.year, _selectedDate.month + 1, 0).day;
    final startingWeekday = firstDayOfMonth.weekday;

    final totalGridCells = ((daysInMonthCount + startingWeekday - 1) / 7.0).ceil() * 7;

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          color: const Color(0xFF1E1E2E),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Text('Mo', style: TextStyle(color: Colors.white60, fontSize: 12)),
              Text('Di', style: TextStyle(color: Colors.white60, fontSize: 12)),
              Text('Mi', style: TextStyle(color: Colors.white60, fontSize: 12)),
              Text('Do', style: TextStyle(color: Colors.white60, fontSize: 12)),
              Text('Fr', style: TextStyle(color: Colors.white60, fontSize: 12)),
              Text('Sa', style: TextStyle(color: Colors.white60, fontSize: 12)),
              Text('So', style: TextStyle(color: Colors.white60, fontSize: 12)),
            ],
          ),
        ),

        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: totalGridCells,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            childAspectRatio: 1.2,
          ),
          itemBuilder: (context, index) {
            final dayNumber = index - (startingWeekday - 2);
            if (dayNumber < 1 || dayNumber > daysInMonthCount) {
              return const SizedBox.shrink();
            }

            final cellDate = DateTime(_selectedDate.year, _selectedDate.month, dayNumber);
            final isSelected = _isSameDay(cellDate, _selectedDate);
            final isToday = _isSameDay(cellDate, DateTime.now());
            final cellEvents = _eventsForDate(cellDate);

            return GestureDetector(
              onTap: () => setState(() => _selectedDate = cellDate),
              child: Container(
                margin: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: isSelected
                      ? const Color(0xFF6366F1)
                      : (isToday ? const Color(0xFF2A2A3D) : const Color(0xFF1E1E2E)),
                  borderRadius: BorderRadius.circular(10),
                  border: isToday && !isSelected
                      ? Border.all(color: Colors.amber, width: 1.5)
                      : null,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      '$dayNumber',
                      style: TextStyle(
                        color: isSelected ? Colors.white : (isToday ? Colors.amber : Colors.white),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (cellEvents.isNotEmpty)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: cellEvents.take(3).map((e) {
                          return Container(
                            margin: const EdgeInsets.symmetric(horizontal: 1, vertical: 2),
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: Color(e.colorValue),
                              shape: BoxShape.circle,
                            ),
                          );
                        }).toList(),
                      ),
                  ],
                ),
              ),
            );
          },
        ),

        const Divider(color: Colors.white12, height: 1),

        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Termine am ${DateFormat('dd.MM.yyyy').format(_selectedDate)}:',
                style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              if (_eventsForDate(_selectedDate).isEmpty)
                _buildEmptyState('Keine Einträge für diesen Tag.')
              else
                ..._eventsForDate(_selectedDate).map((e) => _buildEventCard(e)),
            ],
          ),
        ),
      ],
    );
  }

  // 4. AGENDA / LISTANSICHT (Agenda View)
  Widget _buildAgendaView() {
    if (_events.isEmpty) {
      return _buildEmptyState('Noch keine Termine vorhanden. Tippe auf "+" um einen neuen Termin zu erstellen!');
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: _events.length,
      itemBuilder: (context, index) {
        final evt = _events[index];
        return _buildEventCard(evt);
      },
    );
  }

  // --- EVENT KARTEN ---

  Widget _buildEventBarTile(CalendarEvent evt) {
    return InkWell(
      onTap: () => _showEventDetailsModal(evt),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.only(top: 4, right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Color(evt.colorValue).withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            if (evt.hasLocation)
              const Padding(
                padding: EdgeInsets.only(right: 4),
                child: Icon(Icons.location_on, color: Colors.tealAccent, size: 12),
              ),
            Expanded(
              child: Text(
                evt.title,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  decoration: evt.isCompleted ? TextDecoration.lineThrough : null,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              evt.isAllDay ? 'Ganztägig' : DateFormat('HH:mm').format(evt.startDateTime),
              style: const TextStyle(color: Colors.white70, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }

  void _showEventDetailsModal(CalendarEvent evt) {
    final color = Color(evt.colorValue);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.85,
        ),
        decoration: const BoxDecoration(
          color: Color(0xFF1E1E2E),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Griff-Leiste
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

              // Titel mit Farb-Akzent
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 5,
                    height: 32,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      evt.title,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        decoration: evt.isCompleted ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white60),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(color: Colors.white10),
              const SizedBox(height: 12),

              // DATUM & UHRZEIT
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.calendar_today_rounded, color: color, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          DateFormat('EEEE, dd. MMMM yyyy', 'de_DE').format(evt.startDateTime),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          evt.isAllDay
                              ? 'Ganztägiger Termin'
                              : '${DateFormat('HH:mm').format(evt.startDateTime)} Uhr - ${DateFormat('HH:mm').format(evt.endDateTime)} Uhr',
                          style: const TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              if (evt.reminderMinutes > 0) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Icon(Icons.notifications_active_outlined, color: Colors.amberAccent, size: 18),
                    const SizedBox(width: 8),
                    Text(
                      'Erinnerung: ${evt.reminderMinutes} Minuten vorher',
                      style: const TextStyle(color: Colors.amberAccent, fontSize: 12, fontWeight: FontWeight.w500),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 16),
              const Divider(color: Colors.white10),
              const SizedBox(height: 12),

              // ERSTELLER (CREATOR)
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.person_rounded, color: Color(0xFF10B981), size: 20),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Erstellt von', style: TextStyle(color: Colors.white54, fontSize: 11)),
                      const SizedBox(height: 2),
                      Text(
                        evt.creatorName.isNotEmpty ? evt.creatorName : 'Adlos App',
                        style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                    ],
                  ),
                ],
              ),

              // ZUGEWIESENE KONTAKTE / GRUPPEN
              if (evt.assignedMemberIds.isNotEmpty || evt.assignedGroupIds.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text('Eingeladene Personen / Gruppen:', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ...evt.assignedMemberIds.map((mId) {
                      final contact = _contacts.firstWhere(
                        (c) => c.id == mId,
                        orElse: () => ContactModel(id: mId, name: mId, serverUrl: ''),
                      );
                      final chipColor = Color(contact.colorValue);
                      return Chip(
                        avatar: CircleAvatar(
                          backgroundColor: chipColor,
                          child: Text(
                            contact.name.isNotEmpty ? contact.name[0].toUpperCase() : '?',
                            style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ),
                        label: Text(contact.name, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                        backgroundColor: chipColor.withValues(alpha: 0.25),
                        side: BorderSide(color: chipColor.withValues(alpha: 0.8)),
                      );
                    }),
                    ...evt.assignedGroupIds.map((gId) {
                      final contact = _contacts.firstWhere(
                        (c) => c.id == gId,
                        orElse: () => ContactModel(id: gId, name: 'Gruppe', serverUrl: '', isGroup: true),
                      );
                      final chipColor = Color(contact.colorValue);
                      return Chip(
                        avatar: CircleAvatar(
                          backgroundColor: chipColor,
                          child: const Icon(Icons.group, color: Colors.white, size: 12),
                        ),
                        label: Text(contact.name, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                        backgroundColor: chipColor.withValues(alpha: 0.25),
                        side: BorderSide(color: chipColor.withValues(alpha: 0.8)),
                      );
                    }),
                  ],
                ),
              ],

              // STANDORT (OPENSTREETMAP)
              if (evt.hasLocation) ...[
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.location_on, color: Colors.tealAccent, size: 18),
                        SizedBox(width: 6),
                        Text('Standort (OpenStreetMap):', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    if (evt.hasCoordinates)
                      TextButton.icon(
                        icon: const Icon(Icons.directions, color: Colors.cyanAccent, size: 16),
                        label: const Text('Route berechnen', style: TextStyle(color: Colors.cyanAccent, fontSize: 12, fontWeight: FontWeight.bold)),
                        onPressed: () {
                          LocationService.instance.startRouteNavigation(
                            latitude: evt.latitude!,
                            longitude: evt.longitude!,
                            title: evt.locationName ?? evt.title,
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A2A3D),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.place, color: Colors.tealAccent, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          evt.locationName ?? '${evt.latitude}, ${evt.longitude}',
                          style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.3),
                        ),
                      ),
                    ],
                  ),
                ),
                if (evt.hasCoordinates) ...[
                  const SizedBox(height: 10),
                  OsmMapPreview(
                    latitude: evt.latitude!,
                    longitude: evt.longitude!,
                    locationName: evt.locationName,
                    height: 200,
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.teal,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                        ),
                        icon: const Icon(Icons.directions, color: Colors.white, size: 18),
                        label: const Text('Route starten', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        onPressed: () {
                          if (evt.hasCoordinates) {
                            LocationService.instance.startRouteNavigation(
                              latitude: evt.latitude!,
                              longitude: evt.longitude!,
                              title: evt.locationName ?? evt.title,
                            );
                          } else if (evt.locationName != null) {
                            LocationService.instance.searchPlaces(evt.locationName!).then((results) {
                              if (results.isNotEmpty) {
                                LocationService.instance.startRouteNavigation(
                                  latitude: results.first.latitude,
                                  longitude: results.first.longitude,
                                  title: evt.locationName,
                                );
                              }
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Colors.tealAccent),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                        ),
                        icon: const Icon(Icons.map, color: Colors.tealAccent, size: 18),
                        label: const Text('In OSM öffnen', style: TextStyle(color: Colors.tealAccent, fontSize: 13, fontWeight: FontWeight.bold)),
                        onPressed: () {
                          if (evt.hasCoordinates) {
                            LocationService.instance.openInOpenStreetMapApp(
                              latitude: evt.latitude!,
                              longitude: evt.longitude!,
                              title: evt.locationName ?? evt.title,
                            );
                          } else if (evt.locationName != null) {
                            LocationService.instance.searchPlaces(evt.locationName!).then((results) {
                              if (results.isNotEmpty) {
                                LocationService.instance.openInOpenStreetMapApp(
                                  latitude: results.first.latitude,
                                  longitude: results.first.longitude,
                                  title: evt.locationName,
                                );
                              }
                            });
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],

              // BESCHREIBUNG
              const SizedBox(height: 16),
              const Text('Beschreibung:', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF2A2A3D),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white10),
                ),
                child: Text(
                  evt.description.isNotEmpty ? evt.description : 'Keine Beschreibung angegeben.',
                  style: TextStyle(
                    color: evt.description.isNotEmpty ? Colors.white : Colors.white38,
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ),

              // FOTO
              if (evt.photoBase64 != null && evt.photoBase64!.isNotEmpty) ...[
                const SizedBox(height: 16),
                const Text('Angehängtes Foto:', style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                GestureDetector(
                  onTap: () {
                    showDialog(
                      context: ctx,
                      builder: (dialogCtx) => Dialog(
                        backgroundColor: Colors.transparent,
                        insetPadding: const EdgeInsets.all(10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Align(
                              alignment: Alignment.topRight,
                              child: IconButton(
                                icon: const Icon(Icons.close, color: Colors.white, size: 30),
                                onPressed: () => Navigator.pop(dialogCtx),
                              ),
                            ),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Image.memory(
                                base64Decode(evt.photoBase64!),
                                fit: BoxFit.contain,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Stack(
                      alignment: Alignment.bottomRight,
                      children: [
                        Image.memory(
                          base64Decode(evt.photoBase64!),
                          height: 220,
                          width: double.infinity,
                          fit: BoxFit.cover,
                        ),
                        Container(
                          margin: const EdgeInsets.all(8),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.7),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.zoom_in, color: Colors.white, size: 16),
                              SizedBox(width: 4),
                              Text('Großansicht', style: TextStyle(color: Colors.white, fontSize: 11)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 24),

              // BUTTONS: EDIT & DELETE
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF6366F1),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.edit, color: Colors.white, size: 18),
                      label: const Text('Bearbeiten', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showAddEditEventDialog(existingEvent: evt);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.redAccent.withValues(alpha: 0.2),
                      side: const BorderSide(color: Colors.redAccent),
                      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.delete, color: Colors.redAccent, size: 18),
                    label: const Text('Löschen', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold)),
                    onPressed: () async {
                      final confirm = await showDialog<bool>(
                        context: ctx,
                        builder: (delCtx) => AlertDialog(
                          backgroundColor: const Color(0xFF1E1E2E),
                          title: const Text('Termin löschen?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          content: Text('Möchtest du "${evt.title}" wirklich löschen?', style: const TextStyle(color: Colors.white70)),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(delCtx, false),
                              child: const Text('Abbrechen', style: TextStyle(color: Colors.white54)),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
                              onPressed: () => Navigator.pop(delCtx, true),
                              child: const Text('Löschen', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ),
                      );
                      if (confirm == true) {
                        if (ctx.mounted) Navigator.pop(ctx);
                        await CalendarService.instance.deleteEvent(evt.id);
                        await _refreshData();
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Termin "${evt.title}" gelöscht'),
                              backgroundColor: Colors.redAccent,
                            ),
                          );
                        }
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEventCard(CalendarEvent evt) {
    final color = Color(evt.colorValue);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: const Color(0xFF1E1E2E),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: color.withValues(alpha: 0.5), width: 1.5),
      ),
      child: InkWell(
        onTap: () => _showEventDetailsModal(evt),
        child: Padding(
          padding: const EdgeInsets.all(14.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Checkbox(
                    value: evt.isCompleted,
                    activeColor: color,
                    onChanged: (val) async {
                      if (val != null) {
                        await CalendarService.instance.toggleEventCompletion(evt.id, val);
                        _refreshData();
                      }
                    },
                  ),
                  Container(
                    width: 4,
                    height: 48,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          evt.title,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                            decoration: evt.isCompleted ? TextDecoration.lineThrough : null,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(Icons.access_time, size: 14, color: Colors.white60),
                            const SizedBox(width: 4),
                            Text(
                              evt.isAllDay
                                  ? 'Ganztägig (${DateFormat('dd.MM.yyyy').format(evt.startDateTime)})'
                                  : '${DateFormat('dd.MM.yyyy HH:mm').format(evt.startDateTime)} - ${DateFormat('HH:mm').format(evt.endDateTime)}',
                              style: const TextStyle(color: Colors.white60, fontSize: 12),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(Icons.person_outline, size: 14, color: Color(0xFF10B981)),
                            const SizedBox(width: 4),
                            Text(
                              evt.creatorName.isNotEmpty ? evt.creatorName : 'Adlos App',
                              style: const TextStyle(color: Color(0xFF10B981), fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        if (evt.hasLocation) ...[
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const Icon(Icons.location_on, size: 14, color: Colors.tealAccent),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  evt.locationName ?? 'Standort auf Karte',
                                  style: const TextStyle(color: Colors.tealAccent, fontSize: 12),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (evt.assignedMemberIds.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: evt.assignedMemberIds.map((mId) {
                              final contact = _contacts.firstWhere(
                                (c) => c.id == mId,
                                orElse: () => ContactModel(id: mId, name: mId, serverUrl: ''),
                              );
                              final chipColor = Color(contact.colorValue);
                              return Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: chipColor.withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: chipColor.withValues(alpha: 0.6)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.person, size: 12, color: chipColor),
                                    const SizedBox(width: 4),
                                    Text(
                                      contact.name,
                                      style: TextStyle(color: chipColor, fontSize: 11, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                        if (evt.description.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            evt.description,
                            style: const TextStyle(color: Colors.white38, fontSize: 12),
                          ),
                        ],
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_vert, color: Colors.white60),
                    color: const Color(0xFF2A2A3D),
                    onSelected: (action) async {
                      if (action == 'edit') {
                        _showAddEditEventDialog(existingEvent: evt);
                      } else if (action == 'delete') {
                        await CalendarService.instance.deleteEvent(evt.id);
                        _refreshData();
                      }
                    },
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(
                        value: 'edit',
                        child: Row(
                          children: [
                            Icon(Icons.edit, color: Colors.white, size: 18),
                            SizedBox(width: 8),
                            Text('Bearbeiten', style: TextStyle(color: Colors.white)),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(Icons.delete, color: Colors.redAccent, size: 18),
                            SizedBox(width: 8),
                            Text('Löschen', style: TextStyle(color: Colors.redAccent)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              // ANGESCHLOSSENES FOTO (KANN-FELD ANZEIGE)
              if (evt.photoBase64 != null && evt.photoBase64!.isNotEmpty) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.memory(
                    base64Decode(evt.photoBase64!),
                    height: 160,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(String text) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.event_note, size: 48, color: Colors.white24),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white38, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
