import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../models/user_profile.dart';
import '../../services/user_profile_service.dart';
import '../../services/firebase_auth_service.dart';

class UserProfileSetupScreen extends StatefulWidget {
  const UserProfileSetupScreen({
    super.key,
    required this.user,
    required this.onCompleted,
  });

  final User user;
  final VoidCallback onCompleted;

  @override
  State<UserProfileSetupScreen> createState() => _UserProfileSetupScreenState();
}

class _UserProfileSetupScreenState extends State<UserProfileSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _email;
  final _phone = TextEditingController();
  final _bio = TextEditingController();
  final _customTitle = TextEditingController();
  final _customPronouns = TextEditingController();
  String _title = 'Boss';
  String _pronouns = 'He/Him';
  bool _termsAccepted = false;
  bool _saving = false;
  String? _error;

  static const _cyan = Color(0xFF00E5FF);
  static const _glass = Color(0xCC10141C);

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.user.displayName ?? '');
    _email = TextEditingController(text: widget.user.email ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _phone.dispose();
    _bio.dispose();
    _customTitle.dispose();
    _customPronouns.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    if (_pronouns == 'Custom' && _customPronouns.text.trim().isEmpty) {
      setState(() => _error = 'Enter your custom pronouns or choose a listed option.');
      return;
    }
    if (!_termsAccepted) {
      setState(() => _error = 'Please review and accept the account privacy notice.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      final now = DateTime.now().toUtc();
      final provider = widget.user.providerData.isEmpty
          ? 'unknown'
          : widget.user.providerData.first.providerId;
      final profile = UserProfile(
        uid: widget.user.uid,
        fullName: _name.text.trim(),
        preferredTitle: _title == 'First name'
            ? (_customTitle.text.trim().isEmpty
                ? _name.text.trim().split(RegExp(r'\\s+')).first
                : _customTitle.text.trim())
            : _title,
        pronouns: _pronouns == 'Custom' ? _customPronouns.text.trim() : _pronouns,
        email: _email.text.trim(),
        phoneNumber: _phone.text.trim(),
        roleBio: _bio.text.trim(),
        authProvider: provider,
        appVersion: '3.7.0+370',
        termsAcceptedAt: now,
        createdAt: now,
        updatedAt: now,
      );
      await UserProfileService.instance.saveProfile(profile);
      await UserProfileService.instance.logProfileCompleted();
      if (mounted) widget.onCompleted();
    } catch (error) {
      if (mounted) setState(() => _error = 'Profile could not be saved. Check your connection and try again.');
      debugPrint('Profile save failed: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _decoration(String label, {String? hint}) => InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: _glass,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: .12)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF050505),
      appBar: AppBar(
        backgroundColor: const Color(0xFF050505),
        title: const Text('Your JARVIS Profile'),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  const Text('PERSONAL AI COMMAND CENTER',
                      style: TextStyle(color: _cyan, letterSpacing: 2, fontSize: 11)),
                  if (FirebaseAuthService.isOwnerAccount(widget.user)) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: const Color(0xFF00DFA5).withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFF00DFA5).withValues(alpha: .45)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.verified_user, color: Color(0xFF00DFA5), size: 16),
                          SizedBox(width: 8),
                          Text('VERIFIED OWNER ADMIN ACCOUNT',
                              style: TextStyle(color: Color(0xFF00DFA5), fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  const Text('Set up your profile',
                      style: TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text('JARVIS uses these details to personalize your experience.',
                      style: TextStyle(color: Colors.white.withValues(alpha: .7))),
                  const SizedBox(height: 22),
                  TextFormField(
                    controller: _name,
                    style: const TextStyle(color: Colors.white),
                    decoration: _decoration('Full name'),
                    validator: (v) => (v == null || v.trim().length < 2) ? 'Enter your full name.' : null,
                  ),
                  const SizedBox(height: 14),
                  const Text('How should JARVIS address you?',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, children: ['Boss', 'Sir', "Ma'am", 'First name'].map((value) =>
                    ChoiceChip(
                      label: Text(value),
                      selected: _title == value,
                      onSelected: (_) => setState(() => _title = value),
                    )).toList()),
                  if (_title == 'First name') ...[
                    const SizedBox(height: 10),
                    TextField(controller: _customTitle, style: const TextStyle(color: Colors.white),
                        decoration: _decoration('Preferred name or title')),
                  ],
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: _pronouns,
                    dropdownColor: const Color(0xFF10141C),
                    decoration: _decoration('Pronouns'),
                    items: ['He/Him', 'She/Her', 'They/Them', 'Custom']
                        .map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                    onChanged: (v) => setState(() => _pronouns = v ?? 'They/Them'),
                  ),
                  if (_pronouns == 'Custom') ...[
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: _customPronouns,
                      style: const TextStyle(color: Colors.white),
                      decoration: _decoration('Your pronouns'),
                      validator: (_) => null,
                    ),
                  ],
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _email,
                    readOnly: true,
                    style: const TextStyle(color: Colors.white),
                    decoration: _decoration('Account email'),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _phone,
                    keyboardType: TextInputType.phone,
                    style: const TextStyle(color: Colors.white),
                    decoration: _decoration('Phone number', hint: '+91 98765 43210'),
                    validator: (v) {
                      final value = (v ?? '').trim();
                      if (value.isEmpty) return null;
                      final digits = value.replaceAll(RegExp(r'\\D'), '');
                      return digits.length < 10 || digits.length > 15 ? 'Enter a valid phone number.' : null;
                    },
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _bio,
                    minLines: 2,
                    maxLines: 4,
                    style: const TextStyle(color: Colors.white),
                    decoration: _decoration('Short bio / focus (optional)', hint: 'Engineering student and builder'),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: _glass,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _termsAccepted,
                      onChanged: (v) => setState(() => _termsAccepted = v ?? false),
                      title: const Text('I acknowledge the account privacy notice.',
                          style: TextStyle(color: Colors.white, fontSize: 13)),
                      subtitle: Text(
                        'Your account profile is stored securely in Firebase for account support. Anonymized usage analytics help improve the app. Profile details are not included in analytics events.',
                        style: TextStyle(color: Colors.white.withValues(alpha: .65), fontSize: 12),
                      ),
                      activeColor: _cyan,
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: const TextStyle(color: Color(0xFFFF2A5F))),
                  ],
                  const SizedBox(height: 18),
                  SizedBox(
                    height: 52,
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      style: FilledButton.styleFrom(
                        backgroundColor: _cyan,
                        foregroundColor: Colors.black,
                      ),
                      child: _saving
                          ? const CircularProgressIndicator(color: Colors.black)
                          : const Text('Save profile and continue'),
                    ),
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
