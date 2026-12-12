import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

import 'settings_service.dart';

/// Optional Firebase identity and Google Calendar integration.
///
/// Firebase sign-in and Calendar scope authorization are deliberately separate:
/// the Calendar scope is requested only after the user explicitly enables it.
class GoogleCalendarService extends ChangeNotifier {
  GoogleCalendarService._();

  static final GoogleCalendarService instance = GoogleCalendarService._();

  // Supply the Web OAuth client ID created in the SAME Google Cloud/Firebase
  // project as this app. Never reuse a client ID from another project.
  static const String _webClientId =
      String.fromEnvironment('JARVIS_GOOGLE_WEB_CLIENT_ID');
  static const List<String> _calendarScopes = [
    'https://www.googleapis.com/auth/calendar.readonly',
    'https://www.googleapis.com/auth/calendar.events',
  ];
  // Firebase Android app configuration is injected at build time. This keeps
  // project configuration consistent across local and CI builds and avoids
  // committing API keys/configuration to source control.
  static const String _projectId =
      String.fromEnvironment('JARVIS_FIREBASE_PROJECT_ID');
  static const String _appId =
      String.fromEnvironment('JARVIS_FIREBASE_ANDROID_APP_ID');
  static const String _senderId =
      String.fromEnvironment('JARVIS_FIREBASE_MESSAGING_SENDER_ID');
  static const String _apiKey = String.fromEnvironment('JARVIS_FIREBASE_API_KEY');

  final GoogleSignIn _googleSignIn = GoogleSignIn.instance;

  bool _initialized = false;
  bool _busy = false;
  String? _error;
  String? _accessToken;
  GoogleSignInAccount? _googleAccount;
  List<Map<String, dynamic>> _events = [];
  Future<void>? _initializing;

  bool get isInitialized => _initialized;
  bool get isBusy => _busy;
  bool get hasGoogleAccount => _googleAccount != null;
  bool get hasCalendarAccess => _accessToken != null && _accessToken!.isNotEmpty;
  String? get error => _error;

  /// Firebase Auth persists its user across launches. The Google account and
  /// short-lived Calendar access token are intentionally re-established only
  /// through an explicit user action after a process restart.
  User? get user => _initialized && Firebase.apps.isNotEmpty
      ? FirebaseAuth.instance.currentUser
      : null;

  List<Map<String, dynamic>> get events => List.unmodifiable(_events);

  Future<void> initialize() async {
    if (_initialized) return;
    final pending = _initializing;
    if (pending != null) return pending;

    final initialization = _initialize();
    _initializing = initialization;
    try {
      await initialization;
    } finally {
      _initializing = null;
    }
  }

  Future<void> _initialize() async {
    // Native Android builds may already have initialized Firebase from
    // google-services.json. Prefer those resolved options over empty
    // --dart-define values; CI builds can still provide explicit options.
    final existingApp =
        Firebase.apps.isNotEmpty ? Firebase.app() : null;
    final options = resolveFirebaseOptions(
      initializedOptions: existingApp?.options,
    );
    _validateRuntimeConfiguration(options);

    if (existingApp == null) {
      await Firebase.initializeApp(options: options);
    }

    // Authentication requests identity only. Calendar scope consent remains
    // isolated in authorizeCalendar().
    await _googleSignIn.initialize(serverClientId: _webClientId);
    _initialized = true;
    _error = null;
    notifyListeners();
  }

  @visibleForTesting
  static FirebaseOptions resolveFirebaseOptions({
    FirebaseOptions? initializedOptions,
  }) {
    return initializedOptions ??
        const FirebaseOptions(
          apiKey: _apiKey,
          appId: _appId,
          messagingSenderId: _senderId,
          projectId: _projectId,
        );
  }

