import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/firebase_auth_service.dart';

class AuthGateScreen extends StatefulWidget {
  const AuthGateScreen({
    super.key,
    required this.authService,
    required this.onAuthenticated,
  });

  final FirebaseAuthService authService;
  final ValueChanged<User> onAuthenticated;

  @override
  State<AuthGateScreen> createState() => _AuthGateScreenState();
}

class _AuthGateScreenState extends State<AuthGateScreen> {
  static const _bg = Color(0xFF050505);
  static const _glass = Color(0xCC10141C);
  static const _cyan = Color(0xFF00E5FF);
  static const _crimson = Color(0xFFFF2A5F);

  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _createAccount = false;
  bool _showEmail = false;
  String? _error;
  String? _notice;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String _friendlyError(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'wrong-password':
        case 'invalid-credential':
          return 'Email or password is incorrect.';
        case 'user-not-found':
          return 'No account was found for that email.';
        case 'email-already-in-use':
          return 'An account already exists for that email. Sign in instead.';
        case 'weak-password':
          return 'Choose a stronger password (at least 6 characters).';
        case 'invalid-email':
          return 'Enter a valid email address.';
        case 'network-request-failed':
          return 'Network unavailable. Check your connection and try again.';
        case 'too-many-requests':
          return 'Too many attempts. Wait a moment before trying again.';
        case 'user-disabled':
          return 'This account is disabled. Contact support.';
      }
    }
    final value = error.toString().toLowerCase();
    if (value.contains('cancel')) return 'Google sign-in was cancelled.';
    if (value.contains('network') || value.contains('socket') || value.contains('timeout')) {
      return 'Network unavailable. Check your connection and try again.';
    }
    return 'Sign-in could not be completed. Please try again.';
  }

  Future<void> _run(Future<User?> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      final user = await action();
      if (!mounted) return;
      if (user == null) {
        setState(() => _error = 'Sign-in was cancelled.');
      } else {
        widget.onAuthenticated(user);
      }
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
      debugPrint('JARVIS authentication error: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitEmail() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (!email.contains('@')) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    if (password.length < 6) {
      setState(() => _error = 'Password must contain at least 6 characters.');
      return;
    }
    await _run(() => _createAccount
        ? widget.authService.registerWithEmail(email, password)
        : widget.authService.signInWithEmail(email, password));
  }

  Future<void> _forgotPassword() async {
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter your email above to receive a reset link.');
      return;
    }
    setState(() { _busy = true; _error = null; _notice = null; });
    try {
      await widget.authService.sendPasswordReset(email);
      if (mounted) setState(() => _notice = 'Password reset email sent. Check your inbox.');
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _fieldDecoration(String label) => InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: Colors.white.withValues(alpha: .7)),
        filled: true,
        fillColor: const Color(0xFF090D13),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.all(26),
                decoration: BoxDecoration(
                  color: _glass,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: _cyan.withValues(alpha: .24)),
                  boxShadow: [BoxShadow(color: _cyan.withValues(alpha: .07), blurRadius: 30)],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF0A0E14),
                        border: Border.all(color: _cyan, width: 2),
                      ),
                      child: const Text('J', style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800)),
                    ),
                    const SizedBox(height: 18),
                    const Text('JARVIS PRO', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w800, letterSpacing: 3)),
                    const SizedBox(height: 6),
                    const Text('PERSONAL AI COMMAND CENTER', textAlign: TextAlign.center,
                        style: TextStyle(color: _cyan, fontSize: 10, letterSpacing: 2)),
                    const SizedBox(height: 14),
                    Text('Sign in to access your personal JARVIS command center.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white.withValues(alpha: .72), height: 1.45)),
                    if (_error != null) ...[
                      const SizedBox(height: 18),
                      _message(_error!, _crimson),
                    ],
                    if (_notice != null) ...[
                      const SizedBox(height: 18),
                      _message(_notice!, _cyan),
                    ],
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: FilledButton.icon(
                        onPressed: _busy ? null : () => _run(widget.authService.signInWithGoogle),
                        icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.account_circle_outlined),
                        label: const Text('Continue with Google'),
                        style: FilledButton.styleFrom(backgroundColor: _cyan, foregroundColor: _bg),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Material(
                      color: _glass,
                      borderRadius: BorderRadius.circular(18),
                      child: ExpansionTile(
                      initiallyExpanded: _showEmail,
                      onExpansionChanged: (value) => setState(() => _showEmail = value),
                      tilePadding: EdgeInsets.zero,
                      iconColor: _cyan,
                      collapsedIconColor: _cyan,
                      title: const Text('Sign in / Create Account with Email',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                      children: [
                        const SizedBox(height: 8),
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(value: false, label: Text('Sign in')),
                            ButtonSegment(value: true, label: Text('Create account')),
                          ],
                          selected: {_createAccount},
                          onSelectionChanged: _busy ? null : (value) => setState(() {
                            _createAccount = value.first;
                            _error = null;
                          }),
                        ),
                        const SizedBox(height: 14),
                        TextField(controller: _email, keyboardType: TextInputType.emailAddress,
                            style: const TextStyle(color: Colors.white), decoration: _fieldDecoration('Email')),
                        const SizedBox(height: 12),
                        TextField(controller: _password, obscureText: true,
                            style: const TextStyle(color: Colors.white), decoration: _fieldDecoration('Password')),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          height: 48,
                          child: FilledButton(
                            onPressed: _busy ? null : _submitEmail,
                            style: FilledButton.styleFrom(backgroundColor: _cyan, foregroundColor: _bg),
                            child: _busy ? const CircularProgressIndicator(color: _bg) :
                                Text(_createAccount ? 'Create account' : 'Sign in'),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _busy ? null : _forgotPassword,
                            child: const Text('Forgot Password?'),
                          ),
                        ),
                      ],
                    ),
                    ),
                    if (_busy) ...[
                      const SizedBox(height: 12),
                      const LinearProgressIndicator(color: _cyan),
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

  Widget _message(String message, Color color) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .10),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: .4)),
        ),
        child: Text(message, style: TextStyle(color: color, fontSize: 13)),
      );
}
