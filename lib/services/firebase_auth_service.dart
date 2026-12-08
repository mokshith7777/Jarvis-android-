import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// Firebase Authentication and Google Calendar authorization for JARVIS PRO.
class FirebaseAuthService {
  FirebaseAuthService({FirebaseAuth? firebaseAuth})
      : _auth = firebaseAuth ?? FirebaseAuth.instance;

  final FirebaseAuth _auth;
  static const List<String> _calendarScopes = <String>[
    'https://www.googleapis.com/auth/calendar.readonly',
  ];
  static final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  static final Future<void> _googleSignInInitialization =
      _googleSignIn.initialize(
    serverClientId: const String.fromEnvironment('JARVIS_GOOGLE_WEB_CLIENT_ID'),
  );

  GoogleSignInAccount? _googleAccount;
  StreamSubscription<GoogleSignInAuthenticationEvent>? _googleEvents;
  Future<void>? _initialization;

  Stream<User?> get authStateChanges => _auth.authStateChanges();
  User? get currentUser => _auth.currentUser;
  bool get isSignedIn => _auth.currentUser != null;

  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    await _googleSignInInitialization;
    _googleEvents ??= _googleSignIn.authenticationEvents.listen(
      (event) {
        if (event is GoogleSignInAuthenticationEventSignIn) {
          _googleAccount = event.user;
        } else if (event is GoogleSignInAuthenticationEventSignOut) {
          _googleAccount = null;
        }
      },
      onError: (Object error) =>
          debugPrint('JARVIS Google authentication event error: $error'),
    );
  }

  /// Restores an existing Google session where the platform supports it.
  Future<User?> signInSilently() async {
    try {
      await initialize();
      final attempt = _googleSignIn.attemptLightweightAuthentication();
      if (attempt != null) {
        final account = await attempt;
        if (account != null) {
          _googleAccount = account;
          return await _authenticateWithFirebase(account);
        }
      }
    } catch (error) {
      debugPrint('JARVIS lightweight sign-in skipped: $error');
    }
    return _auth.currentUser;
  }

  /// Interactive Google sign-in; Calendar consent is separate and optional.
  Future<User?> signInWithGoogle() async {
    await initialize();
    final account = await _googleSignIn.authenticate();
    _googleAccount = account;
    final user = await _authenticateWithFirebase(account);
    try {
      await account.authorizationClient.authorizeScopes(_calendarScopes);
    } catch (error) {
      debugPrint('JARVIS Calendar scope was not granted: $error');
    }
    return user;
  }

  Future<User?> _authenticateWithFirebase(GoogleSignInAccount account) async {
    final idToken = account.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      throw FirebaseAuthException(
        code: 'missing-google-id-token',
        message:
            'Google Sign-In returned no ID token. Verify the Web OAuth client ID and Firebase Android SHA-1 configuration.',
      );
    }
    final credential = GoogleAuthProvider.credential(idToken: idToken);
    final userCredential = await _auth.signInWithCredential(credential);
    return userCredential.user;
  }

  Future<String?> getCalendarAccessToken({
    bool interactiveIfNeeded = false,
  }) async {
    await initialize();
    GoogleSignInAccount? account = _googleAccount;
    if (account == null) {
      final attempt = _googleSignIn.attemptLightweightAuthentication();
      if (attempt != null) {
        account = await attempt;
        _googleAccount = account;
      }
    }
    if (account == null && interactiveIfNeeded) {
      account = await _googleSignIn.authenticate();
      _googleAccount = account;
      await _authenticateWithFirebase(account);
    }
    if (account == null) return null;

    var authorization =
        await account.authorizationClient.authorizationForScopes(
      _calendarScopes,
    );
    if (authorization == null && interactiveIfNeeded) {
      authorization = await account.authorizationClient.authorizeScopes(
        _calendarScopes,
      );
    }
    return authorization?.accessToken;
  }

  Future<void> signOut() async {
    await initialize();
    await _googleSignIn.signOut();
    await _auth.signOut();
    _googleAccount = null;
  }

  Future<void> dispose() async {
    await _googleEvents?.cancel();
    _googleEvents = null;
  }
}
