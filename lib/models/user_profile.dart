import 'package:cloud_firestore/cloud_firestore.dart';

class UserProfile {
  const UserProfile({
    required this.uid,
    required this.fullName,
    required this.preferredTitle,
    required this.pronouns,
    required this.email,
    required this.phoneNumber,
    required this.roleBio,
    required this.authProvider,
    required this.appVersion,
    required this.termsAcceptedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String uid;
  final String fullName;
  final String preferredTitle;
  final String pronouns;
  final String email;
  final String phoneNumber;
  final String roleBio;
  final String authProvider;
  final String appVersion;
  final DateTime termsAcceptedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'fullName': fullName,
        'preferredTitle': preferredTitle,
        'pronouns': pronouns,
        'email': email,
        'phoneNumber': phoneNumber,
        'roleBio': roleBio,
        'authProvider': authProvider,
        'appVersion': appVersion,
        'termsAcceptedAt': termsAcceptedAt.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    DateTime date(Object? value, [DateTime? fallback]) {
      if (value is Timestamp) return value.toDate();
      if (value is DateTime) return value;
      return DateTime.tryParse(value?.toString() ?? '') ??
          fallback ??
          DateTime.now();
    }

    final created = date(json['createdAt']);
    return UserProfile(
      uid: (json['uid'] ?? '').toString(),
      fullName: (json['fullName'] ?? '').toString(),
      preferredTitle: (json['preferredTitle'] ?? 'Boss').toString(),
      pronouns: (json['pronouns'] ?? 'They/Them').toString(),
      email: (json['email'] ?? '').toString(),
      phoneNumber: (json['phoneNumber'] ?? '').toString(),
      roleBio: (json['roleBio'] ?? '').toString(),
      authProvider: (json['authProvider'] ?? 'unknown').toString(),
      appVersion: (json['appVersion'] ?? '3.7.0+370').toString(),
      termsAcceptedAt: date(json['termsAcceptedAt'], created),
      createdAt: created,
      updatedAt: date(json['updatedAt'], created),
    );
  }
}