  @visibleForTesting
  static void validateConfiguration({
    required FirebaseOptions options,
    required String webClientId,
  }) {
    final missing = <String>[
      if (options.projectId.isEmpty) 'Firebase projectId',
      if (options.appId.isEmpty) 'Firebase appId',
      if (options.messagingSenderId.isEmpty) 'Firebase messagingSenderId',
      if (options.apiKey.isEmpty) 'Firebase apiKey',
      if (webClientId.isEmpty) 'JARVIS_GOOGLE_WEB_CLIENT_ID',
    ];
    if (missing.isNotEmpty) {
      throw StateError(
        'Google sign-in is not configured. Missing configuration: ${missing.join(', ')}.',
      );
    }

    if (!webClientId.startsWith('${options.messagingSenderId}-') ||
        !webClientId.endsWith('.apps.googleusercontent.com')) {
      throw StateError(
        'Google OAuth configuration mismatch: the Web OAuth client ID must '
        'belong to Firebase project ${options.projectId} '
        '(project number ${options.messagingSenderId}). '
        'Configure JARVIS_GOOGLE_WEB_CLIENT_ID from the same Google Cloud project.',
      );
    }
  }

  void _validateRuntimeConfiguration([FirebaseOptions? resolvedOptions]) {
    final app = Firebase.apps.isNotEmpty ? Firebase.app() : null;
    final options = resolvedOptions ??
        resolveFirebaseOptions(initializedOptions: app?.options);
    validateConfiguration(options: options, webClientId: _webClientId);
  }

