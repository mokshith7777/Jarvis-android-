import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'air_gesture_service.dart';
import 'charging_telemetry_service.dart';
import 'sentry_service.dart';
import 'routine_automation_service.dart';
import 'settings_service.dart';

/// Centralized Native Bridge Dispatcher for MethodChannel callbacks.
///
/// Prevents handler collisions where multiple services overwrite
/// `setMethodCallHandler` on `'com.mokshith.jarvis/accessibility'`.
class NativeBridgeService {
  NativeBridgeService._();
  static final NativeBridgeService instance = NativeBridgeService._();

  static const MethodChannel _channel =
      MethodChannel('com.mokshith.jarvis/accessibility');

  bool _initialized = false;

  void init() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler(_dispatchCall);
    debugPrint('[NativeBridgeService] Initialized unified method call handler.');
  }

  Future<void> _dispatchCall(MethodCall call) async {
    try {
      switch (call.method) {
        case 'onAirGesture':
          await AirGestureService.instance.handleNativeCall(call);
          break;

        case 'onPowerConnected':
        case 'onPowerDisconnected':
          await ChargingTelemetryService.instance.handleNativeCall(call);
          await RoutineAutomationService.instance.evaluateEvent(
            isCharging: call.method == 'onPowerConnected',
          );
          break;

        case 'onNotificationEvent':
          if (SettingsService.instance.notificationAutomationEnabled) {
            final payload = call.arguments as Map?;
            final title = (payload?['title'] ?? '').toString();
            final body = (payload?['text'] ?? '').toString();
            final combined = '$title $body'.trim();
            if (combined.isNotEmpty) {
              await RoutineAutomationService.instance.evaluateEvent(
                notificationText: combined,
              );
            }
          }
          break;

        case 'onWifiStateChanged':
          final payload = call.arguments as Map?;
          await RoutineAutomationService.instance.evaluateEvent(
            wifiConnected: payload?['connected'] == true,
          );
          break;

        case 'onSentryMovementDetected':
          await SentryService.instance.handleNativeCall(call);
          break;

        default:
          debugPrint('[NativeBridgeService] Unhandled native call: ${call.method}');
      }
    } catch (e, stack) {
      debugPrint('[NativeBridgeService] Error routing ${call.method}: $e\n$stack');
    }
  }
}

