import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/ai_service.dart';
import '../../services/task_executor.dart';
import '../../services/todo_service.dart';
import 'automation_rules_screen.dart';
import 'memory_explorer_screen.dart';

class ProductivityHubScreen extends StatefulWidget {
  const ProductivityHubScreen({super.key});
  @override
  State<ProductivityHubScreen> createState() => _ProductivityHubScreenState();
}

class _ProductivityHubScreenState extends State<ProductivityHubScreen> with SingleTickerProviderStateMixin {
  static const _key = 'jarvis_prompt_automations_v1';
  late final TabController _tabs;
  final _goal = TextEditingController();
  final _quickTask = TextEditingController();
  final _name = TextEditingController();
  final _prompt = TextEditingController();
  final _todos = TodoService.instance;
  final _executor = TaskExecutor.instance;
  List<Map<String, dynamic>> _automations = [];
  bool _planning = false;
  bool _running = false;
  String _filter = 'Pending';

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _todos.addListener(_refresh);
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _goal.dispose();
    _quickTask.dispose();
    _name.dispose();
    _prompt.dispose();
    _todos.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() { if (mounted) setState(() {}); }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        final value = jsonDecode(raw);
        if (value is List) {
          _automations = value.whereType<Map>().map((e) => e.map((k, v) => MapEntry(k.toString(), v))).toList();
        }
      } catch (_) { _automations = []; }
    }
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_automations));
    if (mounted) setState(() {});
  }

  Future<void> _addQuickTask() async {
    final value = _quickTask.text.trim();
    if (value.isEmpty) return;
    await _todos.addTask(value);
    _quickTask.clear();
  }

  Future<void> _planGoal() async {
    final goal = _goal.text.trim();
    if (goal.isEmpty || _planning) return;
    setState(() => _planning = true);
    try {
      final raw = await AiService.instance.chat(message:
        'Break this goal into 3 to 8 concrete actionable tasks. Return ONLY a JSON array of objects with title and priority (high, medium, low). Goal: ' + goal);
      final values = AiService.instance.parseLenientJsonArray(raw);
      final tasks = values.whereType<Map>().map((e) {
        return <String, String>{
          'title': (e['title'] ?? '').toString().trim(),
          'priority': (e['priority'] ?? 'medium').toString().toLowerCase(),
        };
      }).where((e) => e['title']!.isNotEmpty).toList();
      if (tasks.isEmpty) throw StateError('The AI did not return a usable task list.');
      if (!mounted) return;
      final selected = List<bool>.filled(tasks.length, true);
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
          title: const Text('Review AI task plan'),
          content: SizedBox(width: double.maxFinite, child: ListView(
            shrinkWrap: true,
            children: List.generate(tasks.length, (i) => CheckboxListTile(
              value: selected[i],
              title: Text(tasks[i]['title']!),
              subtitle: Text('Priority: ' + tasks[i]['priority']!),
              onChanged: (v) => setDialog(() => selected[i] = v ?? false),
            )),
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Add selected')),
          ],
        )),
      );
      if (accepted == true) {
        for (var i = 0; i < tasks.length; i++) {
          if (!selected[i]) continue;
          final p = tasks[i]['priority'];
          final priority = p == 'high' ? TodoPriority.high : p == 'low' ? TodoPriority.low : TodoPriority.medium;
          await _todos.addTask(tasks[i]['title']!, priority: priority);
        }
        _goal.clear();
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Task planning failed: ' + error.toString())));
    } finally {
      if (mounted) setState(() => _planning = false);
    }
  }

  Future<void> _edit([Map<String, dynamic>? item]) async {
    _name.text = item == null ? '' : (item['name'] ?? '').toString();
    _prompt.text = item == null ? '' : (item['prompt'] ?? '').toString();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(item == null ? 'New prompt automation' : 'Edit automation'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
        TextField(controller: _prompt, minLines: 3, maxLines: 6, decoration: const InputDecoration(labelText: 'Instruction prompt')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, _name.text.trim().isNotEmpty && _prompt.text.trim().isNotEmpty), child: const Text('Save')),
      ],
    ));
    if (ok != true) return;
    if (item == null) {
      _automations.add({'id': DateTime.now().microsecondsSinceEpoch.toString(), 'name': _name.text.trim(), 'prompt': _prompt.text.trim(), 'enabled': true, 'runs': 0});
    } else {
      item['name'] = _name.text.trim();
      item['prompt'] = _prompt.text.trim();
    }
    await _save();
  }

  Future<void> _run(Map<String, dynamic> item) async {
    if (_executor.isBusy || item['enabled'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enable the automation and ensure JARVIS is idle.')));
      return;
    }
    setState(() => _running = true);
    try {
      await _executor.executeTask((item['prompt'] ?? '').toString());
      item['runs'] = ((item['runs'] as num?)?.toInt() ?? 0) + 1;
      item['lastRun'] = DateTime.now().toIso8601String();
      await _save();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = _todos.pendingItems.length;
    final completed = _todos.completedItems.length;
    final visible = _todos.items.where((e) => _filter == 'All' || (_filter == 'Pending' ? !e.isDone : e.isDone)).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Productivity Hub'),
        actions: [
          IconButton(
            tooltip: 'Second-Brain Memory',
            icon: const Icon(Icons.psychology_alt_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const MemoryExplorerScreen(),
            )),
          ),
          IconButton(
            tooltip: 'Proactive Automation Rules',
            icon: const Icon(Icons.rule_folder_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const AutomationRulesScreen(),
            )),
          ),
        ],
        bottom: TabBar(controller: _tabs, tabs: const [
          Tab(icon: Icon(Icons.checklist), text: 'AI Tasks'),
          Tab(icon: Icon(Icons.auto_awesome), text: 'Automations'),
        ]),
      ),
      body: TabBarView(controller: _tabs, children: [
        ListView(padding: const EdgeInsets.all(16), children: [
          Row(children: [
            Expanded(child: Card(child: ListTile(title: Text(pending.toString(), style: const TextStyle(fontSize: 24)), subtitle: const Text('Pending')))),
            Expanded(child: Card(child: ListTile(title: Text(completed.toString(), style: const TextStyle(fontSize: 24)), subtitle: const Text('Completed')))),
          ]),
          TextField(controller: _goal, minLines: 1, maxLines: 3, decoration: const InputDecoration(labelText: 'Describe a goal for JARVIS', border: OutlineInputBorder())),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: _planning ? null : _planGoal, icon: _planning ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.account_tree), label: const Text('Create AI task plan')),
          const Divider(height: 28),
          Row(children: [
            Expanded(child: TextField(controller: _quickTask, onSubmitted: (_) => _addQuickTask(), decoration: const InputDecoration(labelText: 'Quick task', border: OutlineInputBorder()))),
            IconButton.filled(onPressed: _addQuickTask, icon: const Icon(Icons.add)),
          ]),
          const SizedBox(height: 12),
          SegmentedButton<String>(segments: const [
            ButtonSegment(value: 'Pending', label: Text('Pending')),
            ButtonSegment(value: 'Completed', label: Text('Done')),
            ButtonSegment(value: 'All', label: Text('All')),
          ], selected: {_filter}, onSelectionChanged: (v) => setState(() => _filter = v.first)),
          if (visible.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No tasks in this view.'))),
          ...visible.map((item) => Card(child: ListTile(
            leading: Checkbox(value: item.isDone, onChanged: (_) => _todos.toggleDone(item.id)),
            title: Text(item.title, style: TextStyle(decoration: item.isDone ? TextDecoration.lineThrough : null)),
            subtitle: Text('Priority: ' + item.priority.name.toUpperCase()),
            trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _todos.deleteTask(item.id)),
          ))),
          if (completed > 0) TextButton.icon(onPressed: _todos.clearCompleted, icon: const Icon(Icons.cleaning_services), label: const Text('Clear completed')),
        ]),
        ListView(padding: const EdgeInsets.all(16), children: [
          const Text('Reusable prompt workflows', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          const Text('These saved prompts run through the same JARVIS Android agent. They run only when you tap Run now; no hidden background schedules.'),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('Create automation')),
          if (_automations.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No automations saved.'))),
          ..._automations.map((item) => Card(child: Column(children: [
            SwitchListTile(value: item['enabled'] == true, title: Text((item['name'] ?? 'Untitled').toString()), subtitle: Text((item['runs'] ?? 0).toString() + ' runs'), onChanged: (v) async { item['enabled'] = v; await _save(); }),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Align(alignment: Alignment.centerLeft, child: Text((item['prompt'] ?? '').toString()))),
            ButtonBar(children: [
              TextButton(onPressed: () => _edit(item), child: const Text('Edit')),
              TextButton(onPressed: _running || item['enabled'] != true ? null : () => _run(item), child: const Text('Run now')),
              IconButton(onPressed: () async { _automations.remove(item); await _save(); }, icon: const Icon(Icons.delete_outline)),
            ]),
          ]))),
        ]),
      ]),
    );
  }
}
