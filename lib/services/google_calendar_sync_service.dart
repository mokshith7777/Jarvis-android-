import 'dart:convert';

import 'package:http/http.dart' as http;

import 'firebase_auth_service.dart';

class JarvisCalendarEvent {
  const JarvisCalendarEvent({
    required this.id,
    required this.title,
    required this.startTime,
    required this.endTime,
    required this.isAllDay,
    this.location,
    this.description,
    this.htmlLink,
  });

  final String id;
  final String title;
  final DateTime startTime;
  final DateTime endTime;
  final bool isAllDay;
  final String? location;
  final String? description;
  final String? htmlLink;

  Map<String, dynamic> toAiTodoPayload() => <String, dynamic>{
        'source': 'google_calendar',
        'externalId': id,
        'title': title,
        'dueAt': startTime.toUtc().toIso8601String(),
        'endAt': endTime.toUtc().toIso8601String(),
        'isAllDay': isAllDay,
        if (location != null && location!.isNotEmpty) 'location': location,
        if (description != null && description!.isNotEmpty) 'notes': description,
        if (htmlLink != null && htmlLink!.isNotEmpty) 'link': htmlLink,
      };

  static JarvisCalendarEvent? fromGoogleJson(Map<String, dynamic> json) {
    final String? id = json['id'] as String?;
    final Map<String, dynamic>? startMap =
        json['start'] as Map<String, dynamic>?;
    final Map<String, dynamic>? endMap =
        json['end'] as Map<String, dynamic>?;
    if (id == null || startMap == null || endMap == null) return null;

    final String? startRaw =
        (startMap['dateTime'] ?? startMap['date']) as String?;
    final String? endRaw = (endMap['dateTime'] ?? endMap['date']) as String?;
    if (startRaw == null || endRaw == null) return null;

    final DateTime? parsedStart = DateTime.tryParse(startRaw);
    final DateTime? parsedEnd = DateTime.tryParse(endRaw);
    if (parsedStart == null || parsedEnd == null ||
        !parsedEnd.isAfter(parsedStart)) {
      return null;
    }

    final bool allDay =
        startMap['dateTime'] == null && startMap['date'] != null;
    return JarvisCalendarEvent(
      id: id,
      title: ((json['summary'] as String?) ?? '').trim().isEmpty
          ? 'Untitled Event'
          : (json['summary'] as String).trim(),
      startTime: parsedStart,
      endTime: parsedEnd,
      isAllDay: allDay,
      location: (json['location'] as String?)?.trim(),
      description: (json['description'] as String?)?.trim(),
      htmlLink: (json['htmlLink'] as String?)?.trim(),
    );
  }
}

class GoogleCalendarSyncService {
  GoogleCalendarSyncService({
    required FirebaseAuthService authService,
    http.Client? httpClient,
  })  : _authService = authService,
        _httpClient = httpClient ?? http.Client();

  final FirebaseAuthService _authService;
  final http.Client _httpClient;
  static const String _calendarBaseUrl =
      'https://www.googleapis.com/calendar/v3/calendars/primary/events';

  Future<List<JarvisCalendarEvent>> fetchUpcomingEvents({
    int daysAhead = 7,
    int maxResults = 25,
    bool interactiveAuthIfNeeded = false,
  }) async {
    if (daysAhead < 1 || daysAhead > 365) {
      throw ArgumentError.value(daysAhead, 'daysAhead', 'Must be 1..365');
    }
    if (maxResults < 1 || maxResults > 2500) {
      throw ArgumentError.value(maxResults, 'maxResults', 'Must be 1..2500');
    }

    final accessToken = await _authService.getCalendarAccessToken(
      interactiveIfNeeded: interactiveAuthIfNeeded,
    );
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError(
        'No Google Calendar access token available. Sign in and grant Calendar read access first.',
      );
    }

    final nowUtc = DateTime.now().toUtc();
    final windowEndUtc = nowUtc.add(Duration(days: daysAhead));
    final uri = Uri.parse(_calendarBaseUrl).replace(
      queryParameters: <String, String>{
        'singleEvents': 'true',
        'orderBy': 'startTime',
        'timeMin': nowUtc.toIso8601String(),
        'timeMax': windowEndUtc.toIso8601String(),
        'maxResults': '$maxResults',
      },
    );

    final response = await _httpClient.get(
      uri,
      headers: <String, String>{
        'Authorization': 'Bearer $accessToken',
        'Accept': 'application/json',
      },
    ).timeout(const Duration(seconds: 30));

    if (response.statusCode != 200) {
      throw Exception(
        'Google Calendar API error (${response.statusCode}): ${response.body}',
      );
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final items = decoded['items'] as List<dynamic>? ?? <dynamic>[];
    return items
        .whereType<Map<String, dynamic>>()
        .where((item) => item['status'] != 'cancelled')
        .map(JarvisCalendarEvent.fromGoogleJson)
        .whereType<JarvisCalendarEvent>()
        .toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> buildAiTodoBatch({
    int daysAhead = 7,
    bool interactiveAuthIfNeeded = false,
  }) async {
    final events = await fetchUpcomingEvents(
      daysAhead: daysAhead,
      interactiveAuthIfNeeded: interactiveAuthIfNeeded,
    );
    return events
        .map((event) => event.toAiTodoPayload())
        .toList(growable: false);
  }

  void dispose() => _httpClient.close();
}
