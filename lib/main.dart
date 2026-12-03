import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

import 'app.dart';
import 'overlay/overlay_app.dart';
import 'services/calendar_reminder_service.dart';
import 'services/connector_hub_service.dart';
import 'services/conversational_memory_service.dart';
import 'services/permission_manager_service.dart';
import 'services/phone_storage_service.dart';
import 'services/skill_memory_service.dart';
import 'services/todo_service.dart';
import 'services/voice_service.dart';
import 'services/workflow_service.dart';
import 'services/local_worker_service.dart';
import 'services/hermes_evolution_service.dart';
import 'services/jarvis_service.dart';
import 'services/native_bridge_service.dart';
import 'services/screen_automation_service.dart';
import 'services/sentry_service.dart';
import 'services/settings_service.dart';
import 'services/task_executor.dart';
import 'services/telegram_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  NativeBridgeService.instance.init();

  final settings = SettingsService.instance;
  await settings.init();

  final executor = TaskExecutor.instance;
  await executor.init();

  await HermesEvolutionService.instance.init();
  await CalendarReminderService.instance.init();
  await TodoService.instance.init();

  if (settings.jarvisAlwaysOn) {
    JarvisService.instance.ensureAlwaysOnRunning();
  }

  _wireTelegram(executor, settings);
  _wireOverlayCommands(executor);

  runApp(const JarvisProApp());
}

/// Telegram is a remote control surface for the same JARVIS PRO runtime.
/// Keep this menu aligned with the capabilities exposed by the Android app.
Map<String, dynamic> _tgKeyboard(List<List<List<String>>> rows) => {
  'inline_keyboard': rows
      .map((row) => row
          .map((button) => {
                'text': button[0],
                'callback_data': button[1],
              })
          .toList())
      .toList(),
};

