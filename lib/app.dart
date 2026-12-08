import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'screens/splash/jarvis_pro_intro.dart';
import 'screens/auth_gate_screen.dart';
import 'screens/home/home_screen.dart';
import 'screens/onboarding/onboarding_screen.dart';
import 'services/firebase_auth_service.dart';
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
  bool _chargingHudModalOpen = false;
  bool _authGateComplete = false;

  @override
  void initState() {
    super.initState();
    if (widget.firebaseReady) {
      _authService = FirebaseAuthService();
    }
    _settings.addListener(_onSettingsChanged);
    ChargingTelemetryService.instance.showCinematicHud
        .addListener(_onChargingHudTriggered);
  }

  @override
  void dispose() {
    ChargingTelemetryService.instance.showCinematicHud
        .removeListener(_onChargingHudTriggered);
    _settings.removeListener(_onSettingsChanged);
    unawaited(_authService?.dispose());
    super.dispose();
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

  void _completeAuthGate([User? user]) {
    if (!mounted) return;
    setState(() => _authGateComplete = true);
  }

  Widget _buildMainExperience() {
    return _settings.onboardingComplete
        ? const HomeScreen()
        : OnboardingScreen(onFinished: () => setState(() {}));
  }

  @override
  Widget build(BuildContext context) {
    final Widget destination;
    if (!widget.firebaseReady || _authGateComplete) {
      destination = _buildMainExperience();
    } else {
      destination = AuthGateScreen(
        authService: _authService!,
        onAuthenticated: _completeAuthGate,
        onContinueOffline: _completeAuthGate,
      );
    }
    return MaterialApp(
      navigatorKey: JarvisProApp.navigatorKey,
      title: 'JARVIS PRO',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _settings.themeMode,
      home: JarvisProIntro(child: destination),
    );
  }
}
