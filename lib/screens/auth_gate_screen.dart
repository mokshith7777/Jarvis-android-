import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/firebase_auth_service.dart';

/// Post-splash authentication gate for JARVIS PRO.
class AuthGateScreen extends StatefulWidget {
  const AuthGateScreen({
    super.key,
    required this.authService,
    required this.onAuthenticated,
    this.onContinueOffline,
  });

  final FirebaseAuthService authService;
  final void Function(User user) onAuthenticated;
  final VoidCallback? onContinueOffline;

  @override
  State<AuthGateScreen> createState() => _AuthGateScreenState();
}

class _AuthGateScreenState extends State<AuthGateScreen> {
  bool _isBusy = false;
  String? _errorMessage;
  static const Color _bgObsidian = Color(0xFF050505);
  static const Color _panelGlass = Color(0xCC10141C);
  static const Color _cyan = Color(0xFF00E5FF);
  static const Color _crimson = Color(0xFFFF2A5F);

  @override
  void initState() {
    super.initState();
    _checkExistingSession();
  }

  Future<void> _checkExistingSession() async {
    final existing = widget.authService.currentUser;
    if (existing != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onAuthenticated(existing);
      });
      return;
    }
    try {
      final silent = await widget.authService.signInSilently();
      if (silent != null && mounted) widget.onAuthenticated(silent);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage =
            'Automatic sign-in is unavailable. You can sign in manually or continue offline.';
      });
      debugPrint('JARVIS AuthGate lightweight sign-in: $error');
    }
  }

  Future<void> _handleGoogleSignIn() async {
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      final user = await widget.authService.signInWithGoogle();
      if (!mounted) return;
      if (user != null) {
        widget.onAuthenticated(user);
      } else {
        setState(() {
          _isBusy = false;
          _errorMessage = 'Sign-in was cancelled.';
        });
      }
    } catch (error) {
      if (!mounted) return;
      final detail = error.toString().toLowerCase();
      final message = detail.contains('cancelled') ||
              detail.contains('canceled')
          ? 'Google sign-in was cancelled. You can try again or continue offline.'
          : detail.contains('network') ||
                  detail.contains('socket') ||
                  detail.contains('timeout')
              ? 'A network connection is required to sign in. Check your connection or continue offline.'
              : detail.contains('not configured') ||
                      detail.contains('oauth') ||
                      detail.contains('client id') ||
                      detail.contains('firebase')
                  ? 'Google sign-in is not configured correctly. Check the app configuration or continue offline.'
                  : 'Google sign-in could not be completed. Try again or continue offline.';
      setState(() {
        _isBusy = false;
        _errorMessage = message;
      });
      debugPrint('JARVIS Google sign-in failed: $error');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: _bgObsidian,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 32,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Container(
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: _panelGlass,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: _cyan.withValues(alpha: 0.25)),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: _cyan.withValues(alpha: 0.08),
                        blurRadius: 32,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: _cyan, width: 2),
                          color: const Color(0xFF0A0E14),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'J',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 32,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'JARVIS PRO',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 3,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Sign in with Google to sync Calendar events into your AI command center and reminders.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 14,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 24),
                      if (_errorMessage != null) ...<Widget>[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: _crimson.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _crimson.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Text(
                            _errorMessage!,
                            style: const TextStyle(
                              color: Color(0xFFFFB3C4),
                              fontSize: 12.5,
                              height: 1.35,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton(
                          onPressed: _isBusy ? null : _handleGoogleSignIn,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _cyan,
                            foregroundColor: _bgObsidian,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          child: _isBusy
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: _bgObsidian,
                                  ),
                                )
                              : const Text('Continue with Google'),
                        ),
                      ),
                      if (widget.onContinueOffline != null) ...<Widget>[
                        const SizedBox(height: 12),
                        TextButton(
                          onPressed:
                              _isBusy ? null : widget.onContinueOffline,
                          child: Text(
                            'Continue without Calendar sync',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.65),
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
