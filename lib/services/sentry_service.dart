import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'personality_service.dart';
import 'settings_service.dart';
import 'telegram_service.dart';
import 'voice_service.dart';

/// Tactical Sentry Mode reports native motion telemetry and forwards a photo
/// only when the native layer supplies non-empty image bytes. A movement event
/// alone never implies that a photo was captured.
class SentryService extends ChangeNotifier {
  SentryService._();
  static final SentryService instance = SentryService._();

  static const MethodChannel _channel = MethodChannel('com.mokshith.jarvis/accessibility');

  bool _isArmed = false;
  bool get isArmed => _isArmed;

  bool _breachDetected = false;
  bool get breachDetected => _breachDetected;

  DateTime? _lastBreachTime;
  DateTime? get lastBreachTime => _lastBreachTime;

  /// Handles incoming native sentry call dispatched by [NativeBridgeService].
  Future<void> handleNativeCall(MethodCall call) async {
    if (call.method == 'onSentryMovementDetected') {
      final payload = call.arguments is Map
          ? Map<Object?, Object?>.from(call.arguments as Map)
          : const <Object?, Object?>{};
      await _handleBreach(payload);
    }
  }

  Future<bool> armSentry() async {
    try {
      final success = await _channel.invokeMethod<bool>('startSentryMode') ?? false;
      _isArmed = success;
      _breachDetected = false;
      notifyListeners();

      if (success) {
        final msg = PersonalityService.instance.getSentryAck(arm: true);
        try {
          await VoiceService.instance.speak(msg);
        } catch (error) {
          debugPrint('[SentryService] Arm acknowledgement failed: $error');
        }
      }
      return success;
    } catch (e) {
      debugPrint('[SentryService] Arm failed: $e');
      _isArmed = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> disarmSentry() async {
    try {
      final stopped = await _channel.invokeMethod<bool>('stopSentryMode');
      if (stopped != true) {
        debugPrint('[SentryService] Native stopSentryMode did not confirm shutdown; retaining armed state.');
        return false;
      }
    } catch (error) {
      debugPrint('[SentryService] stopSentryMode failed; retaining armed state: $error');
      return false;
    }
    _isArmed = false;
    _breachDetected = false;
    notifyListeners();

    final msg = PersonalityService.instance.getSentryAck(arm: false);
    try {
      await VoiceService.instance.speak(msg);
    } catch (error) {
      debugPrint('[SentryService] Disarm acknowledgement failed: $error');
    }
    return true;
  }

  Future<void> toggleSentry() async {
    if (_isArmed) {
      await disarmSentry();
    } else {
      await armSentry();
    }
  }

  Future<void> _handleBreach(Map<Object?, Object?> payload) async {
    if (!_isArmed) return;
    _breachDetected = true;
    _lastBreachTime = DateTime.now();
    notifyListeners();

    HapticFeedback.heavyImpact();

    // 1. Vocal deterrent; do not claim that a camera was activated.
    const alertSpeech = 'Possible movement detected. JARVIS sent an anti-theft alert. Camera evidence is attached only if capture was available.';
    unawaited(() async {
      try {
        await VoiceService.instance.speak(alertSpeech);
      } catch (error) {
        debugPrint('[SentryService] Breach voice alert failed: $error');
      }
    }());

    // 2. Send evidence only when the native layer actually supplied image bytes.
    // The current native callback sends empty base64/path fields, so it falls
    // back to a telemetry-only alert instead of claiming a photo was captured.
    final settings = SettingsService.instance;
    final ownerChat = settings.telegramOwnerChatId;
    if (ownerChat.isNotEmpty) {
      final timeFormatted = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
      final delta = payload['delta'];
      final deltaText = delta is num
          ? '\n📈 *Motion*: ${delta.toStringAsFixed(2)} m/s²'
          : '';
      final encodedPhoto = payload['base64'];
      final hasPhoto = encodedPhoto is String && encodedPhoto.trim().isNotEmpty;
      final caption = '🚨 *J.A.R.V.I.S. SENTRY ALERT*\n'
          '⚠️ *Possible Movement Detected*\n'
          '⏱ *Timestamp*: $timeFormatted$deltaText\n'
          '🛡 *Evidence*: ${hasPhoto ? 'Photo attached' : 'Motion telemetry only; no photo was captured'}';

      try {
        if (hasPhoto) {
          final delivered = await TelegramService.instance.sendPhoto(
            ownerChat,
            encodedPhoto,
            caption: caption,
          );
          if (!delivered) {
            await TelegramService.instance.sendMessage(
              ownerChat,
              '$caption\n⚠️ *Photo delivery failed.*',
              parseMode: 'Markdown',
            );
          }
        } else {
          await TelegramService.instance.sendMessage(
            ownerChat,
            caption,
            parseMode: 'Markdown',
          );
        }
      } catch (error) {
        debugPrint('[SentryService] Telegram breach alert failed: $error');
      }
    }
  }
}
