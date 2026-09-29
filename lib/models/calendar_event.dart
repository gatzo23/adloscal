class CalendarEvent {
  final String id;
  final String title;
  final String description;
  final DateTime startDateTime;
  final DateTime endDateTime;
  final bool isAllDay;
  final List<String> assignedMemberIds;
  final List<String> assignedGroupIds;
  final String creatorId;
  final String creatorName;
  final int reminderMinutes;
  final bool isCompleted;
  final int colorValue;
  final String? photoBase64;
  final String? locationName;
  final double? latitude;
  final double? longitude;

  CalendarEvent({
    required this.id,
    required this.title,
    this.description = '',
    required this.startDateTime,
    required this.endDateTime,
    this.isAllDay = false,
    this.assignedMemberIds = const [],
    this.assignedGroupIds = const [],
    required this.creatorId,
    required this.creatorName,
    this.reminderMinutes = 30,
    this.isCompleted = false,
    this.colorValue = 0xFF6366F1,
    this.photoBase64,
    this.locationName,
    this.latitude,
    this.longitude,
  });

  bool get hasLocation =>
      (locationName != null && locationName!.trim().isNotEmpty) ||
      (latitude != null && longitude != null);

  bool get hasCoordinates => latitude != null && longitude != null;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'startDateTime': startDateTime.toIso8601String(),
        'endDateTime': endDateTime.toIso8601String(),
        'isAllDay': isAllDay,
        'assignedMemberIds': assignedMemberIds,
        'assignedGroupIds': assignedGroupIds,
        'creatorId': creatorId,
        'creatorName': creatorName,
        'reminderMinutes': reminderMinutes,
        'isCompleted': isCompleted,
        'colorValue': colorValue,
        if (photoBase64 != null) 'photoBase64': photoBase64,
        if (locationName != null && locationName!.isNotEmpty) 'locationName': locationName,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
      };

  factory CalendarEvent.fromJson(Map<String, dynamic> json) {
    return CalendarEvent(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Termin',
      description: json['description']?.toString() ?? '',
      startDateTime: json['startDateTime'] != null
          ? DateTime.parse(json['startDateTime'].toString())
          : DateTime.now(),
      endDateTime: json['endDateTime'] != null
          ? DateTime.parse(json['endDateTime'].toString())
          : DateTime.now().add(const Duration(hours: 1)),
      isAllDay: json['isAllDay'] == true,
      assignedMemberIds: (json['assignedMemberIds'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      assignedGroupIds: (json['assignedGroupIds'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      creatorId: json['creatorId']?.toString() ?? '',
      creatorName: json['creatorName']?.toString() ?? '',
      reminderMinutes: json['reminderMinutes'] is int
          ? json['reminderMinutes']
          : 30,
      isCompleted: json['isCompleted'] == true,
      colorValue: json['colorValue'] is int ? json['colorValue'] : 0xFF6366F1,
      photoBase64: json['photoBase64']?.toString(),
      locationName: json['locationName']?.toString(),
      latitude: json['latitude'] is num
          ? (json['latitude'] as num).toDouble()
          : (json['latitude'] != null ? double.tryParse(json['latitude'].toString()) : null),
      longitude: json['longitude'] is num
          ? (json['longitude'] as num).toDouble()
          : (json['longitude'] != null ? double.tryParse(json['longitude'].toString()) : null),
    );
  }

  CalendarEvent copyWith({
    String? id,
    String? title,
    String? description,
    DateTime? startDateTime,
    DateTime? endDateTime,
    bool? isAllDay,
    List<String>? assignedMemberIds,
    List<String>? assignedGroupIds,
    String? creatorId,
    String? creatorName,
    int? reminderMinutes,
    bool? isCompleted,
    int? colorValue,
    String? photoBase64,
    String? locationName,
    double? latitude,
    double? longitude,
  }) {
    return CalendarEvent(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      startDateTime: startDateTime ?? this.startDateTime,
      endDateTime: endDateTime ?? this.endDateTime,
      isAllDay: isAllDay ?? this.isAllDay,
      assignedMemberIds: assignedMemberIds ?? this.assignedMemberIds,
      assignedGroupIds: assignedGroupIds ?? this.assignedGroupIds,
      creatorId: creatorId ?? this.creatorId,
      creatorName: creatorName ?? this.creatorName,
      reminderMinutes: reminderMinutes ?? this.reminderMinutes,
      isCompleted: isCompleted ?? this.isCompleted,
      colorValue: colorValue ?? this.colorValue,
      photoBase64: photoBase64 ?? this.photoBase64,
      locationName: locationName ?? this.locationName,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
    );
  }
}
