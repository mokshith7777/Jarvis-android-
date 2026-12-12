import 'dart:ui';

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

class _AuthGateScreenState extends State<AuthGateScreen>
    with SingleTickerProviderStateMixin {
  static const _void = Color(0xFF03070C);
  static const _panel = Color(0xD90A1420);
  static const _cyan = Color(0xFF00E5FF);
  static const _ice = Color(0xFFEAFBFF);
  static const _muted = Color(0xFF8CA6B7);
  static const _red = Color(0xFFFF426D);

  final _email = TextEditingController();
  final _password = TextEditingController();
  late final AnimationController _pulse;
  bool _busy = false;
  bool _createAccount = false;
  bool _passwordVisible = false;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String _friendlyError(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'wrong-password':
        case 'invalid-credential':
          return 'The email or password is not correct.';
        case 'user-not-found':
          return 'No JARVIS account was found for that email.';
        case 'email-already-in-use':
          return 'An account already exists for that email. Select Sign in.';
        case 'weak-password':
          return 'Choose a stronger password (at least 6 characters).';
        case 'invalid-email':
          return 'Enter a valid email address.';
        case 'network-request-failed':
          return 'Network unavailable. Check your connection and retry.';
        case 'too-many-requests':
          return 'Too many attempts. Wait a moment before retrying.';
        case 'user-disabled':
          return 'This account is disabled. Contact support.';
      }
    }

    final value = error.toString().toLowerCase();
    if (value.contains('cancel') || value.contains('credential')) {
      return 'Google did not return an authentication credential. If you selected an account, this can indicate an Android OAuth setup issue: verify the app package name, signing SHA-1 and Web client ID in the same Firebase project.';
    }
    if (value.contains('network') ||
        value.contains('socket') ||
        value.contains('timeout')) {
      return 'Network unavailable. Check your connection and retry.';
    }
    return 'Authentication could not be completed. Check the connection and Firebase configuration, then retry.';
  }

  Future<void> _run(Future<User?> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final user = await action();
      if (!mounted) return;
      if (user == null) {
        setState(() => _error =
            'No account credential was returned. If you selected an account, verify the Android OAuth SHA-1 and package registration.');
      } else {
        widget.onAuthenticated(user);
      }
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
      debugPrint('JARVIS authentication failure: $error');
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
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.authService.sendPasswordReset(email);
      if (mounted) {
        setState(() => _notice = 'Reset link sent. Check your email inbox.');
      }
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _field(String label, IconData icon,
      {Widget? suffix}) {
    return InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: _muted),
      prefixIcon: Icon(icon, color: _cyan.withValues(alpha: .8), size: 20),
      suffixIcon: suffix,
      filled: true,
      fillColor: const Color(0xB906101A),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(color: _cyan.withValues(alpha: .15)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(color: _cyan, width: 1.3),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(color: _red),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: const BorderSide(color: _red),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      backgroundColor: _void,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -.72),
                radius: 1.25,
                colors: [Color(0xFF102B3C), Color(0xFF07111C), _void],
              ),
            ),
          ),
          CustomPaint(painter: _HudGridPainter()),
          Positioned(
            top: -105,
            right: -100,
            child: _ambientOrb(230, const Color(0xFF00DFFF)),
          ),
          Positioned(
            bottom: -145,
            left: -110,
            child: _ambientOrb(280, const Color(0xFFFF315E)),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 470),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: const [
                          _MicroLabel('STARK SYSTEMS  /  PERSONAL'),
                          _SystemStatus(),
                        ],
                      ),
                      const SizedBox(height: 22),
                      Center(
                        child: AnimatedBuilder(
                          animation: _pulse,
                          builder: (context, child) => Container(
                            width: 142,
                            height: 142,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: _cyan.withValues(
                                      alpha: .10 + _pulse.value * .16),
                                  blurRadius: 26 + _pulse.value * 22,
                                  spreadRadius: 2 + _pulse.value * 5,
                                ),
                              ],
                            ),
                            child: child,
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Container(
                                width: 132,
                                height: 132,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                      color: _cyan.withValues(alpha: .34)),
                                ),
                              ),
                              Container(
                                width: 112,
                                height: 112,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                      color: _cyan.withValues(alpha: .78),
                                      width: 1.4),
                                  color: const Color(0xFF07131E),
                                ),
                                padding: const EdgeInsets.all(13),
                                child: Image.asset(
                                  'assets/images/jarvis_core_cyan.png',
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, __, ___) => const Icon(
                                    Icons.bolt_rounded,
                                    color: _cyan,
                                    size: 54,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Text(
                        'J A R V I S',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _ice,
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'P R O   /   COMMAND INTERFACE',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _cyan,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 2.3,
                        ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'IDENTITY AUTHORIZATION',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _muted,
                          fontSize: 11,
                          letterSpacing: 2.4,
                        ),
                      ),
                      const SizedBox(height: 24),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                          child: Container(
                            padding: EdgeInsets.all(width < 370 ? 17 : 21),
                            decoration: BoxDecoration(
                              color: _panel,
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                  color: _cyan.withValues(alpha: .25)),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: .38),
                                  blurRadius: 34,
                                  offset: const Offset(0, 18),
                                ),
                                BoxShadow(
                                  color: _cyan.withValues(alpha: .05),
                                  blurRadius: 24,
                                  spreadRadius: 1,
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const _MicroLabel('SECURE CHANNEL  /  01'),
                                const SizedBox(height: 9),
                                const Text(
                                  'Welcome back.',
                                  style: TextStyle(
                                    color: _ice,
                                    fontSize: 25,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -.5,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                const Text(
                                  'Authenticate to initialize your personal command centre.',
                                  style: TextStyle(
                                      color: _muted, height: 1.45, fontSize: 13),
                                ),
                                if (_error != null) ...[
                                  const SizedBox(height: 16),
                                  _message(_error!, _red, Icons.warning_amber_rounded),
                                ],
                                if (_notice != null) ...[
                                  const SizedBox(height: 16),
                                  _message(_notice!, _cyan, Icons.check_circle_outline),
                                ],
                                const SizedBox(height: 20),
                                SizedBox(
                                  height: 54,
                                  child: FilledButton(
                                    onPressed: _busy
                                        ? null
                                        : () => _run(widget.authService.signInWithGoogle),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: _cyan,
                                      foregroundColor: const Color(0xFF001018),
                                      disabledBackgroundColor:
                                          _cyan.withValues(alpha: .35),
                                      shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(15)),
                                      elevation: 0,
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        if (_busy)
                                          const SizedBox(
                                            width: 19,
                                            height: 19,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: Color(0xFF001018)),
                                          )
                                        else
                                          const Icon(Icons.account_circle_outlined,
                                              size: 22),
                                        const SizedBox(width: 10),
                                        Text(
                                          _busy ? 'AUTHENTICATING…' : 'CONTINUE WITH GOOGLE',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                              letterSpacing: .8,
                                              fontSize: 13),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 18),
                                Row(
                                  children: [
                                    Expanded(child: Divider(color: _cyan.withValues(alpha: .2))),
                                    const Padding(
                                      padding: EdgeInsets.symmetric(horizontal: 12),
                                      child: Text('OR USE EMAIL',
                                          style: TextStyle(
                                              color: _muted,
                                              fontSize: 9,
                                              letterSpacing: 1.8)),
                                    ),
                                    Expanded(child: Divider(color: _cyan.withValues(alpha: .2))),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                SegmentedButton<bool>(
                                  showSelectedIcon: false,
                                  segments: const [
                                    ButtonSegment(
                                        value: false,
                                        label: Text('SIGN IN')),
                                    ButtonSegment(
                                        value: true,
                                        label: Text('CREATE ACCOUNT')),
                                  ],
                                  selected: {_createAccount},
                                  onSelectionChanged: _busy
                                      ? null
                                      : (value) => setState(() {
                                            _createAccount = value.first;
                                            _error = null;
                                            _notice = null;
                                          }),
                                  style: ButtonStyle(
                                    foregroundColor:
                                        WidgetStateProperty.resolveWith((states) =>
                                            states.contains(WidgetState.selected)
                                                ? _void
                                                : _ice),
                                    backgroundColor:
                                        WidgetStateProperty.resolveWith((states) =>
                                            states.contains(WidgetState.selected)
                                                ? _cyan
                                                : const Color(0xFF101D29)),
                                    side: WidgetStateProperty.all(BorderSide(
                                        color: _cyan.withValues(alpha: .25))),
                                    shape: WidgetStateProperty.all(
                                      RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(13)),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                TextField(
                                  controller: _email,
                                  keyboardType: TextInputType.emailAddress,
                                  autofillHints: const [AutofillHints.email],
                                  style: const TextStyle(color: _ice),
                                  decoration: _field('Email address', Icons.alternate_email_rounded),
                                ),
                                const SizedBox(height: 11),
                                TextField(
                                  controller: _password,
                                  obscureText: !_passwordVisible,
                                  autofillHints: _createAccount
                                      ? const [AutofillHints.newPassword]
                                      : const [AutofillHints.password],
                                  onSubmitted: (_) => _busy ? null : _submitEmail(),
                                  style: const TextStyle(color: _ice),
                                  decoration: _field(
                                    'Password',
                                    Icons.lock_outline_rounded,
                                    suffix: IconButton(
                                      onPressed: () => setState(
                                          () => _passwordVisible = !_passwordVisible),
                                      icon: Icon(
                                        _passwordVisible
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                        color: _muted,
                                        size: 19,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 15),
                                SizedBox(
                                  height: 52,
                                  child: OutlinedButton(
                                    onPressed: _busy ? null : _submitEmail,
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: _ice,
                                      side: BorderSide(
                                          color: _cyan.withValues(alpha: .55)),
                                      shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(14)),
                                      backgroundColor:
                                          _cyan.withValues(alpha: .07),
                                    ),
                                    child: _busy
                                        ? const SizedBox(
                                            width: 20,
                                            height: 20,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2, color: _cyan))
                                        : Text(
                                            _createAccount
                                                ? 'CREATE JARVIS ACCOUNT'
                                                : 'SIGN IN WITH EMAIL',
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: .7),
                                          ),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed: _busy ? null : _forgotPassword,
                                    child: const Text('Forgot password?',
                                        style: TextStyle(color: _cyan)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.shield_outlined, color: _muted, size: 13),
                          SizedBox(width: 6),
                          Text(
                            'ENCRYPTED SESSION  •  PRIVATE ACCOUNT ACCESS',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                color: _muted,
                                fontSize: 8,
                                letterSpacing: 1.2),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _message(String message, Color color, IconData icon) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: color.withValues(alpha: .38)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(width: 9),
            Expanded(
              child: Text(message,
                  style: TextStyle(color: color, fontSize: 12, height: 1.45)),
            ),
          ],
        ),
      );

  Widget _ambientOrb(double size, Color color) => IgnorePointer(
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [color.withValues(alpha: .12), color.withValues(alpha: 0)],
            ),
          ),
        ),
      );
}

class _MicroLabel extends StatelessWidget {
  const _MicroLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
          color: Color(0xFF6E91A5),
          fontSize: 9,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.7,
        ),
      );
}

class _SystemStatus extends StatelessWidget {
  const _SystemStatus();

  @override
  Widget build(BuildContext context) => Row(
        children: const [
          Icon(Icons.circle, color: Color(0xFF41E6B0), size: 7),
          SizedBox(width: 6),
          Text(
            'SYSTEM READY',
            style: TextStyle(
                color: Color(0xFF8CA6B7),
                fontSize: 9,
                letterSpacing: 1.2),
          ),
        ],
      );
}

class _HudGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF00DFFF).withValues(alpha: .045)
      ..strokeWidth = .6;
    const step = 34.0;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    final reticle = Paint()
      ..color = const Color(0xFF00DFFF).withValues(alpha: .16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(Offset(size.width * .5, size.height * .18), 116, reticle);
    canvas.drawCircle(Offset(size.width * .5, size.height * .18), 124, reticle);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
