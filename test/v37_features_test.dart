import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_android/models/automation_rule.dart';
import 'package:jarvis_android/services/local_index_service.dart';
import 'package:jarvis_android/services/telegram_remote_command_parser.dart';
import 'package:jarvis_android/services/remote_command_policy.dart';
import 'package:jarvis_android/services/voice_service.dart';

void main() {
  group('Telegram remote snapshot command policy', () {
    test('recognizes slash aliases and natural language requests', () {
      expect(TelegramRemoteCommandParser.isScreenSnapshotRequest('/screenshot'), isTrue);
      expect(TelegramRemoteCommandParser.isScreenSnapshotRequest('/snap'), isTrue);
      expect(TelegramRemoteCommandParser.isScreenSnapshotRequest('Please take a screenshot'), isTrue);
      expect(TelegramRemoteCommandParser.isScreenSnapshotRequest('send me a snapshot of the screen'), isTrue);
      expect(TelegramRemoteCommandParser.isScreenSnapshotRequest('show battery status'), isFalse);
    });

    test('enforces exact Telegram private sender and paired owner ID', () {
      expect(RemoteCommandPolicy.isAuthorizedPrivateSender(
        chatId: '123456',
        chatType: 'private',
        senderId: '123456',
        allowedOwnerTelegramId: '123456',
      ), isTrue);
      expect(RemoteCommandPolicy.isAuthorizedPrivateSender(
        chatId: '123456',
        chatType: 'private',
        senderId: '999999',
        allowedOwnerTelegramId: '123456',
      ), isFalse);
      expect(RemoteCommandPolicy.isAuthorizedPrivateSender(
        chatId: '-123456',
        chatType: 'group',
        senderId: '123456',
        allowedOwnerTelegramId: '123456',
      ), isFalse);
    });

    test('requires owner authorization and explicit device opt-in', () {
      expect(
        TelegramRemoteCommandParser.canRunScreenSnapshot(ownerAuthorized: false, optedIn: true),
        isFalse,
      );
      expect(
        TelegramRemoteCommandParser.canRunScreenSnapshot(ownerAuthorized: true, optedIn: false),
        isFalse,
      );
      expect(
        TelegramRemoteCommandParser.canRunScreenSnapshot(ownerAuthorized: true, optedIn: true),
        isTrue,
      );
    });
  });

  group('Duplex voice primitives', () {
    test('exposes the five supported voice states', () {
      expect(DuplexVoiceState.values.map((state) => state.name).toList(), [
        'idle',
        'wakeWordStandby',
        'listening',
        'thinking',
        'speaking',
      ]);
    });

    test('splits TTS output into sentence-sized chunks', () {
      expect(
        VoiceService.splitSentenceChunks('First sentence. Second sentence? Third sentence!'),
        ['First sentence.', 'Second sentence?', 'Third sentence!'],
      );
    });

    test('returns no chunks for blank text', () {
      expect(VoiceService.splitSentenceChunks('  \n  '), isEmpty);
    });
  });

  group('Local second-brain chunking', () {
    test('splits long text into overlapping bounded chunks', () {
      final source = List.filled(140, 'memory').join(' ');
      final chunks = LocalIndexService.chunkText(source, chunkSize: 500, overlap: 80);
      expect(chunks.length, greaterThan(1));
      expect(chunks.every((chunk) => chunk.length <= 500), isTrue);
      expect(chunks.first, isNotEmpty);
      expect(chunks.last, isNotEmpty);
    });

    test('formats retrieved memory with metadata and a strict character cap', () {
      final formatted = LocalIndexService.formatContextRows([
        {'source': 'fact', 'title': 'Profile', 'tags': 'personal', 'content': 'The user builds Android apps.'},
        {'source': 'note', 'title': 'Project', 'content': 'JARVIS PRO is an Android assistant.'},
      ], maxChars: 100);
      expect(formatted, contains('[fact · Profile · personal]'));
      expect(formatted.length, lessThanOrEqualTo(100));
    });

    test('rejects invalid overlap settings', () {
      expect(
        () => LocalIndexService.chunkText('text', chunkSize: 100, overlap: 100),
        throwsArgumentError,
      );
    });
  });

  group('AutomationRule evaluation', () {
    test('fires schedule rules only at the configured minute', () {
      final rule = AutomationRule(
        id: 'schedule-1',
        name: 'Morning Briefing',
        enabled: true,
        triggerType: AutomationTriggerType.schedule,
        triggerConfig: {'hour': 7, 'minute': 30},
        actionType: AutomationActionType.aiBriefing,
        actionConfig: {'prompt': 'brief me'},
        cooldownMinutes: 60,
      );
      expect(rule.shouldTrigger(now: DateTime(2026, 12, 12, 7, 30)), isTrue);
      expect(rule.shouldTrigger(now: DateTime(2026, 12, 12, 7, 31)), isFalse);
    });

    test('enforces cooldown and quiet hours', () {
      final now = DateTime(2026, 12, 12, 8, 0);
      final rule = AutomationRule(
        id: 'battery-1',
        name: 'Low battery',
        enabled: true,
        triggerType: AutomationTriggerType.batteryLevel,
        triggerConfig: {'threshold': 20, 'onlyWhenNotCharging': true},
        actionType: AutomationActionType.telegramDigest,
        actionConfig: {'message': 'low battery'},
        cooldownMinutes: 30,
        quietHoursStart: '22:00',
        quietHoursEnd: '07:00',
        lastTriggeredAt: now.subtract(const Duration(minutes: 10)),
      );
      expect(rule.shouldTrigger(
        now: now,
        batteryLevel: 15,
        isCharging: false,
      ), isFalse);
      final cooled = rule.copyWith(lastTriggeredAt: now.subtract(const Duration(hours: 1)));
      expect(cooled.shouldTrigger(
        now: now,
        batteryLevel: 15,
        isCharging: false,
      ), isTrue);
      expect(cooled.shouldTrigger(
        now: DateTime(2026, 12, 12, 23, 30),
        batteryLevel: 15,
        isCharging: false,
      ), isFalse);
    });

    test('matches charging and notification keyword events', () {
      final charging = AutomationRule(
        id: 'charging-1',
        name: 'Charging started',
        enabled: true,
        triggerType: AutomationTriggerType.chargingState,
        triggerConfig: {'charging': true},
        actionType: AutomationActionType.speakAnnouncement,
        actionConfig: {'text': 'Charging'},
      );
      expect(charging.shouldTrigger(now: DateTime.now(), isCharging: true), isTrue);

      final notification = AutomationRule(
        id: 'notification-1',
        name: 'VIP notification',
        enabled: true,
        triggerType: AutomationTriggerType.notificationKeyword,
        triggerConfig: {'keyword': 'vip'},
        actionType: AutomationActionType.aiBriefing,
        actionConfig: {'prompt': 'summarize'},
      );
      expect(notification.shouldTrigger(
        now: DateTime.now(),
        notificationText: 'VIP: meeting moved',
      ), isTrue);
    });

    test('serializes rules without losing trigger and action configuration', () {
      final rule = AutomationRule(
        id: 'rule-1',
        name: 'Test',
        enabled: false,
        triggerType: AutomationTriggerType.wifiConnected,
        triggerConfig: {'ssid': 'home'},
        actionType: AutomationActionType.runTaskGoal,
        actionConfig: {'goal': 'open dashboard'},
        cooldownMinutes: 12,
      );
      final restored = AutomationRule.fromJson(rule.toJson());
      expect(restored.id, rule.id);
      expect(restored.triggerType, rule.triggerType);
      expect(restored.actionType, rule.actionType);
      expect(restored.triggerConfig['ssid'], 'home');
      expect(restored.actionConfig['goal'], 'open dashboard');
    });
  });
}
