import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_android/services/remote_command_policy.dart';

void main() {
  group('Telegram-only bridge surface', () {
    test('allows only the minimal bridge command names', () {
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/status'), isTrue);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/battery'), isTrue);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/tokens'), isTrue);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/pair'), isTrue);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/menu'), isFalse);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/dashboard'), isFalse);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/screenshot'), isTrue);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/snap'), isTrue);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/model'), isTrue);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/Jarvis'), isTrue);
      expect(RemoteCommandPolicy.isSupportedTelegramCommand('/sentry'), isTrue);
    });

    test('accepts only image and video attachment MIME types', () {
      expect(RemoteCommandPolicy.isSupportedMediaMimeType('image/jpeg'), isTrue);
      expect(RemoteCommandPolicy.isSupportedMediaMimeType('video/mp4'), isTrue);
      expect(RemoteCommandPolicy.isSupportedMediaMimeType('application/pdf'), isFalse);
      expect(RemoteCommandPolicy.isSupportedMediaMimeType('text/plain'), isFalse);
    });
  });
  group('Telegram sender authorization', () {
    test('authorizes only the paired private owner identity', () {
      expect(
        RemoteCommandPolicy.isAuthorizedPrivateSender(
          chatId: '12345',
          chatType: 'private',
          senderId: '12345',
          allowedOwnerTelegramId: '12345',
        ),
        isTrue,
      );
    });

    test('rejects a second private chat because only the paired owner is allowed', () {
      expect(
        RemoteCommandPolicy.isAuthorizedPrivateSender(
          chatId: '23456',
          chatType: 'private',
          senderId: '23456',
          allowedOwnerTelegramId: '12345',
        ),
        isFalse,
      );
    });

    test('rejects groups, sender/chat mismatches and unknown users', () {
      bool allowed({
        required String chatId,
        required String chatType,
        required String senderId,
      }) =>
          RemoteCommandPolicy.isAuthorizedPrivateSender(
            chatId: chatId,
            chatType: chatType,
            senderId: senderId,
            allowedOwnerTelegramId: '12345',
          );

      expect(
        allowed(chatId: '-100123', chatType: 'supergroup', senderId: '12345'),
        isFalse,
      );
      expect(
        allowed(chatId: '12345', chatType: 'private', senderId: '99999'),
        isFalse,
      );
      expect(
        allowed(chatId: '99999', chatType: 'private', senderId: '99999'),
        isFalse,
      );
      expect(
        RemoteCommandPolicy.isPrivateSelfChat(
          chatId: '12345',
          chatType: 'group',
          senderId: '12345',
        ),
        isFalse,
      );
    });
  });

  group('Remote device privacy policy', () {
    test('blocks microphone activation, listening and audio capture', () {
      for (final command in [
        'enable microphone',
        'start listening',
        'record audio',
        'record my voice',
        'start recording',
        'stop listening',
        'identify this song',
        'identify music',
        'scan ambient sound',
        'stop voice listening',
        'hands free',
        'continuous listening',
        'turn on always on',
        'enable always on',
        'activate always on',
        'wake word',
      ]) {
        expect(
          RemoteCommandPolicy.localOnlyReason(command),
          isNotNull,
          reason: command,
        );
      }
    });

    test('blocks camera capture and camera-based tools', () {
      for (final command in [
        'open camera',
        'take a photo',
        'capture image',
        'run JARVIS Eye',
        'start Optical Solver',
        'look at this',
        'what is this',
        'scan this',
        'inspect this',
        'what do you see',
        'solve this',
        'solve equation',
        'inspect error',
        'split bill',
        'split this bill',
        'solve math',
        'analyze circuit',
      ]) {
        expect(
          RemoteCommandPolicy.localOnlyReason(command),
          isNotNull,
          reason: command,
        );
      }
    });

    test('blocks remote permission and sensor access requests', () {
      expect(
        RemoteCommandPolicy.localOnlyReason('grant camera permission'),
        isNotNull,
      );
      expect(
        RemoteCommandPolicy.localOnlyReason('open permission settings'),
        isNotNull,
      );
      expect(
        RemoteCommandPolicy.localOnlyReason('open permissions'),
        isNotNull,
      );
      expect(
        RemoteCommandPolicy.localOnlyReason('show microphone status'),
        isNull,
      );
      expect(
        RemoteCommandPolicy.localOnlyReason('show camera status'),
        isNull,
      );
      expect(
        RemoteCommandPolicy.localOnlyReason('show permission status'),
        isNull,
      );
      expect(
        RemoteCommandPolicy.localOnlyReason('show sound radar status'),
        isNotNull,
      );
      for (final command in [
        'show microphone status and listen to the room',
        'show camera status and take a photo',
        'show permission status and open permission settings',
      ]) {
        expect(
          RemoteCommandPolicy.localOnlyReason(command),
          isNotNull,
          reason: command,
        );
      }
      expect(
        RemoteCommandPolicy.localOnlyReason(
          'show camera status and open camera',
        ),
        isNotNull,
      );
    });
  });

  group('Telegram action approval tokens', () {
    test('accepts only the exact non-empty pending-action token', () {
      expect(
        RemoteCommandPolicy.matchesApprovalToken(
          expectedToken: 'a1b2c3d4',
          suppliedToken: 'a1b2c3d4',
        ),
        isTrue,
      );
      expect(
        RemoteCommandPolicy.matchesApprovalToken(
          expectedToken: 'a1b2c3d4',
          suppliedToken: 'old-token',
        ),
        isFalse,
      );
      expect(
        RemoteCommandPolicy.matchesApprovalToken(
          expectedToken: null,
          suppliedToken: 'a1b2c3d4',
        ),
        isFalse,
      );
      expect(
        RemoteCommandPolicy.matchesApprovalToken(
          expectedToken: '',
          suppliedToken: 'a1b2c3d4',
        ),
        isFalse,
      );
    });
  });

  group('Telegram outbound secret redaction', () {
    test('redacts configured secrets and common provider token formats', () {
      const configuredSecret = 'private-configured-secret-123';
      const botToken = 'bot123456:abcdefghijklmnopqrstuvwxyzABCDE';
      const apiKey = 'sk-abcdefghijklmnopqrstuvwxyz123456';
      const bearer = 'Bearer abcdefghijklmnopqrstuvwxyz123456';
      const homeAssistantSecret = 'ha-long-lived-token-123456789';
      const genericToken = 'token=generic-access-token-123456';

      final result = RemoteCommandPolicy.sanitizeOutboundText(
        'configured=$configuredSecret bot=$botToken key=$apiKey auth=$bearer '
        'homeAssistant=$homeAssistantSecret $genericToken',
        secrets: const [configuredSecret, homeAssistantSecret],
      );

      expect(result, isNot(contains(configuredSecret)));
      expect(result, isNot(contains(botToken)));
      expect(result, isNot(contains(apiKey)));
      expect(result, isNot(contains(bearer)));
      expect(result, isNot(contains(homeAssistantSecret)));
      expect(result, isNot(contains('generic-access-token-123456')));
      expect(result, contains('[REDACTED]'));
    });

    test('redacts Telegram API request URLs', () {
      final result = RemoteCommandPolicy.sanitizeOutboundText(
        'Request failed: https://api.telegram.org/bot123456:abcdefghijklmnopqrstuvwxyzABCDE/getMe',
      );
      expect(result, isNot(contains('abcdefghijklmnopqrstuvwxyzABCDE')));
      expect(result, contains('[REDACTED TELEGRAM REQUEST]'));
    });
  });
}
