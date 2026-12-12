import 'package:flutter/material.dart';

import '../../models/automation_rule.dart';
import '../../services/routine_automation_service.dart';
import '../../services/settings_service.dart';

class AutomationRulesScreen extends StatefulWidget {
  const AutomationRulesScreen({super.key});

  @override
  State<AutomationRulesScreen> createState() => _AutomationRulesScreenState();
}

class _AutomationRulesScreenState extends State<AutomationRulesScreen> {
  final _service = RoutineAutomationService.instance;
  bool _loading = true;
  final _name = TextEditingController();
  final _detail = TextEditingController();
  AutomationTriggerType _trigger = AutomationTriggerType.schedule;
  AutomationActionType _action = AutomationActionType.aiBriefing;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _detail.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await _service.init();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _editRule([AutomationRule? existing]) async {
    _name.text = existing?.name ?? '';
    _trigger = existing?.triggerType ?? AutomationTriggerType.schedule;
    _action = existing?.actionType ?? AutomationActionType.aiBriefing;
    _detail.text = existing == null
        ? ''
        : (existing.actionConfig['prompt'] ??
            existing.actionConfig['message'] ??
            existing.actionConfig['text'] ??
            existing.actionConfig['goal'] ??
            existing.triggerConfig['keyword'] ??
            '').toString();

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(existing == null ? 'Create automation' : 'Edit automation'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: _name, decoration: const InputDecoration(labelText: 'Rule name')),
                const SizedBox(height: 12),
                DropdownButtonFormField<AutomationTriggerType>(
                  value: _trigger,
                  decoration: const InputDecoration(labelText: 'When'),
                  items: AutomationTriggerType.values.map((value) =>
                    DropdownMenuItem(value: value, child: Text(value.name))).toList(),
                  onChanged: (value) => setDialog(() => _trigger = value ?? _trigger),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<AutomationActionType>(
                  value: _action,
                  decoration: const InputDecoration(labelText: 'Then'),
                  items: AutomationActionType.values.map((value) =>
                    DropdownMenuItem(value: value, child: Text(value.name))).toList(),
                  onChanged: (value) => setDialog(() => _action = value ?? _action),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _detail,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: _trigger == AutomationTriggerType.notificationKeyword
                        ? 'Notification keyword'
                        : 'Action details',
                    hintText: 'Describe the action or keyword',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, _name.text.trim().isNotEmpty),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;

    final detail = _detail.text.trim();
    final triggerConfig = switch (_trigger) {
      AutomationTriggerType.schedule => {'hour': 8, 'minute': 0},
      AutomationTriggerType.batteryLevel => {'threshold': 20, 'onlyWhenNotCharging': true},
      AutomationTriggerType.chargingState => {'charging': true},
      AutomationTriggerType.notificationKeyword => {'keyword': detail},
      AutomationTriggerType.wifiConnected => <String, dynamic>{},
    };
    final actionConfig = switch (_action) {
      AutomationActionType.aiBriefing => {'prompt': detail.isEmpty ? _name.text.trim() : detail},
      AutomationActionType.telegramDigest => {'message': detail.isEmpty ? _name.text.trim() : detail},
      AutomationActionType.speakAnnouncement => {'text': detail.isEmpty ? _name.text.trim() : detail},
      AutomationActionType.deviceControl => {'control': 'brightness', 'value': 0.5},
      AutomationActionType.runTaskGoal => {'goal': detail},
      AutomationActionType.toggleSentry => <String, dynamic>{},
    };
    final rule = AutomationRule(
      id: existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: _name.text.trim(),
      enabled: existing?.enabled ?? false,
      triggerType: _trigger,
      triggerConfig: triggerConfig,
      actionType: _action,
      actionConfig: actionConfig,
      cooldownMinutes: existing?.cooldownMinutes ?? 30,
      quietHoursStart: existing?.quietHoursStart ?? '22:00',
      quietHoursEnd: existing?.quietHoursEnd ?? '07:00',
      lastTriggeredAt: existing?.lastTriggeredAt,
    );
    await _service.saveRule(rule);
    if (mounted) setState(() {});
  }

  Future<void> _run(AutomationRule rule) async {
    final result = await _service.runRuleNow(rule);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result)));
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final rules = _service.rules;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Proactive Automations'),
        actions: [
          IconButton(onPressed: _loading ? null : () => _editRule(), icon: const Icon(Icons.add)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  'Create routines that respond to schedules and device events. New rules start disabled.',
                  style: TextStyle(color: Colors.grey),
                ),
                const SizedBox(height: 12),
                Card(
                  child: SwitchListTile(
                    value: SettingsService.instance.notificationAutomationEnabled,
                    title: const Text('Allow notification-triggered rules'),
                    subtitle: const Text(
                      'When enabled, notification text matching an enabled rule may be sent to your selected AI provider for a summary. Keep this off unless you want that processing.',
                    ),
                    onChanged: (value) async {
                      await SettingsService.instance.setNotificationAutomationEnabled(value);
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                for (final rule in rules)
                  Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                          value: rule.enabled,
                          title: Text(rule.name),
                          subtitle: Text('${rule.triggerType.name} → ${rule.actionType.name}'),
                          onChanged: (value) async {
                            await _service.setRuleEnabled(rule.id, value);
                            if (mounted) setState(() {});
                          },
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Row(
                            children: [
                              TextButton.icon(
                                onPressed: () => _run(rule),
                                icon: const Icon(Icons.play_arrow),
                                label: const Text('Run now'),
                              ),
                              const Spacer(),
                              IconButton(
                                tooltip: 'Edit',
                                onPressed: () => _editRule(rule),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                              IconButton(
                                tooltip: 'Delete',
                                onPressed: () async {
                                  await _service.deleteRule(rule.id);
                                  if (mounted) setState(() {});
                                },
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
