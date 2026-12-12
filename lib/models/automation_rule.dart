enum AutomationTriggerType {
  schedule,
  batteryLevel,
  chargingState,
  notificationKeyword,
  wifiConnected,
}

enum AutomationActionType {
  aiBriefing,
  telegramDigest,
  speakAnnouncement,
  deviceControl,
  runTaskGoal,
  toggleSentry,
}

class AutomationRule {
  const AutomationRule({
    required this.id,
    required this.name,
    required this.enabled,
    required this.triggerType,
    required this.triggerConfig,
    required this.actionType,
    required this.actionConfig,
    this.cooldownMinutes = 30,
    this.quietHoursStart,
    this.quietHoursEnd,
    this.lastTriggeredAt,
  });

  final String id;
  final String name;
  final bool enabled;
  final AutomationTriggerType triggerType;
  final Map<String, dynamic> triggerConfig;
  final AutomationActionType actionType;
  final Map<String, dynamic> actionConfig;
  final int cooldownMinutes;
  final String? quietHoursStart;
  final String? quietHoursEnd;
  final DateTime? lastTriggeredAt;

  AutomationRule copyWith({
    bool? enabled,
    DateTime? lastTriggeredAt,
  }) => AutomationRule(
        id: id,
        name: name,
        enabled: enabled ?? this.enabled,
        triggerType: triggerType,
        triggerConfig: triggerConfig,
        actionType: actionType,
        actionConfig: actionConfig,
        cooldownMinutes: cooldownMinutes,
        quietHoursStart: quietHoursStart,
        quietHoursEnd: quietHoursEnd,
        lastTriggeredAt: lastTriggeredAt ?? this.lastTriggeredAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'enabled': enabled,
        'triggerType': triggerType.name,
        'triggerConfig': triggerConfig,
        'actionType': actionType.name,
        'actionConfig': actionConfig,
        'cooldownMinutes': cooldownMinutes,
        'quietHoursStart': quietHoursStart,
        'quietHoursEnd': quietHoursEnd,
        'lastTriggeredAt': lastTriggeredAt?.toIso8601String(),
      };

  factory AutomationRule.fromJson(Map<String, dynamic> json) {
    T enumValue<T extends Enum>(List<T> values, Object? raw, T fallback) =>
        values.firstWhere((value) => value.name == raw, orElse: () => fallback);
    Map<String, dynamic> map(Object? value) => value is Map
        ? value.map((key, value) => MapEntry(key.toString(), value))
        : <String, dynamic>{};
    return AutomationRule(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Automation').toString(),
      enabled: json['enabled'] == true,
      triggerType: enumValue(
        AutomationTriggerType.values,
        json['triggerType'],
        AutomationTriggerType.schedule,
      ),
      triggerConfig: map(json['triggerConfig']),
      actionType: enumValue(
        AutomationActionType.values,
        json['actionType'],
        AutomationActionType.aiBriefing,
      ),
      actionConfig: map(json['actionConfig']),
      cooldownMinutes: (json['cooldownMinutes'] as num?)?.toInt() ?? 30,
      quietHoursStart: json['quietHoursStart']?.toString(),
      quietHoursEnd: json['quietHoursEnd']?.toString(),
      lastTriggeredAt: DateTime.tryParse(json['lastTriggeredAt']?.toString() ?? ''),
    );
  }

  bool _isQuiet(DateTime now) {
    final start = _minutes(quietHoursStart);
    final end = _minutes(quietHoursEnd);
    if (start == null || end == null || start == end) return false;
    final current = now.hour * 60 + now.minute;
    if (start < end) return current >= start && current < end;
    return current >= start || current < end;
  }

  static int? _minutes(String? value) {
    if (value == null) return null;
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null || hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      return null;
    }
    return hour * 60 + minute;
  }

  bool shouldTrigger({
    required DateTime now,
    int? batteryLevel,
    bool? isCharging,
    String? notificationText,
    bool? wifiConnected,
  }) {
    if (!enabled || _isQuiet(now)) return false;
    final last = lastTriggeredAt;
    if (last != null && now.difference(last).inMinutes < cooldownMinutes) return false;

    switch (triggerType) {
      case AutomationTriggerType.schedule:
        final hour = (triggerConfig['hour'] as num?)?.toInt();
        final minute = (triggerConfig['minute'] as num?)?.toInt() ?? 0;
        final weekdays = (triggerConfig['weekdays'] as List?)
            ?.whereType<num>()
            .map((value) => value.toInt())
            .toSet();
        return hour == now.hour &&
            minute == now.minute &&
            (weekdays == null || weekdays.isEmpty || weekdays.contains(now.weekday));
      case AutomationTriggerType.batteryLevel:
        final threshold = (triggerConfig['threshold'] as num?)?.toInt() ?? 20;
        return batteryLevel != null && batteryLevel <= threshold &&
            (triggerConfig['onlyWhenNotCharging'] != true || isCharging == false);
      case AutomationTriggerType.chargingState:
        final expected = triggerConfig['charging'] != false;
        return isCharging != null && isCharging == expected;
      case AutomationTriggerType.notificationKeyword:
        final keyword = (triggerConfig['keyword'] ?? '').toString().toLowerCase().trim();
        return keyword.isNotEmpty &&
            notificationText != null &&
            notificationText.toLowerCase().contains(keyword);
      case AutomationTriggerType.wifiConnected:
        return wifiConnected == true;
    }
  }
}
