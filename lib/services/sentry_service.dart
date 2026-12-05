import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'personality_service.dart';
import 'settings_service.dart';
import 'telegram_service.dart';
import 'voice_service.dart';

/// Tactical Sentry Mode uses native motion sensors only.
/// It reports movement telemetry and never activates the camera.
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
      await _handleBreach();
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

  Future<void> _handleBreach() async {
    if (!_isArmed) return;
    _breachDetected = true;
    _lastBreachTime = DateTime.now();
    notifyListeners();

    HapticFeedback.heavyImpact();

    // 1. Imposing vocal deterrence
    const alertSpeech = 'Possible movement detected. Motion-sensor telemetry recorded. The movement source is unverified. No camera was activated.';
    unawaited(() async {
      try {
        await VoiceService.instance.speak(alertSpeech);
      } catch (error) {
        debugPrint('[SentryService] Breach voice alert failed: $error');
      }
    }());

    // 2. Dispatch a text-only motion telemetry alert to the paired Telegram terminal.
    final settings = SettingsService.instance;
    final ownerChat = settings.telegramOwnerChatId;
    if (ownerChat.isNotEmpty) {
      final timeFormatted = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
      final caption = '🚨 *J.A.R.V.I.S. SENTRY ALERT*\n'
          '⚠️ *Unauthorized Movement Detected!*\n'
          '⏱ *Timestamp*: $timeFormatted\n'
          '🛡 *Status*: Motion-sensor telemetry logged. Movement source is unverified; no camera capture.';

      try {
        await TelegramService.instance.sendMessage(ownerChat, caption);
      } catch (error) {
        debugPrint('[SentryService] Telegram breach alert failed: $error');
      }
    }
  }
}

