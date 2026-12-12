import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/automation_rule.dart';
import 'ai_service.dart';
import 'calendar_reminder_service.dart';
import 'jarvis_tools_service.dart';
import 'system_control_service.dart';
import 'todo_service.dart';
import 'settings_service.dart';
import 'telegram_service.dart';
import 'voice_service.dart';
import 'task_executor.dart';
import 'sentry_service.dart';
import 'user_profile_service.dart';

enum RoutineType { morning, evening }

/// Morning and evening autonomous routine engine.
class RoutineAutomationService {
  RoutineAutomationService._();
  static final RoutineAutomationService instance =
      RoutineAutomationService._();

  static const _rulesKey = 'jarvis_automation_rules_v1';
  final List<AutomationRule> _rules = [];
  bool _initialized = false;

  List<AutomationRule> get rules => List.unmodifiable(_rules);

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_rulesKey);
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _rules
            ..clear()
            ..addAll(decoded.whereType<Map>().map((item) =>
                AutomationRule.fromJson(item.map((k, v) => MapEntry('$k', v)))));
        }
      } catch (_) {
        _rules.clear();
      }
    }
    if (_rules.isEmpty) {
      _rules.addAll(_starterRules());
      await _persistRules();
    }
  }

  List<AutomationRule> _starterRules() => [
        AutomationRule(
          id: 'starter_morning_briefing',
          name: 'Morning Briefing',
          enabled: false,
          triggerType: AutomationTriggerType.schedule,
          triggerConfig: {'hour': 7, 'minute': 30},
          actionType: AutomationActionType.aiBriefing,
          actionConfig: {'prompt': 'Prepare a concise morning briefing using my tasks and calendar.', 'speak': true},
          cooldownMinutes: 1200,
          quietHoursStart: '22:00',
          quietHoursEnd: '06:30',
        ),
        AutomationRule(
          id: 'starter_low_battery',
          name: 'Low Battery Telegram Alert',
          enabled: false,
          triggerType: AutomationTriggerType.batteryLevel,
          triggerConfig: {'threshold': 20, 'onlyWhenNotCharging': true},
          actionType: AutomationActionType.telegramDigest,
          actionConfig: {'message': 'JARVIS alert: device battery is low.'},
          cooldownMinutes: 180,
          quietHoursStart: '23:00',
          quietHoursEnd: '07:00',
        ),
        AutomationRule(
          id: 'starter_vip_notification',
          name: 'VIP Notification Summary',
          enabled: false,
          triggerType: AutomationTriggerType.notificationKeyword,
          triggerConfig: {'keyword': 'vip'},
          actionType: AutomationActionType.aiBriefing,
          actionConfig: {'prompt': 'Summarize the new VIP notification without exposing unrelated notification content.'},
          cooldownMinutes: 30,
          quietHoursStart: '22:00',
          quietHoursEnd: '07:00',
        ),
      ];

  Future<void> _persistRules() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _rulesKey,
      jsonEncode(_rules.map((rule) => rule.toJson()).toList()),
    );
  }

  Future<void> saveRule(AutomationRule rule) async {
    await init();
    final index = _rules.indexWhere((item) => item.id == rule.id);
    if (index < 0) {
      _rules.add(rule);
    } else {
      _rules[index] = rule;
    }
    await _persistRules();
  }

  Future<void> deleteRule(String id) async {
    await init();
    _rules.removeWhere((rule) => rule.id == id);
    await _persistRules();
  }

  Future<void> setRuleEnabled(String id, bool enabled) async {
    await init();
    final index = _rules.indexWhere((rule) => rule.id == id);
    if (index < 0) return;
    _rules[index] = _rules[index].copyWith(enabled: enabled);
    await _persistRules();
  }

  Future<List<AutomationRule>> evaluateEvent({
    DateTime? nowOverride,
    int? batteryLevel,
    bool? isCharging,
    String? notificationText,
    bool? wifiConnected,
  }) async {
    await init();
    final now = nowOverride ?? DateTime.now();
    final triggered = _rules.where((rule) => rule.shouldTrigger(
      now: now,
      batteryLevel: batteryLevel,
      isCharging: isCharging,
      notificationText: notificationText,
      wifiConnected: wifiConnected,
    )).toList();
    for (final rule in triggered) {
      final index = _rules.indexWhere((item) => item.id == rule.id);
      if (index >= 0) {
        _rules[index] = rule.copyWith(lastTriggeredAt: now);
      }
      await runRuleNow(rule, eventContext: notificationText);
    }
    if (triggered.isNotEmpty) await _persistRules();
    return triggered;
  }

  Future<String> runRuleNow(AutomationRule rule, {String? eventContext}) async {
    final started = DateTime.now();
    var succeeded = false;
    var result = 'Automation could not be completed.';
    try {
      switch (rule.actionType) {
        case AutomationActionType.aiBriefing:
          final basePrompt = (rule.actionConfig['prompt'] ?? rule.name).toString();
          final context = eventContext?.trim() ?? '';
          final prompt = context.isEmpty
              ? basePrompt
              : '$basePrompt\\n\\nUser-enabled notification context:\\n$context';
          result = await AiService.instance.generateResponse(prompt);
          if (rule.actionConfig['speak'] == true) {
            await VoiceService.instance.speakStreaming(result);
          }
          succeeded = result.trim().isNotEmpty;
          break;
        case AutomationActionType.telegramDigest:
          final chatId = SettingsService.instance.telegramOwnerChatId;
          final message = (rule.actionConfig['message'] ?? rule.name).toString();
          if (SettingsService.instance.telegramEnabled && chatId.isNotEmpty) {
            succeeded = await TelegramService.instance.sendMessage(chatId, message);
            result = succeeded ? 'Telegram digest sent to the paired owner chat.' : 'Telegram delivery failed.';
          } else {
            result = 'Connect and pair Telegram in JARVIS Settings first.';
          }
          break;
        case AutomationActionType.speakAnnouncement:
          final text = (rule.actionConfig['text'] ?? rule.name).toString();
          await VoiceService.instance.speakStreaming(text);
          succeeded = true;
          result = 'Announcement completed.';
          break;
        case AutomationActionType.deviceControl:
          final control = (rule.actionConfig['control'] ?? '').toString();
          final value = (rule.actionConfig['value'] as num?)?.toDouble();
          if (value == null || value < 0 || value > 1) {
            result = 'Device control value must be between 0 and 1.';
          } else if (control == 'brightness') {
            await SystemControlService.instance.setBrightness(value);
            succeeded = true;
            result = 'Brightness updated.';
          } else if (control == 'volume') {
            await SystemControlService.instance.setVolume(value);
            succeeded = true;
            result = 'Volume updated.';
          } else {
            result = 'Unsupported device control.';
          }
          break;
        case AutomationActionType.runTaskGoal:
          final goal = (rule.actionConfig['goal'] ?? '').toString().trim();
          if (goal.isNotEmpty) {
            await TaskExecutor.instance.executeTask(goal);
            succeeded = true;
            result = 'Task goal submitted to the JARVIS agent.';
          } else {
            result = 'Add a task goal before running this rule.';
          }
          break;
        case AutomationActionType.toggleSentry:
          await SentryService.instance.toggleSentry();
          succeeded = true;
          result = 'SENTRY toggle requested.';
          break;
      }
    } catch (error) {
      result = 'Automation failed: $error';
    }
    await UserProfileService.instance.logFeatureUsed('automation_run');
    await TaskExecutor.instance.recordExternalEvent(
      title: 'Automation · ${rule.name}',
      succeeded: succeeded,
      detail: result,
    );
    return result;
  }

  /// Runs the comprehensive Morning Briefing Routine.
  Future<String> executeMorningRoutine({String? userCity}) async {
    // 1. Hardware: Unmute, set balanced daytime volume (60%) and brightness (75%)
    try {
      await SystemControlService.instance.setMuted(false);
      await SystemControlService.instance.setVolume(0.60);
      await SystemControlService.instance.setBrightness(0.75);
    } catch (_) {}

    // 2. Telemetry: Date, Battery, Weather
    final dt = JarvisToolsService.instance.getCurrentDateTime();
    final battery = await JarvisToolsService.instance.getBatteryStatus();
    final battLevel = battery['level'] as int;

    String weatherText = '';
    try {
      weatherText = await JarvisToolsService.instance
          .getWeather(userCity?.isNotEmpty == true ? userCity! : '');
    } catch (_) {}

    // 3. Today's Calendar & Tasks
    final calBriefing =
        CalendarReminderService.instance.getTodayBriefingSpoken();
    final todoBriefing = TodoService.instance.getPendingTasksSpoken();

    // 4. Compile articulate morning briefing
    final buffer = StringBuffer('Good morning, sir. Welcome to a brand new day. ');
    buffer.write('It is currently $dt. ');
    if (battLevel >= 0) {
      buffer.write('Your device is at $battLevel% battery. ');
    }
    if (weatherText.isNotEmpty && !weatherText.contains('Unable to retrieve')) {
      buffer.write('Outside conditions: $weatherText. ');
    }
    buffer.write('$calBriefing ');
    buffer.write('$todoBriefing ');
    buffer.write('All systems are primed and at your disposal. What shall we conquer first, sir?');

    return buffer.toString();
  }

  /// Runs the soothing Evening / Night Routine.
  Future<String> executeEveningRoutine() async {
    // 1. Hardware: Dim display to 15%, lower audio to 20%, silence notifications
    try {
      await SystemControlService.instance.setBrightness(0.15);
      await SystemControlService.instance.setVolume(0.20);
      await JarvisToolsService.instance.setTorch(false);
    } catch (_) {}

    // 2. Review today's accomplishments
    final completedTodos = TodoService.instance.completedItems.length;

    final buffer = StringBuffer('Good evening, sir. Commencing Night Protocol. ');
    buffer.write('I have dimmed your display, silenced high-volume notifications, and prepared your device for sleep. ');
    if (completedTodos > 0) {
      buffer.write('You completed $completedTodos ${completedTodos == 1 ? 'task' : 'tasks'} today — an excellent effort. ');
    }
    buffer.write('Rest well, sir. I will remain on quiet standby watching over your systems until dawn.');

    return buffer.toString();
  }
}

