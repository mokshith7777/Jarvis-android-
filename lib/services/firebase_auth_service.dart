import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'google_calendar_service.dart';
import 'user_profile_service.dart';

class FirebaseAuthService {
  FirebaseAuthService({
    FirebaseAuth? firebaseAuth,
    GoogleCalendarService? calendarService,
  })  : _firebaseAuth = firebaseAuth,
        _calendarService = calendarService ?? GoogleCalendarService.instance;

  FirebaseAuth? _firebaseAuth;
  final GoogleCalendarService _calendarService;
  final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  FirebaseAuth get _auth => _firebaseAuth ??= FirebaseAuth.instance;

  Stream<User?> get authStateChanges => _auth.authStateChanges();
  User? get currentUser => _auth.currentUser;
  bool get isSignedIn => _auth.currentUser != null;

  // Owner recognition is presentation-only here; Firestore Security Rules
  // independently enforce the same verified owner identity on protected reads.
  static const String ownerAccountEmail = 'mokshithreddy777t@gmail.com';

  static bool isOwnerAccount(User? user) =>
      user != null &&
      user.emailVerified &&
      (user.email ?? '').trim().toLowerCase() ==
          ownerAccountEmail.toLowerCase();


  Future<void> initialize() => _calendarService.initialize();

  Future<User?> signInSilently() async {
    await initialize();
    return _auth.currentUser;
  }

  Future<void> _recordAuthentication(User user, String event) async {
    final provider = user.providerData.isNotEmpty
        ? user.providerData.first.providerId
        : 'unknown';
    try {
      await FirebaseAnalytics.instance.setUserId(id: user.uid);
      await FirebaseAnalytics.instance.setUserProperty(
        name: 'auth_provider',
        value: provider,
      );
      if (event == 'sign_up') {
        await FirebaseAnalytics.instance.logSignUp(signUpMethod: provider);
      } else {
        await FirebaseAnalytics.instance.logLogin(loginMethod: provider);
      }
    } catch (_) {
      // Analytics must not turn a successful authentication into a failure.
    }
    await UserProfileService.instance.init(user);
  }

  Future<User?> signInWithGoogle() async {
    await _calendarService.connect();
    final user = _auth.currentUser;
    if (user != null) await _recordAuthentication(user, 'login');
    return user;
  }

  Future<User?> signInWithEmail(String email, String password) async {
    final credential = await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    await _recordAuthentication(credential.user!, 'login');
    return credential.user;
  }

  Future<User?> registerWithEmail(String email, String password) async {
    final credential = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    await _recordAuthentication(credential.user!, 'sign_up');
    return credential.user;
  }

  Future<void> sendPasswordReset(String email) async {
    await _auth.sendPasswordResetEmail(email: email.trim());
  }

  Future<String?> getCalendarAccessToken({
    bool interactiveIfNeeded = false,
  }) => _calendarService.getCalendarAccessToken(
        interactiveIfNeeded: interactiveIfNeeded,
      );

  Future<void> signOut() async {
    try {
      await _googleSignIn.signOut();
    } catch (_) {}
    await _calendarService.disconnect();
    await _auth.signOut();
    try {
      await FirebaseAnalytics.instance.setUserId(id: null);
      await FirebaseAnalytics.instance.setUserProperty(
        name: 'auth_provider',
        value: null,
      );
    } catch (_) {}
    await UserProfileService.instance.clearActiveSession();
  }

  Future<void> dispose() async {}
}