  /// Signs in to Firebase. This does not request Calendar access.
  Future<void> connect() async {
    _setBusy(true);
    _error = null;
    try {
      await initialize();
      final account = await _googleSignIn.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw StateError(
          'Google Sign-In did not return an ID token. Verify the Web OAuth client configuration.',
        );
      }

      final credential = GoogleAuthProvider.credential(idToken: idToken);
      await FirebaseAuth.instance.signInWithCredential(credential);
      _googleAccount = account;
      _accessToken = null;
      _events = [];
      notifyListeners();
    } catch (error) {
      _error = _friendlyError(error);
      rethrow;
    } finally {
      _setBusy(false);
    }
  }

  /// Returns an existing Calendar access token, or requests Calendar
  /// authorization only when the caller explicitly allows an interactive flow.
  ///
  /// Firebase sign-in alone does not grant Calendar access. If the app was
  /// restarted and the in-memory Google account is unavailable, the user must
  /// reconnect before authorizing Calendar again.
  Future<String?> getCalendarAccessToken({
    bool interactiveIfNeeded = false,
  }) async {
    await initialize();

    final currentToken = _accessToken;
    if (currentToken != null && currentToken.isNotEmpty) {
      return currentToken;
    }

    if (!interactiveIfNeeded) return null;

    await authorizeCalendar();
    final authorizedToken = _accessToken;
    return authorizedToken == null || authorizedToken.isEmpty
        ? null
        : authorizedToken;
  }

  /// Requests the Calendar scope only after the user taps the authorization
  /// control. This remains a separate consent step from Firebase sign-in.
  Future<void> authorizeCalendar() async {
    _setBusy(true);
    _error = null;
    try {
      await initialize();
      final account = _googleAccount;
      if (account == null) {
        throw StateError('Reconnect your Google account before enabling Calendar access.');
      }

      final authorization =
          await account.authorizationClient.authorizationForScopes(
                _calendarScopes,
              ) ??
              await account.authorizationClient.authorizeScopes(
                const [_calendarScope],
              );

      final token = authorization.accessToken;
      if (token.isEmpty) {
        throw StateError('Google Calendar permission was not granted.');
      }

      _accessToken = token;
      await _refreshEvents();
    } catch (error) {
      _error = _friendlyError(error);
      rethrow;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> refreshEvents() async {
    _setBusy(true);
    _error = null;
    try {
      await initialize();
      await _refreshEvents();
    } catch (error) {
      _error = _friendlyError(error);
      rethrow;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _refreshEvents() async {
    final token = _accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('Enable Google Calendar access first.');
    }

    final now = DateTime.now();
    final localStart = DateTime(now.year, now.month, now.day);
    final localEnd = localStart.add(const Duration(days: 90));
    final headers = {'Authorization': 'Bearer $token'};

    final listUri = Uri.https(
      'www.googleapis.com',
      '/calendar/v3/users/me/calendarList',
      {'showHidden': 'false', 'maxResults': '250'},
    );
    final listResponse = await http.get(listUri, headers: headers);
    if (listResponse.statusCode == 401) {
      await _expireCalendarAuthorization(token);
      throw StateError('Google Calendar authorization expired. Enable Calendar access again.');
    }
    if (listResponse.statusCode == 403) {
      throw StateError(
        'Google Calendar needs calendar-list permission. Reconnect Calendar access and approve the updated read-only calendar scope.',
      );
    }
    if (listResponse.statusCode < 200 || listResponse.statusCode >= 300) {
      throw StateError('Could not list Google calendars (HTTP ${listResponse.statusCode}).');
    }
    final listDecoded = jsonDecode(listResponse.body);
    if (listDecoded is! Map<String, dynamic>) {
      throw const FormatException('Google Calendar returned an invalid calendar list.');
    }
    final listed = (listDecoded['items'] as List? ?? const [])
        .whereType<Map>()
        .map((entry) => Map<String, dynamic>.from(entry))
        .where((entry) => entry['selected'] != false)
        .toList();

    final calendarIds = <String>{};
    final calendars = <String, Map<String, dynamic>>{};
    for (final calendar in listed) {
      final id = (calendar['id'] ?? '').toString();
      if (id.isEmpty) continue;
      calendarIds.add(id);
      calendars[id] = calendar;
    }

    if (SettingsService.instance.includePublicHolidays) {
      final region = SettingsService.instance.calendarHolidayRegion.toUpperCase();
      final holidayId = switch (region) {
        'US' => 'en.usa#holiday@group.v.calendar.google.com',
        'IN' => 'en.indian#holiday@group.v.calendar.google.com',
        _ => '${region.toLowerCase()}.#holiday@group.v.calendar.google.com',
      };
      if (!calendarIds.any((id) => id.contains('#holiday@'))) {
        calendarIds.add(holidayId);
        calendars[holidayId] = {
          'id': holidayId,
          'summary': 'Public Holidays & Festivals ($region)',
          'backgroundColor': '#D6A84B',
        };
      }
    }

    Future<List<Map<String, dynamic>>> fetchCalendar(String calendarId) async {
      try {
        final uri = Uri.https(
          'www.googleapis.com',
          '/calendar/v3/calendars/${Uri.encodeComponent(calendarId)}/events',
          {
            'timeMin': localStart.toUtc().toIso8601String(),
            'timeMax': localEnd.toUtc().toIso8601String(),
            'singleEvents': 'true',
            'orderBy': 'startTime',
            'maxResults': '100',
          },
        );
        final response = await http.get(uri, headers: headers);
        if (response.statusCode == 401) {
          await _expireCalendarAuthorization(token);
          throw StateError('Google Calendar authorization expired. Enable Calendar access again.');
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          // A private, shared, or unavailable secondary calendar must not hide
          // events from the other calendars.
          debugPrint('JARVIS calendar skipped ${calendarId}: HTTP ${response.statusCode}');
          return const [];
        }
        final decoded = jsonDecode(response.body);
        if (decoded is! Map<String, dynamic>) return const [];
        final items = decoded['items'];
        if (items is! List) return const [];
        final metadata = calendars[calendarId] ?? const <String, dynamic>{};
        return items.whereType<Map>().map((raw) {
          final event = Map<String, dynamic>.from(raw);
          final start = event['start'] is Map
              ? Map<String, dynamic>.from(event['start'] as Map)
              : <String, dynamic>{};
          final allDay = start['date'] != null;
          final summary = (metadata['summary'] ?? calendarId).toString();
          final holiday = calendarId.contains('#holiday@') ||
              RegExp(r'holiday|festival|observance', caseSensitive: false).hasMatch(summary);
          event['calendarId'] = calendarId;
          event['calendarSummary'] = summary;
          event['calendarColor'] = metadata['backgroundColor'] ?? '#00E5FF';
          event['isAllDay'] = allDay;
          event['isHoliday'] = holiday;
          // Preserve YYYY-MM-DD exactly; parsing it as UTC can shift its day.
          if (allDay) event['localStartDate'] = start['date'].toString();
          return event;
        }).toList(growable: false);
      } catch (error) {
        if (error is StateError &&
            error.message.toString().contains('authorization expired')) rethrow;
        debugPrint('JARVIS calendar fetch failed for $calendarId: $error');
        return const [];
      }
    }

    final batches = await Future.wait(calendarIds.map(fetchCalendar));
    final merged = <String, Map<String, dynamic>>{};
    for (final batch in batches) {
      for (final event in batch) {
        final start = event['start'] is Map
            ? Map<String, dynamic>.from(event['start'] as Map)
            : <String, dynamic>{};
        final startKey = (start['date'] ?? start['dateTime'] ?? '').toString();
        final key = '${(event['summary'] ?? '').toString().trim().toLowerCase()}|$startKey';
        merged.putIfAbsent(key, () => event);
      }
    }
    _events = merged.values.toList()
      ..sort((a, b) {
        String key(Map<String, dynamic> event) {
          final start = event['start'] is Map
              ? Map<String, dynamic>.from(event['start'] as Map)
              : <String, dynamic>{};
          return (start['date'] ?? start['dateTime'] ?? '').toString();
        }
        return key(a).compareTo(key(b));
      });
    _error = null;
    notifyListeners();
  }

  Future<void> createEvent({
    required String title,
    required DateTime start,
    required DateTime end,
    String? description,
  }) async {
    _setBusy(true);
    _error = null;
    try {
      await initialize();
      final token = _accessToken;
      if (token == null || token.isEmpty) {
        throw StateError('Enable Google Calendar access first.');
      }
      final normalizedTitle = title.trim();
      if (normalizedTitle.isEmpty) {
        throw ArgumentError.value(title, 'title', 'Event title cannot be empty.');
      }
      if (!end.isAfter(start)) {
        throw ArgumentError('Event end must be after its start.');
      }

      final body = <String, dynamic>{
        'summary': normalizedTitle,
        if (description != null && description.trim().isNotEmpty)
          'description': description.trim(),
        'start': {'dateTime': start.toUtc().toIso8601String()},
        'end': {'dateTime': end.toUtc().toIso8601String()},
      };

      final response = await http.post(
        Uri.https('www.googleapis.com', '/calendar/v3/calendars/primary/events'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(body),
      );

      if (response.statusCode == 401) {
        await _expireCalendarAuthorization(token);
        throw StateError('Google Calendar authorization expired. Enable Calendar access again.');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(
          'Could not create event (HTTP ${response.statusCode}).',
        );
      }

      await _refreshEvents();
    } catch (error) {
      _error = _friendlyError(error);
      rethrow;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _expireCalendarAuthorization(String token) async {
    try {
      await _googleSignIn.authorizationClient.clearAuthorizationToken(
        accessToken: token,
      );
    } catch (_) {
      // The UI still returns to the explicit authorization state if cache
      // invalidation is unavailable on a platform implementation.
    }
    _accessToken = null;
    notifyListeners();
  }

  Future<void> disconnect() async {
    _setBusy(true);
    try {
      _accessToken = null;
      _googleAccount = null;
      _events = [];
      await FirebaseAuth.instance.signOut();
      await _googleSignIn.signOut();
      _error = null;
    } finally {
      _setBusy(false);
    }
  }

  void _setBusy(bool value) {
    _busy = value;
    notifyListeners();
  }

  String _friendlyError(Object error) {
    final message = error.toString();
    if (message.toLowerCase().contains('canceled') ||
        message.toLowerCase().contains('cancelled')) {
      return 'Google Sign-In was cancelled.';
    }
    return message.replaceFirst('Exception: ', '');
  }
}
