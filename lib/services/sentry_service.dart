import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import 'personality_service.dart';
import 'settings_service.dart';
import 'telegram_service.dart';
import 'voice_service.dart';

/// Explicit opt-in SENTRY. The native service never accesses the microphone.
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

  Future<void> handleNativeCall(MethodCall call) async {
    if (call.method != 'onSentryMovementDetected') return;
    final p = call.arguments is Map ? Map<Object?, Object?>.from(call.arguments as Map) : <Object?, Object?>{};
    await _handleBreach(p);
  }

  Future<bool> armSentry() async {
    try {
      if (!(await Permission.camera.request()).isGranted) return false;
      if (!(await Permission.locationWhenInUse.request()).isGranted) return false;
      if (defaultTargetPlatform == TargetPlatform.android &&
          !(await Permission.notification.request()).isGranted) return false;
      _isArmed = await _channel.invokeMethod<bool>('startSentryMode') ?? false;
      _breachDetected = false;
      notifyListeners();
      if (_isArmed) {
        try { await VoiceService.instance.speak(PersonalityService.instance.getSentryAck(arm: true)); } catch (_) {}
      }
      return _isArmed;
    } catch (e) {
      debugPrint('[SentryService] Arm failed: $e');
      _isArmed = false; notifyListeners(); return false;
    }
  }

  /// Telegram remote arming never opens Android permission dialogs in the
  /// background. Permissions must already have been granted on the device.
  Future<bool> armSentryFromRemote() async {
    try {
      final camera = await Permission.camera.status;
      final location = await Permission.locationWhenInUse.status;
      final notification = defaultTargetPlatform == TargetPlatform.android
          ? await Permission.notification.status
          : PermissionStatus.granted;
      if (!camera.isGranted || !location.isGranted || !notification.isGranted) {
        return false;
      }
      _isArmed = await _channel.invokeMethod<bool>('startSentryMode') ?? false;
      notifyListeners();
      return _isArmed;
    } catch (e) {
      debugPrint('[SentryService] Remote arm failed: $e');
      return false;
    }
  }

  Future<bool> disarmSentry() async {
    try {
      if (await _channel.invokeMethod<bool>('stopSentryMode') != true) return false;
      _isArmed = false; _breachDetected = false; notifyListeners();
      try { await VoiceService.instance.speak(PersonalityService.instance.getSentryAck(arm: false)); } catch (_) {}
      return true;
    } catch (e) { debugPrint('[SentryService] Stop failed: $e'); return false; }
  }

  Future<void> toggleSentry() async {
    if (_isArmed) { await disarmSentry(); } else { await armSentry(); }
  }

  Future<void> _handleBreach(Map<Object?, Object?> p) async {
    if (!_isArmed) return;
    _breachDetected = true; _lastBreachTime = DateTime.now(); notifyListeners();
    HapticFeedback.heavyImpact();
    final chat = SettingsService.instance.telegramOwnerChatId;
    if (chat.isEmpty) return;
    final t = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
    final delta = p['delta'], lat = p['latitude'], lon = p['longitude'], accuracy = p['accuracy'];
    final motion = delta is num ? '\n📈 *Motion*: ${delta.toStringAsFixed(2)} m/s²' : '';
    final loc = lat is num && lon is num
      ? '\n📍 *Location*: ${lat.toStringAsFixed(6)}, ${lon.toStringAsFixed(6)}${accuracy is num ? ' (±${accuracy.toStringAsFixed(0)} m)' : ''}'
      : '\n📍 *Location*: unavailable';
    final photo = p['base64'];
    final hasPhoto = photo is String && photo.isNotEmpty;
    final caption = '🚨 *J.A.R.V.I.S. SENTRY ALERT*\n⚠️ *Possible Movement Detected*\n⏱ *Timestamp*: $t$motion$loc\n🛡 *Evidence*: ${hasPhoto ? 'Photo attached' : 'Photo unavailable'}';
    try {
      if (hasPhoto) {
        final ok = await TelegramService.instance.sendPhoto(chat, base64Decode(photo), caption: caption);
        if (!ok) await TelegramService.instance.sendMessage(chat, '$caption\n⚠️ Photo delivery failed.', parseMode: 'Markdown');
      } else {
        await TelegramService.instance.sendMessage(chat, caption, parseMode: 'Markdown');
      }
    } catch (e) { debugPrint('[SentryService] Telegram alert failed: $e'); }
  }
}
