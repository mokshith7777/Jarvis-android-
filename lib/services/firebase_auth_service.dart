import 'package:firebase_auth/firebase_auth.dart';

import 'google_calendar_service.dart';

/// Authentication adapter shared by the intro gate and existing Calendar UI.
class FirebaseAuthService {
  FirebaseAuthService({
    FirebaseAuth? firebaseAuth,
    GoogleCalendarService? calendarService,
  })  : _firebaseAuth = firebaseAuth,
        _calendarService = calendarService ?? GoogleCalendarService.instance;

  FirebaseAuth? _firebaseAuth;
  final GoogleCalendarService _calendarService;
  FirebaseAuth get _auth => _firebaseAuth ??= FirebaseAuth.instance;

  Stream<User?> get authStateChanges => _auth.authStateChanges();
  User? get currentUser => _auth.currentUser;
  bool get isSignedIn => _auth.currentUser != null;

  Future<void> initialize() => _calendarService.initialize();

  /// Firebase Auth sessions persist across launches; Calendar tokens are
  /// re-established only through an explicit foreground action.
  Future<User?> signInSilently() async {
    await initialize();
    return _auth.currentUser;
  }

  Future<User?> signInWithGoogle() async {
    await _calendarService.connect();
    return _auth.currentUser;
  }

  Future<String?> getCalendarAccessToken({
    bool interactiveIfNeeded = false,
  }) => _calendarService.getCalendarAccessToken(
        interactiveIfNeeded: interactiveIfNeeded,
      );

  Future<void> signOut() => _calendarService.disconnect();
  Future<void> dispose() async {}
}