import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_android/services/google_calendar_sync_service.dart';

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
}
