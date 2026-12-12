import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_profile.dart';

class UserProfileService {
  UserProfileService._();
  static final UserProfileService instance = UserProfileService._();

  static const String _fileName = 'jarvis_user_profile.json';
  UserProfile? _activeProfile;
  String? _activeUid;

  UserProfile? get activeProfile => _activeProfile;
  String? get activeUid => _activeUid;
  String get profileFileName => _fileName;

  Future<File> _profileFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  Future<void> init(User user) async {
    _activeUid = user.uid;
    final prefs = await SharedPreferences.getInstance();
    final file = await _profileFile();
    UserProfile? profile;

    if (await file.exists()) {
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic> && decoded['uid'] == user.uid) {
          profile = UserProfile.fromJson(decoded);
        }
      } catch (_) {
        // A malformed local cache is recovered from Firestore below.
      }
    }

    final doc = FirebaseFirestore.instance.collection('users').doc(user.uid);
    try {
      final snapshot = await doc.get().timeout(const Duration(seconds: 8));
      final cloud = snapshot.data();
      if (cloud != null) {
        final cloudProfile = UserProfile.fromJson({...cloud, 'uid': user.uid});
        profile ??= cloudProfile;
        if (!await file.exists()) {
          await _writeLocal(cloudProfile);
        }
      }
      final activity = {
        'lastActiveAt': FieldValue.serverTimestamp(),
        'email': user.email ?? profile?.email ?? '',
        'authProvider': user.providerData.isNotEmpty
            ? user.providerData.first.providerId
            : 'unknown',
      };
      if (cloud == null && profile != null) {
        await doc.set({
          ...profile.toJson(),
          ...activity,
        }, SetOptions(merge: true)).timeout(const Duration(seconds: 8));
      } else {
        await doc.set(activity, SetOptions(merge: true))
            .timeout(const Duration(seconds: 8));
      }
    } catch (_) {
      // Keep local-first profile access when Firestore is temporarily offline.
    }

    _activeProfile = profile;
    if (profile != null) {
      await prefs.setBool('profile_complete_${user.uid}', true);
    }
  }

  Future<void> _writeLocal(UserProfile profile) async {
    final file = await _profileFile();
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(profile.toJson()),
      flush: true,
    );
  }

  Future<void> saveProfile(UserProfile profile) async {
    if (_activeUid != null && _activeUid != profile.uid) {
      throw StateError('Profile does not belong to the active account.');
    }

    // Commit locally first. A slow/offline Firestore request must never keep
    // the onboarding screen spinning or prevent the owner from entering JARVIS.
    await _writeLocal(profile);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('profile_complete_${profile.uid}', true);
    _activeUid = profile.uid;
    _activeProfile = profile;

    // Cloud sync is best-effort and bounded. The local profile remains usable
    // even when Firestore is unavailable or its rules need attention.
    unawaited(_syncProfileToCloud(profile));
  }

  Future<void> _syncProfileToCloud(UserProfile profile) async {
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(profile.uid)
          .set({
            ...profile.toJson(),
            'lastActiveAt': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true))
          .timeout(const Duration(seconds: 10));
    } catch (error) {
      debugPrint('JARVIS profile cloud sync deferred: $error');
    }
  }

  Future<bool> isProfileCompleteFor(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    final profile = _activeProfile;
    if (profile?.uid == uid && profile!.fullName.trim().isNotEmpty) {
      return prefs.getBool('profile_complete_$uid') == true ||
          profile.fullName.trim().isNotEmpty;
    }
    return false;
  }

  @visibleForTesting
  void setProfileForTesting(UserProfile? profile) {
    _activeProfile = profile;
    _activeUid = profile?.uid;
  }

  String buildPersonaContext() {
    final profile = _activeProfile;
    if (profile == null) return '';
    final name = profile.fullName.trim().isEmpty ? 'the account holder' : profile.fullName.trim();
    final title = profile.preferredTitle.trim().isEmpty ? 'Boss' : profile.preferredTitle.trim();
    final pronouns = profile.pronouns.trim().isEmpty ? 'Not specified' : profile.pronouns.trim();
    final bio = profile.roleBio.trim().isEmpty ? 'Not provided' : profile.roleBio.trim();
    return 'ACTIVE USER PROFILE (PERSONA CONTEXT):\n'
        'Name: $name. Address them as: $title. Pronouns: $pronouns. '
        'Background: $bio. Treat this person as the account owner and personalize respectfully.';
  }

  Future<void> clearActiveSession() async {
    _activeUid = null;
    _activeProfile = null;
  }

  Future<void> logProfileCompleted() async {
    try {
      await FirebaseAnalytics.instance
          .logEvent(name: 'profile_completed')
          .timeout(const Duration(seconds: 3));
    } catch (error) {
      debugPrint('JARVIS profile analytics deferred: $error');
    }
  }

  Future<void> logFeatureUsed(String featureName) async {
    final safeName = featureName.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]+'), '_');
    if (safeName.isEmpty) return;
    try {
      await FirebaseAnalytics.instance.logEvent(
        name: 'feature_used',
        parameters: {'feature_name': safeName},
      );
    } catch (_) {
      // Analytics must never block a local feature.
    }
  }
}
