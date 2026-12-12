import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_android/screens/auth_gate_screen.dart';
import 'package:jarvis_android/screens/splash/jarvis_pro_intro.dart';
import 'package:jarvis_android/services/firebase_auth_service.dart';
import 'package:jarvis_android/services/google_calendar_service.dart';
import 'package:jarvis_android/services/google_calendar_sync_service.dart';
import 'package:jarvis_android/models/user_profile.dart';
import 'package:jarvis_android/services/user_profile_service.dart';

class _FakeAuthService extends FirebaseAuthService {
  _FakeAuthService(this.session);

  final User? session;

  @override
  User? get currentUser => session;

  @override
  Future<void> initialize() async {}

  @override
  Future<User?> signInSilently() async => session;

  @override
  Future<User?> signInWithGoogle() async => session;
}


void main() {
  group('JarvisCalendarEvent.fromGoogleJson', () {
    test('parses timed event and builds AI To-Do payload', () {
      final raw = <String, dynamic>{
        'id': 'evt_101',
        'summary': 'JARVIS Release Review',
        'location': 'Google Meet',
        'description': 'Verify Phase 4 auth + calendar sync',
        'htmlLink': 'https://calendar.google.com/event?eid=101',
        'start': <String, dynamic>{'dateTime': '2026-12-09T10:00:00+05:30'},
        'end': <String, dynamic>{'dateTime': '2026-12-09T10:45:00+05:30'},
      };
      final event = JarvisCalendarEvent.fromGoogleJson(raw);
      expect(event, isNotNull);
      expect(event!.id, 'evt_101');
      expect(event.title, 'JARVIS Release Review');
      expect(event.isAllDay, isFalse);
      final todo = event.toAiTodoPayload();
      expect(todo['source'], 'google_calendar');
      expect(todo['externalId'], 'evt_101');
      expect(todo['location'], 'Google Meet');
      expect(todo['isAllDay'], isFalse);
      expect(todo['link'], 'https://calendar.google.com/event?eid=101');
    });

    test('parses all-day event and defaults missing summary', () {
      final raw = <String, dynamic>{
        'id': 'evt_102',
        'start': <String, dynamic>{'date': '2026-12-10'},
        'end': <String, dynamic>{'date': '2026-12-11'},
      };
      final event = JarvisCalendarEvent.fromGoogleJson(raw);
      expect(event, isNotNull);
      expect(event!.title, 'Untitled Event');
      expect(event.isAllDay, isTrue);
    });

    test('rejects malformed and zero-length events', () {
      expect(JarvisCalendarEvent.fromGoogleJson(<String, dynamic>{}), isNull);
      expect(
        JarvisCalendarEvent.fromGoogleJson(<String, dynamic>{
          'id': 'bad',
          'start': <String, dynamic>{'dateTime': '2026-12-10T10:00:00Z'},
          'end': <String, dynamic>{'dateTime': '2026-12-10T10:00:00Z'},
        }),
        isNull,
      );
    });
  });

  group('Post-splash Google authentication gate', () {
    testWidgets('shows AuthGateScreen after the splash when signed out',
        (tester) async {
      final auth = _FakeAuthService(null);

      await tester.pumpWidget(
        MaterialApp(
          home: JarvisProIntro(
            child: AuthGateScreen(
              authService: auth,
              onAuthenticated: (_) {},
            ),
          ),
        ),
      );
      // The authentication screen has a deliberate, repeating reactor pulse.
      // pumpAndSettle() can never finish while that animation is active.
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.text('J A R V I S'), findsOneWidget);
      expect(find.text('CONTINUE WITH GOOGLE'), findsOneWidget);
      expect(find.text('CREATE ACCOUNT'), findsOneWidget);
      expect(find.text('Welcome back.'), findsOneWidget);
      expect(find.text('IDENTITY AUTHORIZATION'), findsOneWidget);
    });

  });

  group('Boss profile serialization and persona', () {
    test('round-trips the local profile JSON fields', () {
      final now = DateTime.utc(2026, 12, 12, 10);
      final profile = UserProfile(
        uid: 'uid-1',
        fullName: 'Alex Example',
        preferredTitle: 'Boss',
        pronouns: 'They/Them',
        email: 'alex@example.test',
        phoneNumber: '+911234567890',
        roleBio: 'Engineering student and builder',
        authProvider: 'google.com',
        appVersion: '3.7.0+370',
        termsAcceptedAt: now,
        createdAt: now,
        updatedAt: now,
      );
      final restored = UserProfile.fromJson(profile.toJson());
      expect(restored.uid, profile.uid);
      expect(restored.fullName, profile.fullName);
      expect(restored.preferredTitle, profile.preferredTitle);
      expect(restored.pronouns, profile.pronouns);
      expect(restored.phoneNumber, profile.phoneNumber);
      expect(restored.roleBio, profile.roleBio);
      expect(restored.termsAcceptedAt, now);
    });

    test('builds concise Boss persona context from active profile', () {
      final now = DateTime.utc(2026, 12, 12);
      final profile = UserProfile(
        uid: 'uid-2',
        fullName: 'Alex Example',
        preferredTitle: 'Boss',
        pronouns: 'He/Him',
        email: 'alex@example.test',
        phoneNumber: '',
        roleBio: 'Engineering student and builder',
        authProvider: 'password',
        appVersion: '3.7.0+370',
        termsAcceptedAt: now,
        createdAt: now,
        updatedAt: now,
      );
      UserProfileService.instance.setProfileForTesting(profile);
      final context = UserProfileService.instance.buildPersonaContext();
      expect(context, contains('Alex Example'));
      expect(context, contains('Boss'));
      expect(context, contains('He/Him'));
      expect(context, contains('Engineering student and builder'));
      UserProfileService.instance.setProfileForTesting(null);
    });
  });

  group('GoogleCalendarService Firebase options fallback', () {
    test('uses initialized Firebase options when Dart defines are absent', () {
      const nativeOptions = FirebaseOptions(
        apiKey: 'native-config-api-key',
        appId: '1:332238280284:android:example',
        messagingSenderId: '332238280284',
        projectId: 'jarvis-android77',
      );

      final resolved = GoogleCalendarService.resolveFirebaseOptions(
        initializedOptions: nativeOptions,
      );

      expect(resolved.projectId, 'jarvis-android77');
      expect(resolved.appId, '1:332238280284:android:example');
      expect(resolved.messagingSenderId, '332238280284');
      expect(resolved.apiKey, 'native-config-api-key');
      expect(
        () => GoogleCalendarService.validateConfiguration(
          options: resolved,
          webClientId:
              '332238280284-k42g65gfmg555ebmn5b1de34dlobqggq.apps.googleusercontent.com',
        ),
        returnsNormally,
      );
    });

    test('rejects a Web OAuth client ID from a different Firebase project', () {
      const options = FirebaseOptions(
        apiKey: 'native-config-api-key',
        appId: '1:332238280284:android:example',
        messagingSenderId: '332238280284',
        projectId: 'jarvis-android77',
      );

      expect(
        () => GoogleCalendarService.validateConfiguration(
          options: options,
          webClientId:
              '999999999999-other.apps.googleusercontent.com',
        ),
        throwsStateError,
      );
    });
  });
}