Future<void> _telegramShowMenu(String chatId, String section) async {
  final telegram = TelegramService.instance;
  final executor = TaskExecutor.instance;
  final settings = SettingsService.instance;
  String title;
  List<List<List<String>>> rows = [];

  switch (section) {
    case 'home':
      title = 'JARVIS PRO CONTROL CENTER\nSelect a subsystem. Telegram controls the same Android agent runtime.';
      rows = [
        [['📊 Dashboard', 'menu:dashboard'], ['🤖 Agent & Chat', 'menu:agent']],
        [['📱 Device & Screen', 'menu:device'], ['🎙 Voice', 'menu:voice']],
        [['🧠 Memory & Skills', 'menu:memory'], ['📅 Tasks & Calendar', 'menu:tasks']],
        [['⚙️ Workflows', 'menu:workflows'], ['🔌 Connectors', 'menu:connectors']],
        [['🛠 App Settings', 'menu:settings'], ['🔐 Permissions', 'menu:permissions']],
        [['📜 Task History', 'menu:history'], ['🔎 Research & Tools', 'menu:tools']],
        [['📨 Productivity', 'menu:productivity'], ['🏠 Smart Home', 'menu:smarthome']],
        [['🛡 Security & Sensors', 'menu:security'], ['🎬 Media & Creation', 'menu:media']],
        [['🧩 Local Worker', 'menu:worker'], ['🧭 More Agent Modules', 'menu:more']],
        [['🔔 Proactive Assistant', 'menu:proactive'], ['❔ Help', 'menu:help']],
      ];
      break;
    case 'dashboard':
      final serviceOn = await ScreenAutomationService.instance.isServiceEnabled();
      title = '📊 JARVIS DASHBOARD\n'
          'Agent: ${executor.isBusy ? (executor.isPaused ? 'PAUSED' : 'RUNNING') : 'IDLE'}\n'
          'Current task: ${executor.currentGoal ?? 'None'}\n'
          'Step: ${executor.step}\n'
          'JARVIS phase: ${JarvisService.instance.phase.name}\n'
          'Screen automation: ${serviceOn ? 'Enabled' : 'Disabled'}\n'
          'Telegram: ${telegram.connectionState}\n'
          'AI mode: ${settings.appMode.name}';
      rows = [
        [['🔄 Refresh', 'menu:dashboard'], ['📸 Screenshot', 'run:screenshot']],
        [['⏸ Pause', 'task:pause'], ['▶️ Resume', 'task:resume'], ['⏹ Cancel', 'task:cancel']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'agent':
      title = '🤖 AGENT & CHAT\n'
          'The Telegram bridge uses the same JARVIS command router and agent executor as the Android app.\n'
          'Send a natural-language request to run a supported JARVIS capability.\n\n'
          'Current mode: ${settings.appMode.name}\n'
          'Agent: screen-aware task execution\n'
          'Chat: conversational answers\n'
          'JARVIS: intent routing, tools and workflows';
      rows = [
        [['Agent mode', 'mode:agent'], ['Chat mode', 'mode:chat'], ['JARVIS mode', 'mode:jarvis']],
        [['Start task', 'prompt:task'], ['Ask JARVIS', 'prompt:chat']],
        [['Pause', 'task:pause'], ['Resume', 'task:resume'], ['Cancel', 'task:cancel']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'device':
      title = '📱 DEVICE & SCREEN\n'
          'Supported remote operations depend on Android permissions and current device state. Screen capture is user-permission-gated.';
      rows = [
        [['Screenshot', 'run:screenshot'], ['Read screen', 'run:read_screen']],
        [['Battery & diagnostics', 'run:diagnostics'], ['Installed apps', 'run:installed_apps']],
        [['App usage', 'run:app_usage'], ['Network audit', 'run:network_audit']],
        [['Volume up', 'run:volume_up'], ['Volume down', 'run:volume_down']],
        [['Torch on', 'run:torch_on'], ['Torch off', 'run:torch_off']],
        [['Open app…', 'prompt:open_app'], ['Device task…', 'prompt:task']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'voice':
      title = '🎙 VOICE & SPEECH\n'
          'Microphone capture and listening start/stop controls are device-only. Telegram can show status and configure voice output.\n'
          'Voice profile: ${settings.jarvisVoice}\n'
          'Neural voice: ${settings.useNeuralVoice ? 'Enabled' : 'Disabled'}\n'
          'Voice feedback: ${settings.voiceFeedback ? 'Enabled' : 'Disabled'}\n'
          'Always-on: ${settings.jarvisAlwaysOn ? 'Enabled' : 'Disabled'}';
      rows = [
        [['Voice status', 'run:voice_status']],
        [['Paul', 'voice:paul'], ['Friday', 'voice:friday'], ['Stark', 'voice:stark']],
        [['Kip', 'voice:kip'], ['Cortana', 'voice:cortana']],
        [['Toggle voice feedback', 'toggle:voice_feedback'], ['Toggle neural voice', 'toggle:neural_voice']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'memory':
      final memory = ConversationalMemoryService.instance;
      final facts = memory.facts;
      final skills = await SkillMemoryService.instance.all();
      final factText = facts.isEmpty
          ? 'No saved memory facts.'
          : facts.take(12).map((f) => '• [${f.category}] ${f.fact}').join('\n');
      final skillText = skills.isEmpty
          ? 'No learned skills.'
          : skills.take(10).map((v) => '• ${v.goal} — ${v.successCount} successful replay(s)').join('\n');
      title = '🧠 MEMORY & SKILLS\n'
          'Saved facts: ${facts.length}\n$factText\n\n'
          'Learned skills: ${skills.length}\n$skillText';
      rows = [
        [['Search memory…', 'prompt:memory_search'], ['Add memory…', 'prompt:memory_add']],
        [['List skills', 'run:list_skills'], ['Replay a skill…', 'prompt:skill_replay']],
        [['🗑 Clear memory', 'confirm:clear_memory']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'tasks':
      final todos = TodoService.instance;
      final calendar = CalendarReminderService.instance;
      final pending = todos.pendingItems;
      final upcoming = calendar.items.where((e) => !e.isCompleted).take(8).toList();
      title = '📅 TASKS & CALENDAR\n'
          'Pending to-dos: ${pending.length}\n'
          '${pending.isEmpty ? 'No pending tasks.' : pending.take(12).map((t) => '• ${t.title} (${t.priority.name})').join('\n')}\n\n'
          'Calendar / reminders:\n'
          '${upcoming.isEmpty ? 'No upcoming items.' : upcoming.map((e) => '• ${e.title} — ${e.dateTime}').join('\n')}';
      rows = [
        [['Add task…', 'prompt:add_todo'], ['Add reminder…', 'prompt:add_reminder']],
        [['Refresh tasks', 'menu:tasks'], ['Morning briefing', 'run:morning_briefing']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'workflows':
      final workflows = WorkflowService.instance.workflows;
      title = '⚙️ WORKFLOWS & AUTOMATION\n'
          'Hermes workflows: ${settings.jarvisWorkflowsEnabled ? 'Enabled' : 'Disabled'}\n'
          '${workflows.isEmpty ? 'No saved workflows.' : workflows.map((w) => '• ${w.name}: ${w.description}').join('\n')}\n\n'
          'Macro recorder: ${settings.macroRecorderEnabled ? 'Enabled' : 'Disabled'}';
      rows = [
        [['Study mode', 'run:study_mode'], ['Work mode', 'run:work_mode']],
        [['Cinema mode', 'run:cinema_mode'], ['Night mode', 'run:night_mode']],
        [['Morning routine', 'run:morning_briefing'], ['Evening routine', 'run:evening_routine']],
        [['Toggle workflows', 'toggle:workflows'], ['Self-evolve', 'run:self_evolve']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'connectors':
      final services = ConnectorHubService.services;
      final lines = <String>[];
      for (final service in services) {
        final configured = await ConnectorHubService.instance.getBridgeUrl(service);
        final healthy = configured == null ? false : await ConnectorHubService.instance.checkHealth(service);
        lines.add('• $service: ${configured == null ? 'Not configured' : (healthy ? 'Online' : 'Configured / offline')}');
      }
      title = '🔌 CONNECTORS\n${lines.join('\n')}\n\nConnector secrets and bridge URLs are not exposed in Telegram messages.';
      rows = [
        [['Refresh health', 'menu:connectors']],
        [['Open connector setup in app', 'prompt:connectors']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'settings':
      title = '🛠 JARVIS APP SETTINGS\n'
          'Provider: ${settings.provider}\n'
          'Model: ${settings.model}\n'
          'Mode: ${settings.appMode.name}\n'
          'Max agent steps: ${settings.maxSteps}\n'
          'Step delay: ${settings.stepDelayMs} ms\n'
          'Max tokens: ${settings.maxTokens}\n'
          'Temperature: ${settings.temperature}\n'
          'System prompt: ${settings.useSystemPrompt ? 'Enabled' : 'Disabled'}\n'
          'Skill memory: ${settings.skillsEnabled ? 'Enabled' : 'Disabled'}\n'
          'Workflows: ${settings.jarvisWorkflowsEnabled ? 'Enabled' : 'Disabled'}\n'
          'Local-first privacy: ${settings.localFirstPrivacyMode ? 'Enabled' : 'Disabled'}\n'
          'Risk confirmations: ${settings.confirmRiskyActions ? 'Enabled' : 'Disabled'}\n'
          'Macro recorder: ${settings.macroRecorderEnabled ? 'Enabled' : 'Disabled'}\n'
          'Auto speak: ${settings.jarvisAutoSpeakEnabled ? 'Enabled' : 'Disabled'}\n'
          'JARVIS Eye: ${settings.jarvisEyeEnabled ? 'Enabled' : 'Disabled'}\n'
          'AI keys and connector tokens are never displayed here.';
      rows = [
        [['Toggle skill memory', 'toggle:skills'], ['Toggle workflows', 'toggle:workflows']],
        [['Enable local privacy', 'toggle:privacy'], ['Enable risk confirmations', 'toggle:risk']],
        [['Toggle macro recorder', 'toggle:macro'], ['Toggle auto speak', 'toggle:auto_speak']],
        [['AI provider', 'menu:providers'], ['Voice settings', 'menu:voice']],
        [['Max steps 10', 'steps:10'], ['Max steps 20', 'steps:20'], ['Max steps 30', 'steps:30']],
        [['Tokens 1024', 'tokens:1024'], ['Tokens 2048', 'tokens:2048'], ['Tokens 4096', 'tokens:4096']],
        [['Temp 0.2', 'temp:0.2'], ['Temp 0.7', 'temp:0.7'], ['Temp 1.0', 'temp:1.0']],
        [['Set model name…', 'prompt:set_model'], ['Toggle system prompt', 'toggle:system_prompt']],
        [['Delay 500 ms', 'delay:500'], ['Delay 1200 ms', 'delay:1200'], ['Delay 2000 ms', 'delay:2000']],
        [['Connector settings', 'menu:connectors']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'providers':
      title = '🧠 AI PROVIDER CONFIGURATION\n'
          'Current provider: ${settings.provider}\nModel: ${settings.model}\n'
          'Select a provider preset. API keys are never shown or transmitted back to Telegram. Add missing credentials inside the Android app first.';
      rows = [
        [['JARVIS Local', 'provider:jarvis_local'], ['Ollama local', 'provider:ollama']],
        [['Gemini', 'provider:gemini'], ['Groq', 'provider:groq']],
        [['NVIDIA NIM', 'provider:nvidia'], ['DeepSeek', 'provider:deepseek']],
        [['OpenAI', 'provider:openai'], ['OpenRouter', 'provider:openrouter']],
        [['Custom provider', 'prompt:custom_provider']],
        [['Back to settings', 'menu:settings']],
      ];
      break;
    case 'permissions':
      final permissions = PermissionManagerService.instance;
      await permissions.refresh();
      title = '🔐 PERMISSIONS & DEVICE ACCESS\n'
          '${permissions.grantedCount}/${permissions.totalCount} permissions granted.\n'
          '${permissions.permissions.map((p) => '• ${p.title}: ${p.isGranted ? 'Granted' : 'Not granted'}').join('\n')}\n\n'
          'Android permission prompts and special-access switches must be completed on the device. Telegram cannot grant them silently.';
      rows = [
        [['Refresh permissions', 'menu:permissions']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'history':
      final history = executor.historyEntries;
      title = '📜 TASK HISTORY\n'
          '${history.isEmpty ? 'No task history yet.' : history.take(10).map((e) => '• ${e.goal}\n  ${e.status.name} · ${e.steps} steps · ${e.startedAt}').join('\n')}';
      rows = [
        [['Refresh history', 'menu:history'], ['Clear history', 'confirm:clear_history']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'tools':
      title = '🔎 RESEARCH & TOOLS\n'
          'Web research, news, weather, translation, sports, finance and vision utilities available through JARVIS tools.';
      rows = [
        [['Web search…', 'prompt:web_search'], ['Latest news…', 'prompt:news']],
        [['Weather…', 'prompt:weather'], ['Translate…', 'prompt:translate']],
        [['Sports update…', 'prompt:sports'], ['Market quote…', 'prompt:finance']],
        [['Solve from camera/screen', 'prompt:optical_solver'], ['Summarize screen', 'run:read_screen']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'productivity':
      title = '📨 PRODUCTIVITY & COMMUNICATION\n'
          'Notes, reminders, calendar, inbox, email triage, message drafting, form assistance and multi-task planning.';
      rows = [
        [['Notes…', 'prompt:notes'], ['Search notes…', 'prompt:notes_search']],
        [['Add to-do…', 'prompt:add_todo'], ['Add reminder…', 'prompt:add_reminder']],
        [['Email triage…', 'prompt:email_triage'], ['Draft message…', 'prompt:draft_message']],
        [['Inbox summary', 'run:inbox_summary'], ['Plan multiple tasks…', 'prompt:brain_dump']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'smarthome':
      title = '🏠 SMART HOME\n'
          'Home Assistant connection status and device controls. Only configured, reachable local services can be controlled.';
      rows = [
        [['Refresh smart devices', 'run:smart_home_status']],
        [['Turn lights on', 'run:smart_home_on'], ['Turn lights off', 'run:smart_home_off']],
        [['Toggle device…', 'prompt:smart_home_device'], ['Run a scene…', 'prompt:smart_home_scene']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'security':
      title = '🛡 SECURITY & SENSORS\n'
          'Security alerts, network audit, Sentry, device diagnostics, sound radar and airspace awareness. Sensor features require local permissions and visible activation.';
      rows = [
        [['Network audit', 'run:network_audit'], ['Security status', 'run:security_status']],
        [['Arm Sentry', 'run:sentry_arm'], ['Disarm Sentry', 'run:sentry_disarm']],
        [['Sound radar (device-only)', 'run:sound_radar'], ['Airspace radar status', 'run:airspace_radar']],
        [['Permission audit', 'menu:permissions']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'media':
      title = '🎬 MEDIA & CREATION\n'
          'Local worker capabilities for image generation, storyboard/video jobs, media editing and creative tasks. Availability depends on a configured local worker.';
      rows = [
        [['Worker status', 'menu:worker']],
        [['Generate image…', 'prompt:generate_image'], ['Storyboard video…', 'prompt:storyboard']],
        [['Edit video…', 'prompt:edit_video'], ['Find media…', 'prompt:media_search']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'worker':
      String workerStatus;
      try {
        final health = await LocalWorkerService.instance.health();
        workerStatus = 'Online\n${health.entries.map((e) => '${e.key}: ${e.value}').take(8).join('\n')}';
      } catch (error) {
        workerStatus = 'Unavailable: $error';
      }
      title = '🧩 LOCAL WORKER\n$workerStatus\n\nThe local worker must be configured and reachable from the Android app. No cloud worker is assumed.';
      rows = [
        [['Browse…', 'prompt:worker_browse'], ['Generate image…', 'prompt:generate_image']],
        [['Storyboard video…', 'prompt:storyboard'], ['Edit video…', 'prompt:edit_video']],
        [['Refresh status', 'menu:worker'], ['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'more':
      title = '🧭 ADDITIONAL JARVIS MODULES\n'
          'Additional app services and tools exposed through the shared JARVIS command router. Device-only interfaces still open on the Android device.';
      rows = [
        [['Air gestures', 'run:air_gestures'], ['Charging telemetry', 'run:charging']],
        [['Commute & traffic', 'run:commute'], ['Airspace radar', 'run:airspace']],
        [['Floating copilot', 'run:copilot'], ['Code Black console', 'run:code_black']],
        [['Polyglot translator', 'run:polyglot'], ['Form filling', 'run:form_fill']],
        [['Identify music', 'run:identify_music'], ['Scan ambient sound', 'run:ambient_scan']],
        [['Phone storage', 'run:storage'], ['Multi-task planner', 'prompt:brain_dump']],
        [['JARVIS Eye status', 'run:vision_status'], ['Recovery diagnostics', 'run:recovery']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'proactive':
      title = '🔔 PROACTIVE ASSISTANT SETTINGS\n'
          'Auto-speak: ${settings.jarvisAutoSpeakEnabled ? 'Enabled' : 'Disabled'}\n'
          'Morning briefing: ${settings.proactiveMorningBriefingPrompt ? 'Enabled' : 'Disabled'}\n'
          'Night prompt: ${settings.proactiveNightModePrompt ? 'Enabled' : 'Disabled'}\n'
          'Study prompt: ${settings.proactiveStudyPrompt ? 'Enabled' : 'Disabled'}\n'
          'Task review: ${settings.proactiveTaskReminderPrompt ? 'Enabled' : 'Disabled'}\n'
          'Meeting reminders: ${settings.proactiveMeetingReminders ? 'Enabled' : 'Disabled'}\n'
          'Low-battery alert: ${settings.proactiveBatteryAlert ? 'Enabled' : 'Disabled'}\n'
          'Microphone capture and voice listening are never started by these Telegram controls.';
      rows = [
        [['Toggle morning', 'toggle:proactive_morning'], ['Toggle night', 'toggle:proactive_night']],
        [['Toggle study', 'toggle:proactive_study'], ['Toggle task review', 'toggle:proactive_tasks']],
        [['Toggle meeting reminders', 'toggle:proactive_meetings'], ['Toggle battery alert', 'toggle:proactive_battery']],
        [['🏠 Main menu', 'menu:home']],
      ];
      break;
    case 'help':
      title = '❔ JARVIS TELEGRAM HELP\n'
          '/menu — feature control center\n/status — live status\n/screenshot — current screen\n/pause, /resume, /cancel — agent controls\n/model MODEL_NAME — set active model\n'
          'Send a natural-language request to use JARVIS capabilities. Use the menus for feature-specific controls.\n'
          'Telegram controls the Android app runtime; it is not an independent cloud agent.';
      rows = [[['🏠 Main menu', 'menu:home']]];
      break;
    default:
      title = 'JARVIS PRO CONTROL CENTER';
      rows = [[['🏠 Main menu', 'menu:home']]];
  }

  await telegram.sendMessage(chatId, title, replyMarkup: _tgKeyboard(rows));
}

Future<void> _telegramRunCommand(String chatId, String command) async {
  final telegram = TelegramService.instance;
  final executor = TaskExecutor.instance;
  if (executor.isBusy && command.toLowerCase() != 'cancel') {
    await telegram.sendMessage(chatId, 'Agent is busy with "${executor.currentGoal}". Use Pause, Resume or Cancel from the Dashboard.');
    return;
  }
  await telegram.sendMessage(chatId, '⏳ JARVIS is processing: $command');
  final previousId = executor.historyEntries.isEmpty ? null : executor.historyEntries.first.id;
  final result = await JarvisService.instance.processRemoteCommand(command, telegramChatId: chatId);
  final approvalToken =
      JarvisService.instance.pendingRemoteActionApprovalTokenFor(chatId);
  if (approvalToken != null) {
    await telegram.sendMessage(
      chatId,
      '$result\n\nThis action requires your explicit approval. This request expires in two minutes.',
      replyMarkup: _tgKeyboard([
        [
          ['✅ Approve this exact action', 'approve:$approvalToken'],
          ['❌ Reject', 'reject:$approvalToken'],
        ],
      ]),
    );
    return;
  }
  final currentId = executor.historyEntries.isEmpty ? null : executor.historyEntries.first.id;
  await telegram.sendMessage(chatId, result);
  if (currentId != previousId) {
    final shot = await ScreenAutomationService.instance.takeScreenshotBase64();
    if (shot != null) await telegram.sendScreenshot(chatId, shot, caption: 'JARVIS final device state');
  }
}

Future<void> _telegramApprovePendingAction(
  String chatId,
  String approvalToken,
) async {
  final telegram = TelegramService.instance;
  final result = await JarvisService.instance.approvePendingRemoteAction(
    chatId,
    approvalToken,
  );
  await telegram.sendMessage(chatId, result);
  if (result.startsWith('The approval request is missing')) return;
  final shot = await ScreenAutomationService.instance.takeScreenshotBase64();
  if (shot != null) await telegram.sendScreenshot(chatId, shot, caption: 'Approved action result');
}

void _wireTelegram(TaskExecutor executor, SettingsService settings) {
  final telegram = TelegramService.instance;

  telegram.onCommand = (chatId, text) async {
    final lower = text.toLowerCase().trim();
    if (lower == '/start' || lower == '/help' || lower == '/menu') {
      await _telegramShowMenu(chatId, 'home');
      return;
    }
    if (lower == '/status' || lower == '/dashboard') {
      await _telegramShowMenu(chatId, 'dashboard');
      return;
    }
    if (lower == '/screenshot') {
      final shot = await ScreenAutomationService.instance.takeScreenshotBase64();
      if (shot == null) {
        await telegram.sendMessage(chatId, 'Screenshot unavailable. Check that the required Android permission/service is enabled.');
      } else {
        await telegram.sendScreenshot(chatId, shot);
      }
      return;
    }
    if (lower.startsWith('/model ')) {
      final model = text.substring(7).trim();
      if (model.isEmpty || model.length > 128 || model.contains('\n')) {
        await telegram.sendMessage(chatId, 'Usage: /model MODEL_NAME (maximum 128 characters).');
      } else {
        await settings.setModel(model);
        await telegram.sendMessage(chatId, 'Active model name updated to: $model');
      }
      return;
    }
    if (lower == '/pause') { executor.pause(); await telegram.sendMessage(chatId, '⏸ Agent paused.'); return; }
    if (lower == '/resume') { executor.resume(); await telegram.sendMessage(chatId, '▶ Agent resumed.'); return; }
    if (lower == '/cancel' || lower == '/stop') {
      if (executor.isBusy) { executor.cancel(); await telegram.sendMessage(chatId, '⏹ Cancellation requested.'); }
      else { await telegram.sendMessage(chatId, 'No active agent task.'); }
      return;
    }
    if (lower.startsWith('/')) {
      await telegram.sendMessage(chatId, 'Unknown command. Use /menu to open the JARVIS control center.');
      return;
    }
    unawaited(_telegramRunCommand(chatId, text));
  };

  telegram.onCallback = (chatId, data, callbackId) async {
    await telegram.answerCallbackQuery(callbackId);
    if (data.startsWith('menu:')) {
      await _telegramShowMenu(chatId, data.substring(5));
      return;
    }
    if (data.startsWith('provider:')) {
      final provider = data.substring(9);
      if (!SettingsService.providers.containsKey(provider)) {
        await telegram.sendMessage(chatId, 'Unknown AI provider preset.');
        return;
      }
      if (!['jarvis_local', 'ollama'].contains(provider) && settings.apiKey.trim().isEmpty) {
        await telegram.sendMessage(chatId, 'Add the API key for this provider inside JARVIS → Settings → AI Intelligence Engine first. The key is not collected through Telegram.');
        return;
      }
      await settings.setProvider(provider);
      await telegram.sendMessage(chatId, 'AI provider changed to $provider. The model preset was updated.');
      await _telegramShowMenu(chatId, 'settings');
      return;
    }
    if (data.startsWith('tokens:')) {
      final value = int.tryParse(data.substring(7));
      if (value == null || value < 128 || value > 16384) return;
      await settings.setMaxTokens(value);
      await telegram.sendMessage(chatId, 'Maximum AI tokens set to $value.');
      await _telegramShowMenu(chatId, 'settings');
      return;
    }
    if (data.startsWith('temp:')) {
      final value = double.tryParse(data.substring(5));
      if (value == null || value < 0 || value > 2) return;
      await settings.setTemperature(value);
      await telegram.sendMessage(chatId, 'AI temperature set to $value.');
      await _telegramShowMenu(chatId, 'settings');
      return;
    }
    if (data.startsWith('steps:')) {
      final value = int.tryParse(data.substring(6));
      if (value == null || value < 3 || value > 40) return;
      await settings.setMaxSteps(value);
      await telegram.sendMessage(chatId, 'Agent maximum steps set to $value.');
      await _telegramShowMenu(chatId, 'settings');
      return;
    }
    if (data.startsWith('delay:')) {
      final value = int.tryParse(data.substring(6));
      if (value == null || value < 200 || value > 10000) return;
      await settings.setStepDelayMs(value);
      await telegram.sendMessage(chatId, 'Agent step delay set to $value ms.');
      await _telegramShowMenu(chatId, 'settings');
      return;
    }
    if (data.startsWith('voice:')) {
      final profile = data.substring(6);
      if (!['paul', 'friday', 'stark', 'kip', 'cortana'].contains(profile)) return;
      await settings.setJarvisVoice(profile);
      await VoiceService.instance.reconfigureVoice(profile);
      await telegram.sendMessage(chatId, 'Voice profile changed to $profile.');
      await _telegramShowMenu(chatId, 'voice');
      return;
    }
    if (data.startsWith('mode:')) {
      final mode = AppMode.values.firstWhere((m) => m.name == data.substring(5), orElse: () => AppMode.agent);
      await settings.setAppMode(mode);
      await telegram.sendMessage(chatId, 'JARVIS mode changed to ${mode.name}.');
      await _telegramShowMenu(chatId, 'agent');
      return;
    }
    if (data.startsWith('task:')) {
      switch (data.substring(5)) {
        case 'pause': executor.pause(); await telegram.sendMessage(chatId, '⏸ Agent paused.'); break;
        case 'resume': executor.resume(); await telegram.sendMessage(chatId, '▶ Agent resumed.'); break;
        case 'cancel': executor.cancel(); await telegram.sendMessage(chatId, '⏹ Cancellation requested.'); break;
      }
      await _telegramShowMenu(chatId, 'dashboard');
      return;
    }
    if (data.startsWith('toggle:')) {
      final key = data.substring(7);
      switch (key) {
        case 'skills': await settings.setSkillsEnabled(!settings.skillsEnabled); break;
        case 'workflows': await settings.setJarvisWorkflowsEnabled(!settings.jarvisWorkflowsEnabled); break;
        case 'privacy': await settings.setLocalFirstPrivacyMode(true); break;
        case 'risk': await settings.setConfirmRiskyActions(true); break;
        case 'macro': await settings.setMacroRecorderEnabled(!settings.macroRecorderEnabled); break;
        case 'auto_speak': await settings.setJarvisAutoSpeakEnabled(!settings.jarvisAutoSpeakEnabled); break;
        case 'proactive_morning': await settings.setProactiveMorningBriefingPrompt(!settings.proactiveMorningBriefingPrompt); break;
        case 'proactive_night': await settings.setProactiveNightModePrompt(!settings.proactiveNightModePrompt); break;
        case 'proactive_study': await settings.setProactiveStudyPrompt(!settings.proactiveStudyPrompt); break;
        case 'proactive_tasks': await settings.setProactiveTaskReminderPrompt(!settings.proactiveTaskReminderPrompt); break;
        case 'proactive_meetings': await settings.setProactiveMeetingReminders(!settings.proactiveMeetingReminders); break;
        case 'proactive_battery': await settings.setProactiveBatteryAlert(!settings.proactiveBatteryAlert); break;
        case 'voice_feedback': await settings.setVoiceFeedback(!settings.voiceFeedback); break;
        case 'system_prompt': await settings.setUseSystemPrompt(!settings.useSystemPrompt); break;
        case 'neural_voice': await settings.setUseNeuralVoice(!settings.useNeuralVoice); await VoiceService.instance.reconfigureVoice(); break;
      }
      await telegram.sendMessage(chatId, 'Setting updated: $key.');
      await _telegramShowMenu(chatId, key.startsWith('proactive_') ? 'proactive' : ((key == 'voice_feedback' || key == 'neural_voice') ? 'voice' : 'settings'));
      return;
    }
    if (data.startsWith('approve:')) {
      unawaited(
        _telegramApprovePendingAction(chatId, data.substring('approve:'.length)),
      );
      return;
    }
    if (data.startsWith('reject:')) {
      final rejected = JarvisService.instance.rejectPendingRemoteAction(
        chatId,
        approvalToken: data.substring('reject:'.length),
      );
      await telegram.sendMessage(
        chatId,
        rejected
            ? 'Action rejected. Nothing was executed.'
            : 'This approval request is no longer valid.',
      );
      return;
    }
    if (data.startsWith('confirm:')) {
      final key = data.substring(8);
      if (key == 'clear_memory') {
        await telegram.sendMessage(
          chatId,
          'This permanently deletes all saved JARVIS memory facts and conversational memory history. Continue?',
          replyMarkup: _tgKeyboard([
            [['Delete all memory', 'delete:memory'], ['Keep memory', 'menu:memory']],
          ]),
        );
      } else if (key == 'clear_history') {
        await telegram.sendMessage(
          chatId,
          'This permanently deletes the saved agent task history. Continue?',
          replyMarkup: _tgKeyboard([
            [['Delete task history', 'delete:history'], ['Keep history', 'menu:history']],
          ]),
        );
      }
      return;
    }
    if (data == 'delete:memory') {
      await ConversationalMemoryService.instance.wipeAll();
      await telegram.sendMessage(chatId, 'All saved JARVIS memory facts and conversation history were deleted.');
      await _telegramShowMenu(chatId, 'memory');
      return;
    }
    if (data == 'delete:history') {
      await executor.clearHistory();
      await telegram.sendMessage(chatId, 'Saved JARVIS agent task history was cleared.');
      await _telegramShowMenu(chatId, 'history');
      return;
    }
    if (data.startsWith('prompt:')) {
      final prompt = data.substring(7);
      final prompts = <String, String>{
        'task': 'Describe the device task you want JARVIS to perform in your next message.',
        'chat': 'Send your question as a normal Telegram message to use JARVIS chat.',
        'open_app': 'Send: Open APP NAME',
        'memory_search': 'Send: Search memory for KEYWORD',
        'memory_add': 'Send: Remember FACT',
        'skill_replay': 'Send: Replay skill TASK DESCRIPTION',
        'add_todo': 'Send: Add task TASK TITLE',
        'add_reminder': 'Send: Set a reminder REMINDER DETAILS',
        'connectors': 'Manage connector URLs and credentials inside JARVIS → Settings → Connectors. Secrets are not requested in Telegram.',
        'custom_provider': 'Configure a custom OpenAI-compatible provider URL, model and API key inside JARVIS → Settings → AI Intelligence Engine. Telegram never asks you to send secrets.',
        'set_model': 'Send /model MODEL_NAME to update the active model name. For a custom provider URL or API key, use the Android app settings.',
        'web_search': 'Send: Search the web for TOPIC',
        'news': 'Send: Get latest news about TOPIC',
        'weather': 'Send: Weather in CITY',
        'translate': 'Send: Translate TEXT to LANGUAGE',
        'sports': 'Send: Give me the latest sports update for TEAM or SPORT',
        'finance': 'Send: Get a market quote for SYMBOL',
        'optical_solver': 'Open the JARVIS app, point the camera at the problem, and activate Optical Solver. Camera use remains local and permission-gated.',
        'notes': 'Send: Remember NOTE TITLE: NOTE CONTENT',
        'notes_search': 'Send: Search notes for KEYWORD',
        'email_triage': 'Paste the email text you want JARVIS to triage. Avoid sharing passwords or authentication codes.',
        'draft_message': 'Send: Draft a message to RECIPIENT about TOPIC',
        'inbox_summary': 'Send: Summarize my notification inbox',
        'brain_dump': 'Send your unstructured list of tasks and ask JARVIS to break it into a plan.',
        'smart_home_device': 'Send: Turn on DEVICE NAME or Turn off DEVICE NAME',
        'smart_home_scene': 'Send: Activate smart home scene SCENE NAME',
        'generate_image': 'Send: Generate an image of DESCRIPTION',
        'storyboard': 'Send: Create a storyboard video about TOPIC',
        'edit_video': 'Send: Edit video at LOCAL FILE PATH',
        'media_search': 'Send: Find media about TOPIC',
        'worker_browse': 'Send: Browse the local worker for QUERY',
      };
      await telegram.sendMessage(chatId, prompts[prompt] ?? 'Send the details as your next Telegram message.');
      return;
    }
    if (data.startsWith('run:')) {
      final action = data.substring(4);
      const commands = <String, String>{
        'screenshot': 'take a screenshot of the current screen',
        'read_screen': 'read and summarize the current screen',
        'diagnostics': 'show device system diagnostics and battery status',
        'installed_apps': 'list installed apps',
        'app_usage': 'show my app usage and screen time',
        'network_audit': 'run a local network security audit',
        'volume_up': 'increase volume',
        'volume_down': 'decrease volume',
        'torch_on': 'turn on the flashlight',
        'torch_off': 'turn off the flashlight',
        'voice_status': 'show voice assistant and microphone status without starting microphone capture',
        'list_skills': 'list my learned skills',
        'morning_briefing': 'run my morning briefing',
        'evening_routine': 'run my evening routine',
        'study_mode': 'activate study mode',
        'work_mode': 'activate work mode',
        'cinema_mode': 'activate cinema mode',
        'night_mode': 'activate night mode',
        'self_evolve': 'run JARVIS Hermes self evolution',
        'security_status': 'show JARVIS security alert and Sentry status',
        'sentry_arm': 'arm JARVIS Sentry security monitor',
        'sentry_disarm': 'disarm JARVIS Sentry security monitor',
        'sound_radar': 'show sound radar status',
        'airspace_radar': 'show airspace radar status',
        'smart_home_status': 'show smart home device status',
        'smart_home_on': 'turn on the default smart home light',
        'smart_home_off': 'turn off the default smart home light',
        'air_gestures': 'enable air gestures',
        'charging': 'show Arc Reactor charging telemetry',
        'commute': 'check commute traffic conditions',
        'airspace': 'scan airspace radar',
        'copilot': 'open floating copilot',
        'code_black': 'open Code Black security console',
        'polyglot': 'start Polyglot Diplomat translation mode',
        'form_fill': 'fill this form using my saved profile',
        'identify_music': 'identify the music playing nearby',
        'ambient_scan': 'scan ambient sound environment',
        'storage': 'show phone storage status',
        'vision_status': 'show JARVIS Eye camera perception status',
        'recovery': 'run JARVIS recovery diagnostics',
      };
      if (action == 'storage') {
        final result = await PhoneStorageService.instance.listFiles(folder: 'Download');
        final files = result['files'];
        final listing = files is List
            ? files.take(30).map((f) => '• $f').join('\n')
            : 'No file listing was returned.';
        await telegram.sendMessage(
          chatId,
          '📁 Downloads folder\n${result['success'] == true ? listing : (result['message'] ?? 'Storage access unavailable.')}',
        );
        return;
      }
      if (action == 'voice_status') {
        await telegram.sendMessage(
          chatId,
          'VOICE STATUS\n'
          'Voice profile: ${settings.jarvisVoice}\n'
          'Voice feedback: ${settings.voiceFeedback ? 'Enabled' : 'Disabled'}\n'
          'Always-on listening setting: ${settings.jarvisAlwaysOn ? 'Enabled' : 'Disabled'}\n'
          'Microphone capture and listening controls can only be changed on the Android device.',
        );
        return;
      }
      if (action == 'vision_status') {
        final permission = PermissionManagerService.instance;
        await permission.refresh();
        final cameraPermissions = permission.permissions.where((p) => p.type == AppPermissionType.camera).toList();
        final cameraGranted = cameraPermissions.isNotEmpty && cameraPermissions.first.isGranted;
        await telegram.sendMessage(
          chatId,
          'JARVIS Eye: ${settings.jarvisEyeEnabled ? 'Enabled in settings' : 'Disabled'}\n'
          'Camera permission: ${cameraGranted ? 'Granted' : 'Not granted'}\n'
          'Camera capture must be started from the Android app.',
        );
        return;
      }
      if (action == 'recovery') {
        await telegram.sendMessage(
          chatId,
          'JARVIS Recovery Engine runs automatically inside the screen-agent task loop. It detects repeated actions and stuck screens and applies fallback strategies; it does not need a separate remote start command.',
        );
        return;
      }
      if (action == 'identify_music' || action == 'ambient_scan' || action == 'sound_radar') {
        await telegram.sendMessage(
          chatId,
          'This feature uses live microphone/audio sensing. Start it directly from the JARVIS Android app so the microphone permission and active capture are visible on the device.',
        );
        return;
      }
      if (action == 'screenshot') {
        final shot = await ScreenAutomationService.instance.takeScreenshotBase64();
        if (shot == null) {
          await telegram.sendMessage(chatId, 'Screenshot unavailable. Check Android screen-capture/accessibility permissions.');
        } else {
          await telegram.sendScreenshot(chatId, shot);
        }
        return;
      }
      final command = commands[action];
      if (command == null) {
        await telegram.sendMessage(chatId, 'This control is not available yet.');
      } else {
        unawaited(_telegramRunCommand(chatId, command));
      }
      return;
    }
  };

  // Telegram task completion is returned by _telegramRunCommand so the same
  // task is not reported twice. The executor remains the single task engine.
  executor.onTaskFinished = null;

  if (settings.telegramEnabled) {
    unawaited(telegram.start().catchError((Object error) {
      debugPrint('JARVIS Telegram bridge did not start. Check Settings.');
    }));
  }
}

/// Commands coming from the floating overlay bubble/panel.
void _wireOverlayCommands(TaskExecutor executor) {
  FlutterOverlayWindow.overlayListener.listen((event) async {
    if (event is! String) return;
    Map<String, dynamic> decoded;
    try {
      final d = jsonDecode(event);
      if (d is! Map) return;
      decoded = d.map((k, v) => MapEntry('$k', v));
    } catch (_) {
      return;
    }
    if (decoded['type'] != 'command') return;
    switch (decoded['command']) {
      case 'start':
        final goal = decoded['goal']?.toString().trim() ?? '';
        if (goal.isNotEmpty && !executor.isBusy) {
          unawaited(executor.executeTask(goal));
        }
        break;
      case 'pause':
        executor.pause();
        break;
      case 'resume':
        executor.resume();
        break;
      case 'cancel':
        executor.cancel();
        break;
      case 'summarize_screen':
        unawaited(JarvisService.instance.processCommand('summarize this screen article'));
        break;
      case 'jarvis_command':
        final goal = decoded['goal']?.toString().trim() ?? '';
        if (goal.isNotEmpty) {
          unawaited(JarvisService.instance.processCommand(goal));
        }
        break;
      case 'toggle_sentry':
        unawaited(SentryService.instance.toggleSentry());
        break;
    }
  });
}

/// Entry point for the floating overlay window (separate Flutter engine
/// running in its own isolate). Must stay a top-level function annotated
/// with vm:entry-point.
@pragma('vm:entry-point')
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OverlayApp());
}
