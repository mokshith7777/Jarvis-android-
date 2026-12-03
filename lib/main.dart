import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

import 'app.dart';
import 'overlay/overlay_app.dart';
import 'services/calendar_reminder_service.dart';
import 'services/todo_service.dart';
import 'services/local_worker_service.dart';
import 'services/ai_service.dart';
import 'services/system_diagnostics_service.dart';
import 'services/hermes_evolution_service.dart';
import 'services/jarvis_service.dart';
import 'services/native_bridge_service.dart';
import 'services/sentry_service.dart';
import 'services/settings_service.dart';
import 'services/remote_command_policy.dart';
import 'services/task_executor.dart';
import 'services/telegram_service.dart';
import 'services/api_model_catalog_service.dart';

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

class _TelegramModelSession {
  _TelegramModelSession(this.models) : createdAt = DateTime.now();
  final List<String> models;
  final DateTime createdAt;
  int page = 0;
}
final Map<String, _TelegramModelSession> _telegramModelSessions = {};

Future<void> _showTelegramModels(String chatId, {int page = 0}) async {
  final telegram = TelegramService.instance;
  try {
    var session = _telegramModelSessions[chatId];
    if (session == null || DateTime.now().difference(session.createdAt) > const Duration(minutes: 10)) {
      final models = await ApiModelCatalogService.instance.discover();
      session = _TelegramModelSession(models);
      _telegramModelSessions[chatId] = session;
    }
    const pageSize = 20;
    final pageCount = (session.models.length / pageSize).ceil();
    session.page = page.clamp(0, pageCount - 1);
    final start = session.page * pageSize;
    final end = (start + pageSize).clamp(0, session.models.length);
    final rows = <List<Map<String, String>>>[];
    for (var i = start; i < end; i += 2) {
      final row = <Map<String, String>>[];
      for (var j = i; j < (i + 2).clamp(i, end); j++) {
        final label = '${j + 1}. ${session.models[j]}';
        row.add({'text': label.length > 60 ? label.substring(0, 60) : label, 'callback_data': 'model:select:$j'});
      }
      rows.add(row);
    }
    final navigation = <Map<String, String>>[];
    if (session.page > 0) navigation.add({'text': 'Previous', 'callback_data': 'model:page:${session.page - 1}'});
    if (session.page + 1 < pageCount) navigation.add({'text': 'Next', 'callback_data': 'model:page:${session.page + 1}'});
    if (navigation.isNotEmpty) rows.add(navigation);
    await telegram.sendMessage(chatId, 'Available models from your configured API key: ${session.models.length} total\nActive model: ${SettingsService.instance.model}\nPage ${session.page + 1}/$pageCount\n\nSend the model number or tap a model below.', replyMarkup: {'inline_keyboard': rows});
  } catch (error) {
    await telegram.sendMessage(chatId, 'Model discovery failed: ${error.toString().replaceAll(RegExp(r'\\s+'), ' ')}');
  }
}

Future<void> _selectTelegramModel(String chatId, int index) async {
  final telegram = TelegramService.instance;
  final session = _telegramModelSessions[chatId];
  if (session == null || DateTime.now().difference(session.createdAt) > const Duration(minutes: 10) || index < 0 || index >= session.models.length) {
    _telegramModelSessions.remove(chatId);
    await telegram.sendMessage(chatId, 'Selection expired. Open Change AI Model and fetch the catalogue again.');
    return;
  }
  final selected = session.models[index];
  await SettingsService.instance.setModel(selected);
  _telegramModelSessions.remove(chatId);
  await telegram.sendMessage(chatId, 'Active AI model changed to: $selected\nSaved globally for Android and Telegram requests.');
}

