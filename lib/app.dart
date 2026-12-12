import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'screens/splash/jarvis_pro_intro.dart';
import 'screens/auth_gate_screen.dart';
import 'screens/home/home_screen.dart';
import 'screens/onboarding/user_profile_setup_screen.dart';
import 'services/firebase_auth_service.dart';
import 'services/user_profile_service.dart';
import 'services/charging_telemetry_service.dart';
import 'services/settings_service.dart';
import 'theme/app_theme.dart';
import 'widgets/arc_reactor_charging_dialog.dart';

class JarvisProApp extends StatefulWidget {
  const JarvisProApp({super.key, this.firebaseReady = false});
  final bool firebaseReady;

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  @override
  State<JarvisProApp> createState() => _JarvisProAppState();
}

class _JarvisProAppState extends State<JarvisProApp> {
  final _settings = SettingsService.instance;
  FirebaseAuthService? _authService;
  StreamSubscription<User?>? _authSubscription;
  User? _user;
  bool _authResolved = false;
  bool _profileComplete = false;
  bool _chargingHudModalOpen = false;

  @override
  void initState() {
    super.initState();
    if (widget.firebaseReady) {
      _authService = FirebaseAuthService();
      _user = _authService!.currentUser;
      _authSubscription = _authService!.authStateChanges.listen(
        _handleAuthState,
        onError: (Object error) {
          debugPrint('JARVIS auth state stream error: $error');
          if (mounted) setState(() => _authResolved = true);
        },
      );
      if (_user != null) {
        unawaited(_loadAuthenticatedUser(_user!));
      } else {
        _authResolved = true;
      }
    }
    _settings.addListener(_onSettingsChanged);
    ChargingTelemetryService.instance.showCinematicHud
        .addListener(_onChargingHudTriggered);
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    ChargingTelemetryService.instance.showCinematicHud
        .removeListener(_onChargingHudTriggered);
    _settings.removeListener(_onSettingsChanged);
    unawaited(_authService?.dispose());
    super.dispose();
  }

  Future<void> _handleAuthState(User? user) async {
    if (user == null) {
      await UserProfileService.instance.clearActiveSession();
      if (mounted) {
        setState(() {
          _user = null;
          _profileComplete = false;
          _authResolved = true;
        });
      }
      return;
    }
    await _loadAuthenticatedUser(user);
  }

  Future<void> _loadAuthenticatedUser(User user) async {
    if (mounted) setState(() {
      _user = user;
      _authResolved = false;
    });
    try {
      await UserProfileService.instance.init(user);
      final complete =
          await UserProfileService.instance.isProfileCompleteFor(user.uid);
      if (mounted) setState(() {
        _user = user;
        _profileComplete = complete;
        _authResolved = true;
      });
    } catch (error) {
      debugPrint('JARVIS profile restore failed: $error');
      if (mounted) setState(() {
        _user = user;
        _profileComplete = false;
        _authResolved = true;
      });
    }
  }

  void _onChargingHudTriggered() {
    if (ChargingTelemetryService.instance.showCinematicHud.value &&
        !_chargingHudModalOpen) {
      ChargingTelemetryService.instance.showCinematicHud.value = false;
      final nav = JarvisProApp.navigatorKey.currentState;
      if (nav != null) {
        _chargingHudModalOpen = true;
        showDialog(
          context: nav.context,
          barrierColor: Colors.black.withValues(alpha: 0.7),
          builder: (_) => const ArcReactorChargingDialog(),
        ).whenComplete(() {
          _chargingHudModalOpen = false;
        });
      }
    }
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  Widget _buildMainExperience() => const HomeScreen();

  Widget _buildDestination() {
    if (!widget.firebaseReady) {
      // Never bypass authentication/profile setup when Firebase is unavailable.
      // Showing Home here silently creates an unauthenticated first-run path.
      return const _FirebaseUnavailableScreen();
    }
    if (!_authResolved) {
      return const Scaffold(
        backgroundColor: Color(0xFF050505),
        body: Center(child: CircularProgressIndicator(color: Color(0xFF00E5FF))),
      );
    }
    final user = _user;
    if (user == null) {
      return AuthGateScreen(
        authService: _authService!,
        onAuthenticated: (authenticated) {
          unawaited(_loadAuthenticatedUser(authenticated));
        },
      );
    }
    if (!_profileComplete) {
      return UserProfileSetupScreen(
        user: user,
        onCompleted: () async {
          await _settings.setOnboardingComplete(true);
          if (mounted) setState(() => _profileComplete = true);
        },
      );
    }
    return _buildMainExperience();
  }

  @override
  Widget build(BuildContext context) {
    final destination = _buildDestination();
    return MaterialApp(
      navigatorKey: JarvisProApp.navigatorKey,
      title: 'JARVIS PRO',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(accent: _settings.accentTheme),
      themeMode: _settings.themeMode,
      home: JarvisProIntro(child: destination),
    );
  }
}


class _FirebaseUnavailableScreen extends StatelessWidget {
  const _FirebaseUnavailableScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF050505),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_off_rounded,
                      color: Color(0xFFFF6B6B), size: 52),
                  const SizedBox(height: 18),
                  const Text(
                    'Firebase configuration unavailable',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'JARVIS cannot safely continue to sign-in or profile setup until Firebase is initialized. Check the Android google-services.json or the Firebase build configuration, then restart the app.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70, height: 1.5),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
