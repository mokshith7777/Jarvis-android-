import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'services/video_generation_service.dart';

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

  // SENTRY remote controls are intentionally explicit and handled locally;
  // they never fall through to the general-purpose AI task executor.
  final sentry = SentryService.instance;
  final sentryOn = RegExp(
    r'^(?:/sentry(?:\s+on)?|(?:please\s+)?(?:turn on|enable|activate|arm)\s+(?:the\s+)?sentry(?:\s+protocol)?|sentry\s+(?:on|arm|activate))$',
  ).hasMatch(lower);
  final sentryOff = RegExp(
    r'^(?:/sentry\s+off|(?:please\s+)?(?:turn off|disable|deactivate|disarm)\s+(?:the\s+)?sentry(?:\s+protocol)?|sentry\s+(?:off|disarm|deactivate))$',
  ).hasMatch(lower);
  final sentryStatus = RegExp(
    r'^(?:/sentry\s+status|sentry\s+status|is\s+sentry\s+(?:on|armed|active)\??)$',
  ).hasMatch(lower);
  if (sentryOn) {
    if (sentry.isArmed) {
      await telegram.sendMessage(chatId, 'SENTRY is already armed.');
    } else {
      final armed = await sentry.armSentryFromRemote();
      await telegram.sendMessage(
        chatId,
        armed
            ? 'SENTRY armed. Front camera and location monitoring are active. Use "turn off SENTRY protocol" to disarm.'
            : 'SENTRY could not be armed remotely. Open JARVIS on the device, grant Camera, Location and Notification permissions, then retry. Android may block camera foreground-service startup while JARVIS is in the background.',
      );
    }
    return;
  }
  if (sentryOff) {
    final stopped = await sentry.disarmSentry();
    await telegram.sendMessage(
      chatId,
      stopped ? 'SENTRY disarmed. Camera and location monitoring stopped.' : 'SENTRY could not confirm shutdown. Open JARVIS and check SENTRY status.',
    );
    return;
  }
  if (sentryStatus) {
    final nativeArmed = await const MethodChannel('com.mokshith.jarvis/accessibility')
        .invokeMethod<bool>('isSentryArmed').catchError((_) => false);
    await telegram.sendMessage(chatId, nativeArmed ? 'SENTRY status: ARMED.' : 'SENTRY status: DISARMED.');
    return;
  }

  if (RegExp(r'^(generate|create|make)\s+(a\s+)?(video|storyboard)\b').hasMatch(lower)) {
    final prompt = normalized.replaceFirst(
      RegExp(r'^(generate|create|make)\s+(a\s+)?(video|storyboard)(\s+video)?\s*(about|of|:)?\s*', caseSensitive: false), '');
    if (prompt.trim().isEmpty) {
      await telegram.sendMessage(chatId, 'Send a video prompt after "generate video".');
      return;
    }
    try {
      final video = VideoGenerationService.instance;
      await video.init();
      if (!video.configured) {
        await telegram.sendMessage(chatId, 'AI video generation is not configured. Open JARVIS > Stark Command Center > AI Video Generation, configure a free HTTPS GPU worker and connect it first. The Telegram command no longer calls the unavailable localhost Termux worker. No paid fallback is used.');
        return;
      }
      final health = await video.health();
      if (health['cuda_available'] != true) {
        await telegram.sendMessage(chatId, 'The configured video worker is reachable, but no CUDA GPU is allocated. Start a free GPU session where available and reconnect. No paid fallback was used.');
        return;
      }
      await telegram.sendMessage(chatId, 'Submitting your prompt to the configured free AnimateDiff GPU worker…');
      final created = await video.submit(prompt: prompt.trim(), resolution: '576x1024', durationSeconds: 4, fps: 8);
      final id = (created['id'] ?? created['job_id'] ?? '').toString();
      if (id.isEmpty) throw StateError('GPU worker returned no generation job ID.');
      Map<String, dynamic> state = created;
      var completed = false;
      for (var attempt = 0; attempt < 900; attempt++) {
        final status = (state['status'] ?? 'queued').toString().toLowerCase();
        if (status == 'failed' || status == 'error') {
          throw StateError((state['error'] ?? state['detail'] ?? 'GPU video generation failed').toString());
        }
        if (status == 'cancelled' || status == 'canceled') {
          await telegram.sendMessage(chatId, 'Video generation was cancelled.');
          return;
        }
        if (status == 'completed' || status == 'succeeded' || status == 'done') {
          completed = true;
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
        state = await video.status(id);
      }
      if (!completed) {
        await telegram.sendMessage(chatId, 'Generation is still running or exceeded the wait window. Check the AI Video Generation screen for the job status.');
        return;
      }
      final url = (state['video_url'] ?? state['output_url'] ?? '').toString();
      if (url.isEmpty) throw StateError('GPU worker completed without an MP4 URL.');
      final file = await video.download(url);
      final bytes = await file.readAsBytes();
      if (bytes.length > 50 * 1024 * 1024) {
        await telegram.sendMessage(chatId, 'The MP4 exceeds Telegram’s 50 MB bot upload limit. It is saved locally at ${file.path}.');
        return;
      }
      final sent = await telegram.sendVideo(chatId, bytes, caption: 'JARVIS · Free AnimateDiff AI video');
      if (!sent) await telegram.sendMessage(chatId, 'The MP4 was generated and saved locally, but Telegram delivery failed.');
    } catch (error) {
      final safeError = RemoteCommandPolicy.sanitizeOutboundText(
        error.toString(),
        secrets: [SettingsService.instance.apiKey, SettingsService.instance.telegramToken],
      ).replaceAll(RegExp(r'\s+'), ' ').trim();
      final detail = safeError.length > 240 ? '${safeError.substring(0, 240)}…' : safeError;
      await telegram.sendMessage(chatId, 'AI video generation failed: ${detail.isEmpty ? 'unknown GPU worker error' : detail}. No paid service was used as a fallback.');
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
        'Commands: /Jarvis, /model [provider] [model], /sentry on|off|status, /status, /start TASK, /pause, /resume, /stop, /battery, /tokens.\n'
        'Send a photo or video directly to the chat for analysis. Use: generate video <your prompt>.',
      );
      return;
    }
    if (lower == '/jarvis') {
      try {
        final shown = await const MethodChannel('com.mokshith.jarvis/accessibility')
            .invokeMethod<bool>('showJarvisLaunchNotification');
        await telegram.sendMessage(
          chatId,
          shown == true
              ? 'JARVIS launch notification posted on the paired Android device. Tap it to open the live Android agent. Android does not permit silent background Activity launches.'
              : 'Could not post the launch notification. Check Android notification permission on the device.',
        );
      } catch (_) {
        await telegram.sendMessage(chatId, 'The Android launch handoff is unavailable. Open JARVIS once and check notification permission.');
      }
      return;
    }
    if (lower == '/model' || lower == '/model list') {
      final providers = SettingsService.providers.entries
          .map((entry) => entry.key + ' (' + entry.value.label + ')')
          .join(', ');
      await telegram.sendMessage(
        chatId,
        'Current AI provider: ' + settings.provider + '\n'
        'Current model: ' + settings.model + '\n'
        'API key configured: ' + (settings.apiKey.isNotEmpty ? 'yes' : 'no') + '\n'
        'Providers: ' + providers + '\n'
        'Switch provider: /model <provider>\n'
        'Set model on current provider: /model set <model name>\n'
        'Set provider and model: /model <provider> <model name>',
      );
      return;
    }
    if (lower.startsWith('/model ')) {
      final parts = command.substring(7).trim().split(RegExp(r'\s+'));
      try {
        if (parts.isEmpty || parts.first.isEmpty) {
          await telegram.sendMessage(chatId, 'Usage: /model <provider> [model name], or /model set <model name>.');
          return;
        }
        if (parts.first.toLowerCase() == 'set') {
          final modelName = command.substring(11).trim();
          if (modelName.isEmpty) {
            await telegram.sendMessage(chatId, 'Usage: /model set <model name>.');
            return;
          }
          await settings.setModel(modelName);
        } else {
          final providerId = parts.first.toLowerCase();
          if (!SettingsService.providers.containsKey(providerId)) {
            await telegram.sendMessage(chatId, 'Unknown provider. Use /model list to see supported providers.');
            return;
          }
          await settings.setProvider(providerId);
          final modelName = command.substring(7 + parts.first.length).trim();
          if (modelName.isNotEmpty) await settings.setModel(modelName);
        }
        await telegram.sendMessage(
          chatId,
          'AI configuration updated. Provider: ' + settings.provider +
          '\nModel: ' + settings.model +
          '\nAPI key configured: ' + (settings.apiKey.isNotEmpty ? 'yes' : 'no') +
          '\nUse /status to verify the active agent configuration.',
        );
      } catch (error) {
        await telegram.sendMessage(chatId, 'Could not update AI configuration: ' + error.toString());
      }
      return;
    }
    if (lower == '/sentry' || lower.startsWith('/sentry ')) {
      unawaited(_telegramRunCommand(chatId, command));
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
,
  ).hasMatch(lower);
  final sentryOff = RegExp(
    r'^(?:/sentry\s+off|(?:please\s+)?(?:turn off|disable|deactivate|disarm)\s+(?:the\s+)?sentry(?:\s+protocol)?|sentry\s+(?:off|disarm|deactivate))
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
    try {
      final video = VideoGenerationService.instance;
      await video.init();
      if (!video.configured) {
        await telegram.sendMessage(chatId, 'AI video generation is not configured. Open JARVIS > Stark Command Center > AI Video Generation, configure a free HTTPS GPU worker and connect it first. The Telegram command no longer calls the unavailable localhost Termux worker. No paid fallback is used.');
        return;
      }
      final health = await video.health();
      if (health['cuda_available'] != true) {
        await telegram.sendMessage(chatId, 'The configured video worker is reachable, but no CUDA GPU is allocated. Start a free GPU session where available and reconnect. No paid fallback was used.');
        return;
      }
      await telegram.sendMessage(chatId, 'Submitting your prompt to the configured free AnimateDiff GPU worker…');
      final created = await video.submit(prompt: prompt.trim(), resolution: '576x1024', durationSeconds: 4, fps: 8);
      final id = (created['id'] ?? created['job_id'] ?? '').toString();
      if (id.isEmpty) throw StateError('GPU worker returned no generation job ID.');
      Map<String, dynamic> state = created;
      var completed = false;
      for (var attempt = 0; attempt < 900; attempt++) {
        final status = (state['status'] ?? 'queued').toString().toLowerCase();
        if (status == 'failed' || status == 'error') {
          throw StateError((state['error'] ?? state['detail'] ?? 'GPU video generation failed').toString());
        }
        if (status == 'cancelled' || status == 'canceled') {
          await telegram.sendMessage(chatId, 'Video generation was cancelled.');
          return;
        }
        if (status == 'completed' || status == 'succeeded' || status == 'done') {
          completed = true;
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
        state = await video.status(id);
      }
      if (!completed) {
        await telegram.sendMessage(chatId, 'Generation is still running or exceeded the wait window. Check the AI Video Generation screen for the job status.');
        return;
      }
      final url = (state['video_url'] ?? state['output_url'] ?? '').toString();
      if (url.isEmpty) throw StateError('GPU worker completed without an MP4 URL.');
      final file = await video.download(url);
      final bytes = await file.readAsBytes();
      if (bytes.length > 50 * 1024 * 1024) {
        await telegram.sendMessage(chatId, 'The MP4 exceeds Telegram’s 50 MB bot upload limit. It is saved locally at ${file.path}.');
        return;
      }
      final sent = await telegram.sendVideo(chatId, bytes, caption: 'JARVIS · Free AnimateDiff AI video');
      if (!sent) await telegram.sendMessage(chatId, 'The MP4 was generated and saved locally, but Telegram delivery failed.');
    } catch (error) {
      final safeError = RemoteCommandPolicy.sanitizeOutboundText(
        error.toString(),
        secrets: [SettingsService.instance.apiKey, SettingsService.instance.telegramToken],
      ).replaceAll(RegExp(r'\s+'), ' ').trim();
      final detail = safeError.length > 240 ? '${safeError.substring(0, 240)}…' : safeError;
      await telegram.sendMessage(chatId, 'AI video generation failed: ${detail.isEmpty ? 'unknown GPU worker error' : detail}. No paid service was used as a fallback.');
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
        'Commands: /Jarvis, /model [provider] [model], /status, /start TASK, /pause, /resume, /stop, /battery, /tokens.\n'
        'Send a photo or video directly to the chat for analysis. Use: generate video <your prompt>.',
      );
      return;
    }
    if (lower == '/jarvis') {
      try {
        final shown = await const MethodChannel('com.mokshith.jarvis/accessibility')
            .invokeMethod<bool>('showJarvisLaunchNotification');
        await telegram.sendMessage(
          chatId,
          shown == true
              ? 'JARVIS launch notification posted on the paired Android device. Tap it to open the live Android agent. Android does not permit silent background Activity launches.'
              : 'Could not post the launch notification. Check Android notification permission on the device.',
        );
      } catch (_) {
        await telegram.sendMessage(chatId, 'The Android launch handoff is unavailable. Open JARVIS once and check notification permission.');
      }
      return;
    }
    if (lower == '/model' || lower == '/model list') {
      final providers = SettingsService.providers.entries
          .map((entry) => entry.key + ' (' + entry.value.label + ')')
          .join(', ');
      await telegram.sendMessage(
        chatId,
        'Current AI provider: ' + settings.provider + '\n'
        'Current model: ' + settings.model + '\n'
        'API key configured: ' + (settings.apiKey.isNotEmpty ? 'yes' : 'no') + '\n'
        'Providers: ' + providers + '\n'
        'Switch provider: /model <provider>\n'
        'Set model on current provider: /model set <model name>\n'
        'Set provider and model: /model <provider> <model name>',
      );
      return;
    }
    if (lower.startsWith('/model ')) {
      final parts = command.substring(7).trim().split(RegExp(r'\s+'));
      try {
        if (parts.isEmpty || parts.first.isEmpty) {
          await telegram.sendMessage(chatId, 'Usage: /model <provider> [model name], or /model set <model name>.');
          return;
        }
        if (parts.first.toLowerCase() == 'set') {
          final modelName = command.substring(11).trim();
          if (modelName.isEmpty) {
            await telegram.sendMessage(chatId, 'Usage: /model set <model name>.');
            return;
          }
          await settings.setModel(modelName);
        } else {
          final providerId = parts.first.toLowerCase();
          if (!SettingsService.providers.containsKey(providerId)) {
            await telegram.sendMessage(chatId, 'Unknown provider. Use /model list to see supported providers.');
            return;
          }
          await settings.setProvider(providerId);
          final modelName = command.substring(7 + parts.first.length).trim();
          if (modelName.isNotEmpty) await settings.setModel(modelName);
        }
        await telegram.sendMessage(
          chatId,
          'AI configuration updated. Provider: ' + settings.provider +
          '\nModel: ' + settings.model +
          '\nAPI key configured: ' + (settings.apiKey.isNotEmpty ? 'yes' : 'no') +
          '\nUse /status to verify the active agent configuration.',
        );
      } catch (error) {
        await telegram.sendMessage(chatId, 'Could not update AI configuration: ' + error.toString());
      }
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
,
  ).hasMatch(lower);
  final sentryStatus = RegExp(
    r'^(?:/sentry\s+status|sentry\s+status|is\s+sentry\s+(?:on|armed|active)\??)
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
    try {
      final video = VideoGenerationService.instance;
      await video.init();
      if (!video.configured) {
        await telegram.sendMessage(chatId, 'AI video generation is not configured. Open JARVIS > Stark Command Center > AI Video Generation, configure a free HTTPS GPU worker and connect it first. The Telegram command no longer calls the unavailable localhost Termux worker. No paid fallback is used.');
        return;
      }
      final health = await video.health();
      if (health['cuda_available'] != true) {
        await telegram.sendMessage(chatId, 'The configured video worker is reachable, but no CUDA GPU is allocated. Start a free GPU session where available and reconnect. No paid fallback was used.');
        return;
      }
      await telegram.sendMessage(chatId, 'Submitting your prompt to the configured free AnimateDiff GPU worker…');
      final created = await video.submit(prompt: prompt.trim(), resolution: '576x1024', durationSeconds: 4, fps: 8);
      final id = (created['id'] ?? created['job_id'] ?? '').toString();
      if (id.isEmpty) throw StateError('GPU worker returned no generation job ID.');
      Map<String, dynamic> state = created;
      var completed = false;
      for (var attempt = 0; attempt < 900; attempt++) {
        final status = (state['status'] ?? 'queued').toString().toLowerCase();
        if (status == 'failed' || status == 'error') {
          throw StateError((state['error'] ?? state['detail'] ?? 'GPU video generation failed').toString());
        }
        if (status == 'cancelled' || status == 'canceled') {
          await telegram.sendMessage(chatId, 'Video generation was cancelled.');
          return;
        }
        if (status == 'completed' || status == 'succeeded' || status == 'done') {
          completed = true;
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
        state = await video.status(id);
      }
      if (!completed) {
        await telegram.sendMessage(chatId, 'Generation is still running or exceeded the wait window. Check the AI Video Generation screen for the job status.');
        return;
      }
      final url = (state['video_url'] ?? state['output_url'] ?? '').toString();
      if (url.isEmpty) throw StateError('GPU worker completed without an MP4 URL.');
      final file = await video.download(url);
      final bytes = await file.readAsBytes();
      if (bytes.length > 50 * 1024 * 1024) {
        await telegram.sendMessage(chatId, 'The MP4 exceeds Telegram’s 50 MB bot upload limit. It is saved locally at ${file.path}.');
        return;
      }
      final sent = await telegram.sendVideo(chatId, bytes, caption: 'JARVIS · Free AnimateDiff AI video');
      if (!sent) await telegram.sendMessage(chatId, 'The MP4 was generated and saved locally, but Telegram delivery failed.');
    } catch (error) {
      final safeError = RemoteCommandPolicy.sanitizeOutboundText(
        error.toString(),
        secrets: [SettingsService.instance.apiKey, SettingsService.instance.telegramToken],
      ).replaceAll(RegExp(r'\s+'), ' ').trim();
      final detail = safeError.length > 240 ? '${safeError.substring(0, 240)}…' : safeError;
      await telegram.sendMessage(chatId, 'AI video generation failed: ${detail.isEmpty ? 'unknown GPU worker error' : detail}. No paid service was used as a fallback.');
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
        'Commands: /Jarvis, /model [provider] [model], /status, /start TASK, /pause, /resume, /stop, /battery, /tokens.\n'
        'Send a photo or video directly to the chat for analysis. Use: generate video <your prompt>.',
      );
      return;
    }
    if (lower == '/jarvis') {
      try {
        final shown = await const MethodChannel('com.mokshith.jarvis/accessibility')
            .invokeMethod<bool>('showJarvisLaunchNotification');
        await telegram.sendMessage(
          chatId,
          shown == true
              ? 'JARVIS launch notification posted on the paired Android device. Tap it to open the live Android agent. Android does not permit silent background Activity launches.'
              : 'Could not post the launch notification. Check Android notification permission on the device.',
        );
      } catch (_) {
        await telegram.sendMessage(chatId, 'The Android launch handoff is unavailable. Open JARVIS once and check notification permission.');
      }
      return;
    }
    if (lower == '/model' || lower == '/model list') {
      final providers = SettingsService.providers.entries
          .map((entry) => entry.key + ' (' + entry.value.label + ')')
          .join(', ');
      await telegram.sendMessage(
        chatId,
        'Current AI provider: ' + settings.provider + '\n'
        'Current model: ' + settings.model + '\n'
        'API key configured: ' + (settings.apiKey.isNotEmpty ? 'yes' : 'no') + '\n'
        'Providers: ' + providers + '\n'
        'Switch provider: /model <provider>\n'
        'Set model on current provider: /model set <model name>\n'
        'Set provider and model: /model <provider> <model name>',
      );
      return;
    }
    if (lower.startsWith('/model ')) {
      final parts = command.substring(7).trim().split(RegExp(r'\s+'));
      try {
        if (parts.isEmpty || parts.first.isEmpty) {
          await telegram.sendMessage(chatId, 'Usage: /model <provider> [model name], or /model set <model name>.');
          return;
        }
        if (parts.first.toLowerCase() == 'set') {
          final modelName = command.substring(11).trim();
          if (modelName.isEmpty) {
            await telegram.sendMessage(chatId, 'Usage: /model set <model name>.');
            return;
          }
          await settings.setModel(modelName);
        } else {
          final providerId = parts.first.toLowerCase();
          if (!SettingsService.providers.containsKey(providerId)) {
            await telegram.sendMessage(chatId, 'Unknown provider. Use /model list to see supported providers.');
            return;
          }
          await settings.setProvider(providerId);
          final modelName = command.substring(7 + parts.first.length).trim();
          if (modelName.isNotEmpty) await settings.setModel(modelName);
        }
        await telegram.sendMessage(
          chatId,
          'AI configuration updated. Provider: ' + settings.provider +
          '\nModel: ' + settings.model +
          '\nAPI key configured: ' + (settings.apiKey.isNotEmpty ? 'yes' : 'no') +
          '\nUse /status to verify the active agent configuration.',
        );
      } catch (error) {
        await telegram.sendMessage(chatId, 'Could not update AI configuration: ' + error.toString());
      }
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
,
  ).hasMatch(lower);
  if (sentryOn) {
    if (sentry.isArmed) {
      await telegram.sendMessage(chatId, 'SENTRY is already armed.');
    } else {
      final armed = await sentry.armSentryFromRemote();
      await telegram.sendMessage(
        chatId,
        armed
            ? 'SENTRY armed. Front camera and location monitoring are active. Use “turn off SENTRY protocol” to disarm.'
            : 'SENTRY could not be armed remotely. Open JARVIS on the device, grant Camera, Location and Notification permissions, then retry. Android may block camera foreground-service startup while JARVIS is in the background.',
      );
    }
    return;
  }
  if (sentryOff) {
    final stopped = await sentry.disarmSentry();
    await telegram.sendMessage(
      chatId,
      stopped ? 'SENTRY disarmed. Camera and location monitoring stopped.' : 'SENTRY could not confirm shutdown. Open JARVIS and check SENTRY status.',
    );
    return;
  }
  if (sentryStatus) {
    final nativeArmed = await const MethodChannel('com.mokshith.jarvis/accessibility')
        .invokeMethod<bool>('isSentryArmed').catchError((_) => false);
    await telegram.sendMessage(chatId, nativeArmed ? 'SENTRY status: ARMED.' : 'SENTRY status: DISARMED.');
    return;
  }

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
    try {
      final video = VideoGenerationService.instance;
      await video.init();
      if (!video.configured) {
        await telegram.sendMessage(chatId, 'AI video generation is not configured. Open JARVIS > Stark Command Center > AI Video Generation, configure a free HTTPS GPU worker and connect it first. The Telegram command no longer calls the unavailable localhost Termux worker. No paid fallback is used.');
        return;
      }
      final health = await video.health();
      if (health['cuda_available'] != true) {
        await telegram.sendMessage(chatId, 'The configured video worker is reachable, but no CUDA GPU is allocated. Start a free GPU session where available and reconnect. No paid fallback was used.');
        return;
      }
      await telegram.sendMessage(chatId, 'Submitting your prompt to the configured free AnimateDiff GPU worker…');
      final created = await video.submit(prompt: prompt.trim(), resolution: '576x1024', durationSeconds: 4, fps: 8);
      final id = (created['id'] ?? created['job_id'] ?? '').toString();
      if (id.isEmpty) throw StateError('GPU worker returned no generation job ID.');
      Map<String, dynamic> state = created;
      var completed = false;
      for (var attempt = 0; attempt < 900; attempt++) {
        final status = (state['status'] ?? 'queued').toString().toLowerCase();
        if (status == 'failed' || status == 'error') {
          throw StateError((state['error'] ?? state['detail'] ?? 'GPU video generation failed').toString());
        }
        if (status == 'cancelled' || status == 'canceled') {
          await telegram.sendMessage(chatId, 'Video generation was cancelled.');
          return;
        }
        if (status == 'completed' || status == 'succeeded' || status == 'done') {
          completed = true;
          break;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
        state = await video.status(id);
      }
      if (!completed) {
        await telegram.sendMessage(chatId, 'Generation is still running or exceeded the wait window. Check the AI Video Generation screen for the job status.');
        return;
      }
      final url = (state['video_url'] ?? state['output_url'] ?? '').toString();
      if (url.isEmpty) throw StateError('GPU worker completed without an MP4 URL.');
      final file = await video.download(url);
      final bytes = await file.readAsBytes();
      if (bytes.length > 50 * 1024 * 1024) {
        await telegram.sendMessage(chatId, 'The MP4 exceeds Telegram’s 50 MB bot upload limit. It is saved locally at ${file.path}.');
        return;
      }
      final sent = await telegram.sendVideo(chatId, bytes, caption: 'JARVIS · Free AnimateDiff AI video');
      if (!sent) await telegram.sendMessage(chatId, 'The MP4 was generated and saved locally, but Telegram delivery failed.');
    } catch (error) {
      final safeError = RemoteCommandPolicy.sanitizeOutboundText(
        error.toString(),
        secrets: [SettingsService.instance.apiKey, SettingsService.instance.telegramToken],
      ).replaceAll(RegExp(r'\s+'), ' ').trim();
      final detail = safeError.length > 240 ? '${safeError.substring(0, 240)}…' : safeError;
      await telegram.sendMessage(chatId, 'AI video generation failed: ${detail.isEmpty ? 'unknown GPU worker error' : detail}. No paid service was used as a fallback.');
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
        'Commands: /Jarvis, /model [provider] [model], /status, /start TASK, /pause, /resume, /stop, /battery, /tokens.\n'
        'Send a photo or video directly to the chat for analysis. Use: generate video <your prompt>.',
      );
      return;
    }
    if (lower == '/jarvis') {
      try {
        final shown = await const MethodChannel('com.mokshith.jarvis/accessibility')
            .invokeMethod<bool>('showJarvisLaunchNotification');
        await telegram.sendMessage(
          chatId,
          shown == true
              ? 'JARVIS launch notification posted on the paired Android device. Tap it to open the live Android agent. Android does not permit silent background Activity launches.'
              : 'Could not post the launch notification. Check Android notification permission on the device.',
        );
      } catch (_) {
        await telegram.sendMessage(chatId, 'The Android launch handoff is unavailable. Open JARVIS once and check notification permission.');
      }
      return;
    }
    if (lower == '/model' || lower == '/model list') {
      final providers = SettingsService.providers.entries
          .map((entry) => entry.key + ' (' + entry.value.label + ')')
          .join(', ');
      await telegram.sendMessage(
        chatId,
        'Current AI provider: ' + settings.provider + '\n'
        'Current model: ' + settings.model + '\n'
        'API key configured: ' + (settings.apiKey.isNotEmpty ? 'yes' : 'no') + '\n'
        'Providers: ' + providers + '\n'
        'Switch provider: /model <provider>\n'
        'Set model on current provider: /model set <model name>\n'
        'Set provider and model: /model <provider> <model name>',
      );
      return;
    }
    if (lower.startsWith('/model ')) {
      final parts = command.substring(7).trim().split(RegExp(r'\s+'));
      try {
        if (parts.isEmpty || parts.first.isEmpty) {
          await telegram.sendMessage(chatId, 'Usage: /model <provider> [model name], or /model set <model name>.');
          return;
        }
        if (parts.first.toLowerCase() == 'set') {
          final modelName = command.substring(11).trim();
          if (modelName.isEmpty) {
            await telegram.sendMessage(chatId, 'Usage: /model set <model name>.');
            return;
          }
          await settings.setModel(modelName);
        } else {
          final providerId = parts.first.toLowerCase();
          if (!SettingsService.providers.containsKey(providerId)) {
            await telegram.sendMessage(chatId, 'Unknown provider. Use /model list to see supported providers.');
            return;
          }
          await settings.setProvider(providerId);
          final modelName = command.substring(7 + parts.first.length).trim();
          if (modelName.isNotEmpty) await settings.setModel(modelName);
        }
        await telegram.sendMessage(
          chatId,
          'AI configuration updated. Provider: ' + settings.provider +
          '\nModel: ' + settings.model +
          '\nAPI key configured: ' + (settings.apiKey.isNotEmpty ? 'yes' : 'no') +
          '\nUse /status to verify the active agent configuration.',
        );
      } catch (error) {
        await telegram.sendMessage(chatId, 'Could not update AI configuration: ' + error.toString());
      }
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