/// Minimal Telegram bridge: plain chat plus a few status/task commands.
Future<String> _telegramStatus() async {
  final executor = TaskExecutor.instance;
  final settings = SettingsService.instance;
  final diagnostics = await SystemDiagnosticsService.instance.getDiagnostics();
  final battery = diagnostics == null
      ? 'unavailable'
      : '${(diagnostics['batteryLevel'] as num?)?.toInt() ?? 'unknown'}%'
          '${diagnostics['isCharging'] == true ? ' (charging)' : ''}';
  return 'JARVIS STATUS\n'
      'Agent: ${executor.isBusy ? (executor.isPaused ? 'PAUSED' : 'RUNNING') : 'IDLE'}\n'
      'Task: ${executor.currentGoal ?? 'None'}\n'
      'Step: ${executor.step}\n'
      'Telegram: ${TelegramService.instance.connectionState}\n'
      'AI provider: ${settings.provider}\n'
      'Model: ${settings.model}\n'
      'Battery: $battery\n'
      'Token usage: ${AiService.instance.tokenUsageSummary}';
}

Future<void> _telegramRunCommand(String chatId, String command) async {
  final telegram = TelegramService.instance;
  final executor = TaskExecutor.instance;
  final normalized = command.trim();
  final lower = normalized.toLowerCase();

  if (RegExp(r'^(generate|create|make)\s+(an?\s+)?image\b').hasMatch(lower)) {
    final prompt = normalized.replaceFirst(
      RegExp(r'^(generate|create|make)\s+(an?\s+)?image\s*(of|:)?\s*', caseSensitive: false), '');
    if (prompt.trim().isEmpty) {
      await telegram.sendMessage(chatId, 'Send an image prompt after "generate image".');
      return;
    }
    await telegram.sendMessage(chatId, 'Generating image on the configured local worker…');
    try {
      final result = await LocalWorkerService.instance.generateImage(prompt);
      final path = result['output_path']?.toString() ?? '';
      if (path.isEmpty) throw StateError('No output file returned.');
      final bytes = await LocalWorkerService.instance.downloadOutput(path);
      final sent = await telegram.sendPhoto(chatId, bytes, caption: 'JARVIS generated image');
      if (!sent) await telegram.sendMessage(chatId, 'The image was generated, but Telegram could not deliver the file.');
    } catch (_) {
      await telegram.sendMessage(chatId, 'Image generation unavailable. Check the local worker and image model configuration in the Android app.');
    }
    return;
  }

  if (RegExp(r'^(generate|create|make)\s+(a\s+)?(video|storyboard)\b').hasMatch(lower)) {
    final prompt = normalized.replaceFirst(
      RegExp(r'^(generate|create|make)\s+(a\s+)?(video|storyboard)(\s+video)?\s*(about|of|:)?\s*', caseSensitive: false), '');
    if (prompt.trim().isEmpty) {
      await telegram.sendMessage(chatId, 'Send a video prompt after "generate video".');
      return;
    }
    await telegram.sendMessage(chatId, 'Generating storyboard video on the configured local worker…');
    try {
      final result = await LocalWorkerService.instance.generateStoryboardVideo(prompt);
      final path = result['output_path']?.toString() ?? '';
      if (path.isEmpty) throw StateError('No output file returned.');
      final bytes = await LocalWorkerService.instance.downloadOutput(path);
      if (bytes.length > 50 * 1024 * 1024) {
        await telegram.sendMessage(chatId, 'The generated video exceeds Telegram delivery limits. The file remains in the local worker output folder.');
      } else {
        final sent = await telegram.sendVideo(chatId, bytes, caption: 'JARVIS generated video');
        if (!sent) await telegram.sendMessage(chatId, 'The video was generated, but Telegram could not deliver the file.');
      }
    } catch (_) {
      await telegram.sendMessage(chatId, 'Video generation unavailable. Check the local worker, FFmpeg and image model configuration.');
    }
    return;
  }

  if (RegExp(r'^(edit|trim|enhance)\s+(this\s+)?video\b').hasMatch(lower)) {
    await telegram.sendMessage(chatId, 'Attach the video with the caption "edit this video".');
    return;
  }

  if (executor.isBusy && lower != '/stop') {
    await telegram.sendMessage(chatId, 'JARVIS is busy with "${executor.currentGoal}". Use /pause, /resume or /stop.');
    return;
  }
  await telegram.sendMessage(chatId, 'JARVIS is processing your message…');
  final result = await JarvisService.instance.processRemoteCommand(
    normalized,
    telegramChatId: chatId,
  );
  final approvalToken = JarvisService.instance.pendingRemoteActionApprovalTokenFor(chatId);
  if (approvalToken != null) {
    await telegram.sendMessage(
      chatId,
      '$result\n\nReply /approve $approvalToken or /reject $approvalToken within two minutes.',
    );
    return;
  }
  await telegram.sendMessage(chatId, result);
}

