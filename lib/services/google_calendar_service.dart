import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

class GoogleCalendarService extends ChangeNotifier {
  GoogleCalendarService._();
  static final GoogleCalendarService instance = GoogleCalendarService._();

  static const String _webClientId =
      '23877018663-e1ne7vccqh85l2o7lpk3ne39jull76ln.apps.googleusercontent.com';
  static const String _calendarScope =
      'https://www.googleapis.com/auth/calendar.events';
  static const String _projectId = 'jarvis-android77';
  static const String _appId =
      '1:332238280284:android:030d34c677181ea18af899';
  static const String _senderId = '332238280284';
  static const String _apiKey = 'AIzaSyDOqr15zL8vxdwslt1d1mJjacQjdc7yQDU';

  final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  bool _initialized = false;
  bool _busy = false;
  String? _error;
  String? _accessToken;
  List<Map<String, dynamic>> _events = [];

  bool get isBusy => _busy;
  String? get error => _error;
  User? get user => FirebaseAuth.instance.currentUser;
  List<Map<String, dynamic>> get events => List.unmodifiable(_events);

  Future<void> _initialize() async {
    if (_initialized) return;
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: _apiKey,
          appId: _appId,
          messagingSenderId: _senderId,
          projectId: _projectId,
        ),
      );
    }
    await _googleSignIn.initialize(serverClientId: _webClientId);
    _initialized = true;
  }

  Future<void> connect() async {
    _setBusy(true);
    _error = null;
    try {
      await _initialize();
      final account = await _googleSignIn.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw StateError('Google Sign-In did not return an ID token. Verify the Web OAuth client configuration.');
      }
      final credential = GoogleAuthProvider.credential(idToken: idToken);
      await FirebaseAuth.instance.signInWithCredential(credential);

      final authorization = await account.authorizationClient
              .authorizationForScopes(const [_calendarScope]) ??
          await account.authorizationClient
              .authorizeScopes(const [_calendarScope]);
      _accessToken = authorization.accessToken;
      if (_accessToken == null || _accessToken!.isEmpty) {
        throw StateError('Google Calendar permission was not granted.');
      }
      await refreshEvents();
    } catch (error) {
      _error = _friendlyError(error);
      rethrow;
    } finally {
      _setBusy(false);
    }
  }

  Future<void> refreshEvents() async {
    await _initialize();
    if (_accessToken == null) {
      throw StateError('Connect Google Calendar first.');
    }
    final now = DateTime.now().toUtc();
    final uri = Uri.https(
      'www.googleapis.com',
      '/calendar/v3/calendars/primary/events',
      {
        'timeMin': now.toIso8601String(),
        'timeMax': now.add(const Duration(days: 30)).toIso8601String(),
        'singleEvents': 'true',
        'orderBy': 'startTime',
        'maxResults': '50',
      },
    );
    final response = await http.get(
      uri,
      headers: {'Authorization': 'Bearer ' + _accessToken!},
    );
    if (response.statusCode == 401) {
      _accessToken = null;
      throw StateError('Google Calendar authorization expired. Reconnect your account.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Calendar request failed (HTTP ' + response.statusCode.toString() + ').');
    }
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final items = (payload['items'] as List<dynamic>? ?? const []);
    _events = items
        .whereType<Map<String, dynamic>>()
        .toList(growable: false);
    notifyListeners();
  }

  Future<void> createEvent({
    required String title,
    required DateTime start,
    required DateTime end,
    String? description,
  }) async {
    await _initialize();
    if (_accessToken == null) {
      throw StateError('Connect Google Calendar first.');
    }
    if (!end.isAfter(start)) {
      throw ArgumentError('Event end must be after its start.');
    }
    final body = <String, dynamic>{
      'summary': title.trim(),
      if (description != null && description.trim().isNotEmpty)
        'description': description.trim(),
      'start': {'dateTime': start.toUtc().toIso8601String()},
      'end': {'dateTime': end.toUtc().toIso8601String()},
    };
    final response = await http.post(
      Uri.https(
        'www.googleapis.com',
        '/calendar/v3/calendars/primary/events',
      ),
      headers: {
        'Authorization': 'Bearer ' + _accessToken!,
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );
    if (response.statusCode == 401) {
      _accessToken = null;
      throw StateError('Google Calendar authorization expired. Reconnect your account.');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Could not create event (HTTP ' + response.statusCode.toString() + ').');
    }
    await refreshEvents();
  }

  Future<void> disconnect() async {
    _accessToken = null;
    _events = [];
    try {
      await FirebaseAuth.instance.signOut();
      await _googleSignIn.signOut();
    } finally {
      notifyListeners();
    }
  }

  void _setBusy(bool value) {
    _busy = value;
    notifyListeners();
  }

  String _friendlyError(Object error) {
    final message = error.toString();
    if (message.contains('canceled') || message.contains('cancelled')) {
      return 'Google Sign-In was cancelled.';
    }
    return message.replaceFirst('Exception: ', '');
  }
}
