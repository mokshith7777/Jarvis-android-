import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../models/user_profile.dart';
import '../../services/firebase_auth_service.dart';
import '../../services/user_profile_service.dart';

class AccountProfileScreen extends StatefulWidget {
  const AccountProfileScreen({super.key});

  @override
  State<AccountProfileScreen> createState() => _AccountProfileScreenState();
}

class _AccountProfileScreenState extends State<AccountProfileScreen> {
  final _name = TextEditingController();
  final _title = TextEditingController();
  final _pronouns = TextEditingController();
  final _phone = TextEditingController();
  final _bio = TextEditingController();
  bool _saving = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    final profile = UserProfileService.instance.activeProfile;
    final user = FirebaseAuth.instance.currentUser;
    _name.text = profile?.fullName ?? user?.displayName ?? '';
    _title.text = profile?.preferredTitle ?? 'Boss';
    _pronouns.text = profile?.pronouns ?? 'They/Them';
    _phone.text = profile?.phoneNumber ?? '';
    _bio.text = profile?.roleBio ?? '';
    _loaded = true;
  }

  @override
  void dispose() {
    _name.dispose();
    _title.dispose();
    _pronouns.dispose();
    _phone.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _name.text.trim().length < 2 || _saving) return;
    setState(() => _saving = true);
    try {
      final old = UserProfileService.instance.activeProfile;
      final now = DateTime.now().toUtc();
      await UserProfileService.instance.saveProfile(UserProfile(
        uid: user.uid,
        fullName: _name.text.trim(),
        preferredTitle: _title.text.trim().isEmpty ? 'Boss' : _title.text.trim(),
        pronouns: _pronouns.text.trim().isEmpty ? 'They/Them' : _pronouns.text.trim(),
        email: user.email ?? old?.email ?? '',
        phoneNumber: _phone.text.trim(),
        roleBio: _bio.text.trim(),
        authProvider: old?.authProvider ?? (user.providerData.isEmpty ? 'unknown' : user.providerData.first.providerId),
        appVersion: '3.7.0+370',
        termsAcceptedAt: old?.termsAcceptedAt ?? now,
        createdAt: old?.createdAt ?? now,
        updatedAt: now,
      ));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile updated.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile could not be synchronized. Check your connection.')));
      }
      debugPrint('Profile update failed: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(title: const Text('Account & Boss Profile')),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Full name')),
          TextField(controller: _title, decoration: const InputDecoration(labelText: 'Preferred title')),
          TextField(controller: _pronouns, decoration: const InputDecoration(labelText: 'Pronouns')),
          TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone number')),
          TextField(controller: _bio, minLines: 2, maxLines: 4, decoration: const InputDecoration(labelText: 'Short bio / focus')),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving ? const CircularProgressIndicator() : const Text('Save profile'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Sign out of JARVIS PRO?'),
                  content: const Text('Your locally saved profile remains on this device.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
                  ],
                ),
              );
              if (confirmed == true && context.mounted) {
                await FirebaseAuthService().signOut();
                if (context.mounted) Navigator.of(context).popUntil((route) => route.isFirst);
              }
            },
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
        ],
      ),
    );
  }
}