Future<void> _telegramHandleMedia(String chatId, TelegramMedia media) async {
  final telegram = TelegramService.instance;
  try {
    if (media.kind == 'image') {
      final answer = await AiService.instance.completeMultimodal(
        prompt: media.caption.trim().isEmpty
            ? 'Describe this image, read visible text, and answer with useful details.'
            : media.caption.trim(),
        base64Image: base64Encode(media.bytes),
        mimeType: media.mimeType,
      );
      await telegram.sendMessage(chatId, answer);
      return;
    }
    final uploaded = await LocalWorkerService.instance.uploadMedia(
      media.bytes,
      filename: media.fileName,
      contentType: media.mimeType,
    );
    final inputPath = uploaded['input_path']?.toString() ?? '';
    if (inputPath.isEmpty) throw StateError('The local worker did not accept the video.');
    if (RegExp(r'\b(edit|trim|enhance|shorten)\b').hasMatch(media.caption.toLowerCase())) {
      await telegram.sendMessage(chatId, 'Editing the uploaded video locally…');
      final result = await LocalWorkerService.instance.editVideo(inputPath);
      final outputPath = result['output_path']?.toString() ?? '';
      if (outputPath.isEmpty) throw StateError('The editor returned no output file.');
      final output = await LocalWorkerService.instance.downloadOutput(outputPath);
      if (output.length > 50 * 1024 * 1024) {
        await telegram.sendMessage(chatId, 'The edited video exceeds Telegram delivery limits. The file remains in the local worker output folder.');
      } else {
        final sent = await telegram.sendVideo(chatId, output, caption: 'JARVIS edited video');
        if (!sent) await telegram.sendMessage(chatId, 'The video was edited, but Telegram could not deliver the file.');
      }
      return;
    }
    await telegram.sendMessage(chatId, 'Analyzing representative video frames…');
    final preview = await LocalWorkerService.instance.videoPreview(inputPath);
    final answer = await AiService.instance.completeMultimodal(
      prompt: media.caption.trim().isEmpty
          ? 'Analyze these representative frames from the uploaded video and summarize the visible events.'
          : media.caption.trim(),
      base64Image: preview,
    );
    await telegram.sendMessage(chatId, answer);
  } catch (error) {
    if (media.kind == 'video') {
      await telegram.sendMessage(
        chatId,
        'Video processing unavailable. Check the local worker and FFmpeg.',
      );
    } else {
      final safeError = RemoteCommandPolicy.sanitizeOutboundText(
        error.toString(),
        secrets: [
          SettingsService.instance.apiKey,
          SettingsService.instance.telegramToken,
        ],
      ).replaceAll(RegExp(r'\s+'), ' ').trim();
      final detail = safeError.length > 280
          ? '${safeError.substring(0, 280)}…'
          : safeError;
      await telegram.sendMessage(chatId, 'Image analysis unavailable: $detail');
    }
  }
}

void _wireTelegram(TaskExecutor executor, SettingsService settings) {
  final telegram = TelegramService.instance;
  telegram.onCommand = (chatId, text) async {
    final command = text.trim();
    final lower = command.toLowerCase();
    if (lower == '/start' || lower == '/help') {
      await telegram.sendMessage(
        chatId,
        'JARVIS private bridge is online. Send a normal message to chat with the Android agent.\n\n'
        'Commands: /status, /model, /start TASK, /pause, /resume, /stop, /battery, /tokens.\n'
        'Send a photo or video directly to the chat for analysis.',
        replyMarkup: {'inline_keyboard': [[{'text': 'Change AI Model', 'callback_data': 'model:open'}]]},
      );
      return;
    }
    if (lower == '/model' || lower == 'change ai model') {
      await _showTelegramModels(chatId);
      return;
    }
    final modelSession = _telegramModelSessions[chatId];
    if (modelSession != null && RegExp(r'^[0-9]+
      await telegram.sendMessage(chatId, await _telegramStatus());
      return;
    }
    if (lower == '/battery') {
      final data = await SystemDiagnosticsService.instance.getDiagnostics();
      if (data == null) {
        await telegram.sendMessage(chatId, 'Battery telemetry is unavailable from Android.');
      } else {
        final level = (data['batteryLevel'] as num?)?.toInt();
        final charging = data['isCharging'] == true;
        final temperature = (data['batteryTempC'] as num?)?.toDouble();
        await telegram.sendMessage(
          chatId,
          'Battery: ${level == null || level < 0 ? 'unavailable' : '$level%'}\n'
          'Charging: ${charging ? 'yes' : 'no'}'
          '${temperature != null && temperature > 0 ? '\nTemperature: ${temperature.toStringAsFixed(1)}°C' : ''}',
        );
      }
      return;
    }
    if (lower == '/tokens') {
      await telegram.sendMessage(chatId, 'AI token usage since app launch: ${AiService.instance.tokenUsageSummary}');
      return;
    }
    if (lower == '/pause') {
      executor.pause();
      await telegram.sendMessage(chatId, executor.isPaused ? 'Task paused.' : 'No running task to pause.');
      return;
    }
    if (lower == '/resume') {
      executor.resume();
      await telegram.sendMessage(chatId, executor.isRunning ? 'Task resumed.' : 'No paused task to resume.');
      return;
    }
    if (lower == '/stop') {
      if (executor.isBusy) {
        executor.cancel();
        await telegram.sendMessage(chatId, 'Stop requested for the active task.');
      } else {
        await telegram.sendMessage(chatId, 'No active task.');
      }
      return;
    }
    if (lower.startsWith('/start ')) {
      final task = command.substring(7).trim();
      if (task.isEmpty) {
        await telegram.sendMessage(chatId, 'Usage: /start describe your task');
      } else {
        unawaited(_telegramRunCommand(chatId, task));
      }
      return;
    }
    if (lower.startsWith('/approve ')) {
      final token = command.substring(9).trim();
      final result = await JarvisService.instance.approvePendingRemoteAction(chatId, token);
      await telegram.sendMessage(chatId, result);
      return;
    }
    if (lower.startsWith('/reject ')) {
      final token = command.substring(8).trim();
      final rejected = JarvisService.instance.rejectPendingRemoteAction(chatId, approvalToken: token);
      await telegram.sendMessage(chatId, rejected ? 'Action rejected. Nothing was executed.' : 'This approval request is no longer valid.');
      return;
    }
    if (lower.startsWith('/')) {
      await telegram.sendMessage(chatId, 'Unknown command. Use /help for the short command list.');
      return;
    }
    unawaited(_telegramRunCommand(chatId, command));
  };
  telegram.onMedia = _telegramHandleMedia;
  telegram.onCallback = (chatId, data) async {
    if (data == 'model:open') { await _showTelegramModels(chatId); return; }
    final pageMatch = RegExp(r'^model:page:([0-9]+)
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
).hasMatch(command)) {
      await _selectTelegramModel(chatId, int.parse(command) - 1);
      return;
    }
    if (lower == '/status') {
      await telegram.sendMessage(chatId, await _telegramStatus());
      return;
    }
    if (lower == '/battery') {
      final data = await SystemDiagnosticsService.instance.getDiagnostics();
      if (data == null) {
        await telegram.sendMessage(chatId, 'Battery telemetry is unavailable from Android.');
      } else {
        final level = (data['batteryLevel'] as num?)?.toInt();
        final charging = data['isCharging'] == true;
        final temperature = (data['batteryTempC'] as num?)?.toDouble();
        await telegram.sendMessage(
          chatId,
          'Battery: ${level == null || level < 0 ? 'unavailable' : '$level%'}\n'
          'Charging: ${charging ? 'yes' : 'no'}'
          '${temperature != null && temperature > 0 ? '\nTemperature: ${temperature.toStringAsFixed(1)}°C' : ''}',
        );
      }
      return;
    }
    if (lower == '/tokens') {
      await telegram.sendMessage(chatId, 'AI token usage since app launch: ${AiService.instance.tokenUsageSummary}');
      return;
    }
    if (lower == '/pause') {
      executor.pause();
      await telegram.sendMessage(chatId, executor.isPaused ? 'Task paused.' : 'No running task to pause.');
      return;
    }
    if (lower == '/resume') {
      executor.resume();
      await telegram.sendMessage(chatId, executor.isRunning ? 'Task resumed.' : 'No paused task to resume.');
      return;
    }
    if (lower == '/stop') {
      if (executor.isBusy) {
        executor.cancel();
        await telegram.sendMessage(chatId, 'Stop requested for the active task.');
      } else {
        await telegram.sendMessage(chatId, 'No active task.');
      }
      return;
    }
    if (lower.startsWith('/start ')) {
      final task = command.substring(7).trim();
      if (task.isEmpty) {
        await telegram.sendMessage(chatId, 'Usage: /start describe your task');
      } else {
        unawaited(_telegramRunCommand(chatId, task));
      }
      return;
    }
    if (lower.startsWith('/approve ')) {
      final token = command.substring(9).trim();
      final result = await JarvisService.instance.approvePendingRemoteAction(chatId, token);
      await telegram.sendMessage(chatId, result);
      return;
    }
    if (lower.startsWith('/reject ')) {
      final token = command.substring(8).trim();
      final rejected = JarvisService.instance.rejectPendingRemoteAction(chatId, approvalToken: token);
      await telegram.sendMessage(chatId, rejected ? 'Action rejected. Nothing was executed.' : 'This approval request is no longer valid.');
      return;
    }
    if (lower.startsWith('/')) {
      await telegram.sendMessage(chatId, 'Unknown command. Use /help for the short command list.');
      return;
    }
    unawaited(_telegramRunCommand(chatId, command));
  };
  telegram.onMedia = _telegramHandleMedia;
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
).firstMatch(data);
    if (pageMatch != null) { await _showTelegramModels(chatId, page: int.parse(pageMatch.group(1)!)); return; }
    final selectMatch = RegExp(r'^model:select:([0-9]+)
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
).hasMatch(command)) {
      await _selectTelegramModel(chatId, int.parse(command) - 1);
      return;
    }
    if (lower == '/status') {
      await telegram.sendMessage(chatId, await _telegramStatus());
      return;
    }
    if (lower == '/battery') {
      final data = await SystemDiagnosticsService.instance.getDiagnostics();
      if (data == null) {
        await telegram.sendMessage(chatId, 'Battery telemetry is unavailable from Android.');
      } else {
        final level = (data['batteryLevel'] as num?)?.toInt();
        final charging = data['isCharging'] == true;
        final temperature = (data['batteryTempC'] as num?)?.toDouble();
        await telegram.sendMessage(
          chatId,
          'Battery: ${level == null || level < 0 ? 'unavailable' : '$level%'}\n'
          'Charging: ${charging ? 'yes' : 'no'}'
          '${temperature != null && temperature > 0 ? '\nTemperature: ${temperature.toStringAsFixed(1)}°C' : ''}',
        );
      }
      return;
    }
    if (lower == '/tokens') {
      await telegram.sendMessage(chatId, 'AI token usage since app launch: ${AiService.instance.tokenUsageSummary}');
      return;
    }
    if (lower == '/pause') {
      executor.pause();
      await telegram.sendMessage(chatId, executor.isPaused ? 'Task paused.' : 'No running task to pause.');
      return;
    }
    if (lower == '/resume') {
      executor.resume();
      await telegram.sendMessage(chatId, executor.isRunning ? 'Task resumed.' : 'No paused task to resume.');
      return;
    }
    if (lower == '/stop') {
      if (executor.isBusy) {
        executor.cancel();
        await telegram.sendMessage(chatId, 'Stop requested for the active task.');
      } else {
        await telegram.sendMessage(chatId, 'No active task.');
      }
      return;
    }
    if (lower.startsWith('/start ')) {
      final task = command.substring(7).trim();
      if (task.isEmpty) {
        await telegram.sendMessage(chatId, 'Usage: /start describe your task');
      } else {
        unawaited(_telegramRunCommand(chatId, task));
      }
      return;
    }
    if (lower.startsWith('/approve ')) {
      final token = command.substring(9).trim();
      final result = await JarvisService.instance.approvePendingRemoteAction(chatId, token);
      await telegram.sendMessage(chatId, result);
      return;
    }
    if (lower.startsWith('/reject ')) {
      final token = command.substring(8).trim();
      final rejected = JarvisService.instance.rejectPendingRemoteAction(chatId, approvalToken: token);
      await telegram.sendMessage(chatId, rejected ? 'Action rejected. Nothing was executed.' : 'This approval request is no longer valid.');
      return;
    }
    if (lower.startsWith('/')) {
      await telegram.sendMessage(chatId, 'Unknown command. Use /help for the short command list.');
      return;
    }
    unawaited(_telegramRunCommand(chatId, command));
  };
  telegram.onMedia = _telegramHandleMedia;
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
).firstMatch(data);
    if (selectMatch != null) await _selectTelegramModel(chatId, int.parse(selectMatch.group(1)!));
  };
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
).hasMatch(command)) {
      await _selectTelegramModel(chatId, int.parse(command) - 1);
      return;
    }
    if (lower == '/status') {
      await telegram.sendMessage(chatId, await _telegramStatus());
      return;
    }
    if (lower == '/battery') {
      final data = await SystemDiagnosticsService.instance.getDiagnostics();
      if (data == null) {
        await telegram.sendMessage(chatId, 'Battery telemetry is unavailable from Android.');
      } else {
        final level = (data['batteryLevel'] as num?)?.toInt();
        final charging = data['isCharging'] == true;
        final temperature = (data['batteryTempC'] as num?)?.toDouble();
        await telegram.sendMessage(
          chatId,
          'Battery: ${level == null || level < 0 ? 'unavailable' : '$level%'}\n'
          'Charging: ${charging ? 'yes' : 'no'}'
          '${temperature != null && temperature > 0 ? '\nTemperature: ${temperature.toStringAsFixed(1)}°C' : ''}',
        );
      }
      return;
    }
    if (lower == '/tokens') {
      await telegram.sendMessage(chatId, 'AI token usage since app launch: ${AiService.instance.tokenUsageSummary}');
      return;
    }
    if (lower == '/pause') {
      executor.pause();
      await telegram.sendMessage(chatId, executor.isPaused ? 'Task paused.' : 'No running task to pause.');
      return;
    }
    if (lower == '/resume') {
      executor.resume();
      await telegram.sendMessage(chatId, executor.isRunning ? 'Task resumed.' : 'No paused task to resume.');
      return;
    }
    if (lower == '/stop') {
      if (executor.isBusy) {
        executor.cancel();
        await telegram.sendMessage(chatId, 'Stop requested for the active task.');
      } else {
        await telegram.sendMessage(chatId, 'No active task.');
      }
      return;
    }
    if (lower.startsWith('/start ')) {
      final task = command.substring(7).trim();
      if (task.isEmpty) {
        await telegram.sendMessage(chatId, 'Usage: /start describe your task');
      } else {
        unawaited(_telegramRunCommand(chatId, task));
      }
      return;
    }
    if (lower.startsWith('/approve ')) {
      final token = command.substring(9).trim();
      final result = await JarvisService.instance.approvePendingRemoteAction(chatId, token);
      await telegram.sendMessage(chatId, result);
      return;
    }
    if (lower.startsWith('/reject ')) {
      final token = command.substring(8).trim();
      final rejected = JarvisService.instance.rejectPendingRemoteAction(chatId, approvalToken: token);
      await telegram.sendMessage(chatId, rejected ? 'Action rejected. Nothing was executed.' : 'This approval request is no longer valid.');
      return;
    }
    if (lower.startsWith('/')) {
      await telegram.sendMessage(chatId, 'Unknown command. Use /help for the short command list.');
      return;
    }
    unawaited(_telegramRunCommand(chatId, command));
  };
  telegram.onMedia = _telegramHandleMedia;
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
