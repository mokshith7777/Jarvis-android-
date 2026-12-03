import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/task_history_entry.dart';
import 'settings_service.dart';
import 'remote_command_policy.dart';

/// Telegram media downloaded from an authorized private chat.
class TelegramMedia {
  const TelegramMedia({
    required this.kind,
    required this.bytes,
    required this.mimeType,
    required this.fileName,
    this.caption = '',
  });

  final String kind;
  final List<int> bytes;
  final String mimeType;
  final String fileName;
  final String caption;
}

class _TelegramMediaDescriptor {
  const _TelegramMediaDescriptor({
    required this.fileId,
    required this.kind,
    required this.mimeType,
    required this.fileName,
    required this.fileSize,
    required this.caption,
  });

  final String fileId;
  final String kind;
  final String mimeType;
  final String fileName;
  final int fileSize;
  final String caption;
}

/// Optional Telegram transport for the JARVIS Android app.
///
/// The Android app owns the bot connection and polls Telegram while its
/// process is alive. The app's native chat remains the primary interface.
/// Only a locally generated, short-lived pairing code or an explicitly
/// configured allow-list can authorize a private chat.
class TelegramService extends ChangeNotifier {
  TelegramService._();
  static final TelegramService instance = TelegramService._();

  http.Client? _client;
  Future<void> _pollFuture = Future<void>.value();

  bool _running = false;
  String _connectionState = 'Disconnected';
  String _lastError = '';
  String _botUsername = '';
  String _botDisplayName = '';
  int _consecutiveErrors = 0;

  String? _pendingPairCode;
  DateTime? _pairCodeExpiresAt;

  bool get isRunning => _running;
  bool get isConnected => _running && _lastError.isEmpty;
  String get connectionState => _connectionState;
  String get lastError => _lastError;
  String get botUsername => _botUsername;
  String get botDisplayName => _botDisplayName;
  bool get hasPendingPairCode =>
      _pendingPairCode != null &&
      _pairCodeExpiresAt != null &&
      DateTime.now().isBefore(_pairCodeExpiresAt!);

  /// Invoked for each incoming text message from an authorized chat.
  FutureOr<void> Function(String chatId, String text)? onCommand;
  FutureOr<void> Function(String chatId, String data, String callbackQueryId)? onCallback;
  FutureOr<void> Function(String chatId, TelegramMedia media)? onMedia;

  String get _token => SettingsService.instance.telegramToken.trim();

  http.Client get _httpClient => _client ??= http.Client();

  Uri _apiUri(String method, [Map<String, String>? query]) =>
      Uri.https('api.telegram.org', '/bot$_token/$method', query);

  Future<Map<String, dynamic>> _callApi(
    String method, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    if (_token.isEmpty) {
      throw StateError('Add your Telegram bot token in JARVIS Settings.');
    }

    final response = body == null
        ? await _httpClient
            .get(_apiUri(method, query))
            .timeout(const Duration(seconds: 35))
        : await _httpClient
            .post(
              _apiUri(method, query),
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(body),
            )
            .timeout(const Duration(seconds: 20));

    Map<String, dynamic> decoded;
    try {
      final value = jsonDecode(utf8.decode(response.bodyBytes));
      if (value is! Map) throw const FormatException('Invalid response');
      decoded = Map<String, dynamic>.from(value);
    } catch (_) {
      throw Exception('Telegram returned an unreadable response (HTTP ${response.statusCode}).');
    }

    if (response.statusCode != 200 || decoded['ok'] != true) {
      final description = (decoded['description'] ?? 'Telegram API request failed').toString();
      throw Exception('Telegram API: $description');
    }
    final result = decoded['result'];
    if (result is Map) return Map<String, dynamic>.from(result);
    return <String, dynamic>{'result': result};
  }

  /// Validates the token and checks whether long polling can be used.
  /// This does not start polling or change the bot's webhook configuration.
  Future<String> testConnection() async {
    _connectionState = 'Checking connection';
    _lastError = '';
    notifyListeners();
    try {
      final me = await _callApi('getMe');
      _botUsername = (me['username'] ?? '').toString();
      _botDisplayName = (me['first_name'] ?? 'JARVIS Bot').toString();

      final webhook = await _callApi('getWebhookInfo');
      final webhookUrl = (webhook['url'] ?? '').toString();
      if (webhookUrl.isNotEmpty) {
        throw StateError(
          'This bot currently has a webhook configured. Disable the webhook '
          'in the service that created it before using JARVIS long polling.',
        );
      }

      _connectionState = 'Connected';
      _lastError = '';
      notifyListeners();
      return _botUsername.isEmpty ? _botDisplayName : '@$_botUsername';
    } catch (error) {
      _connectionState = 'Connection error';
      _lastError = _safeError(error);
      notifyListeners();
      throw Exception(_lastError);
    }
  }

  /// Creates a one-time six-digit code. The code is kept in memory only and
  /// expires after five minutes. The user must initiate pairing from Settings.
  String createPairingCode() {
    final settings = SettingsService.instance;
    if (settings.telegramOwnerChatId.isNotEmpty) {
      throw StateError('Unpair the current owner before pairing a new Telegram chat.');
    }
    final random = Random.secure();
    _pendingPairCode = List.generate(6, (_) => random.nextInt(10)).join();
    _pairCodeExpiresAt = DateTime.now().add(const Duration(minutes: 5));
    notifyListeners();
    return _pendingPairCode!;
  }

  void cancelPairingCode() {
    _pendingPairCode = null;
    _pairCodeExpiresAt = null;
    notifyListeners();
  }

  bool _consumePairingCode(String candidate) {
    final code = _pendingPairCode;
    final expires = _pairCodeExpiresAt;
    if (code == null || expires == null || DateTime.now().isAfter(expires)) {
      cancelPairingCode();
      return false;
    }
    if (candidate != code) return false;
    cancelPairingCode();
    return true;
  }

  // ------------------------------------------------------------------
  // Lifecycle
  // ------------------------------------------------------------------

  Future<void> start() async {
    if (_running) return;
    await testConnection();
    try {
      await _callApi('setMyCommands', body: {
        'commands': [
          {'command': 'start', 'description': 'Start the bridge or run /start TASK'},
          {'command': 'pair', 'description': 'Pair this private chat using the app code'},
          {'command': 'status', 'description': 'Show agent, battery and model status'},
          {'command': 'pause', 'description': 'Pause the active task'},
          {'command': 'resume', 'description': 'Resume the active task'},
          {'command': 'stop', 'description': 'Stop the active task'},
          {'command': 'battery', 'description': 'Show battery level and charging state'},
          {'command': 'tokens', 'description': 'Show provider-reported token usage'},
          {'command': 'approve', 'description': 'Approve a pending action using its token'},
          {'command': 'reject', 'description': 'Reject a pending action using its token'},
          {'command': 'help', 'description': 'Show bridge commands'},
        ],
      });
    } catch (_) {
      // Bot command shortcuts are optional; keep the bridge usable if this fails.
    }

    _running = true;
    _consecutiveErrors = 0;
    _connectionState = 'Connected · polling';
    _lastError = '';
    notifyListeners();

    _pollFuture = _pollLoop();
    unawaited(_pollFuture);
  }

  Future<void> stop() async {
    _running = false;
    _connectionState = 'Disconnected';
    final activeClient = _client;
    _client = null;
    activeClient?.close();
    notifyListeners();
    await _pollFuture;
  }

  Future<void> restart() async {
    await stop();
    await start();
  }

  Future<void> _pollLoop() async {
    while (_running) {
      try {
        final offset = SettingsService.instance.telegramUpdateOffset;
        final updates = await _callApi(
          'getUpdates',
          query: {
            'timeout': '25',
            'offset': '$offset',
            'allowed_updates': jsonEncode(['message']),
          },
        );
        _consecutiveErrors = 0;
        _lastError = '';
        _connectionState = 'Connected · polling';
        notifyListeners();

        final list = updates['result'];
        if (list is List) {
          for (final update in list) {
            if (!_running) break;
            await _handleUpdate(update);
          }
        }
      } catch (error) {
        if (!_running) break;
        _consecutiveErrors++;
        _lastError = _safeError(error);
        _connectionState = 'Reconnecting';
        notifyListeners();
        final seconds = min(30, 2 * (1 << min(_consecutiveErrors - 1, 4)));
        await Future<void>.delayed(Duration(seconds: seconds));
      }
    }
  }

  Future<void> _handleUpdate(dynamic update) async {
    if (update is! Map) return;

    final updateId = update['update_id'];
    final callback = update['callback_query'];
    if (callback is Map) {
      final callbackId = (callback['id'] ?? '').toString();
      final data = (callback['data'] ?? '').toString();
      final message = callback['message'];
      final chat = message is Map ? message['chat'] : null;
      final chatId = chat is Map ? '${chat['id']}' : '';
      final chatType = chat is Map ? (chat['type'] ?? '').toString() : '';
      final sender = callback['from'];
      final senderId = sender is Map ? '${sender['id']}' : '';
      final settings = SettingsService.instance;
      final authorized = RemoteCommandPolicy.isAuthorizedPrivateSender(
        chatId: chatId,
        chatType: chatType,
        senderId: senderId,
        ownerChatId: settings.telegramOwnerChatId,
        allowedChatIds: settings.telegramAllowedChats,
      );
      if (authorized && onCallback != null) {
        await onCallback!(chatId, data, callbackId);
      } else if (callbackId.isNotEmpty) {
        // Acknowledge silently so unauthorized chats learn nothing about
        // pairing or bridge ownership.
        await answerCallbackQuery(callbackId);
      }
      if (updateId is int) {
        await SettingsService.instance.setTelegramUpdateOffset(updateId + 1);
      }
      return;
    }

    final message = update['message'];
    if (message is! Map) {
      if (updateId is int) {
        await SettingsService.instance.setTelegramUpdateOffset(updateId + 1);
      }
      return;
    }

    final chat = message['chat'];
    final chatId = chat is Map ? '${chat['id']}' : '';
    final chatType = chat is Map ? (chat['type'] ?? '').toString() : '';
    final sender = message['from'];
    final senderId = sender is Map ? '${sender['id']}' : '';
    final text = message['text'];
    final command = text is String ? text.trim() : '';
    final mediaDescriptor = _describeMedia(message);
    if (chatId.isEmpty || (command.isEmpty && mediaDescriptor == null)) {
      if (updateId is int) {
        await SettingsService.instance.setTelegramUpdateOffset(updateId + 1);
      }
      return;
    }
    final pairMatch = RegExp(
      r'^/pair(?:@\w+)?\s+([0-9]{6})$',
      caseSensitive: false,
    ).firstMatch(command);

    // Pairing is accepted only in a direct/private chat and only when a code
    // was generated locally in the Android app.
    if (pairMatch != null &&
        RemoteCommandPolicy.isPrivateSelfChat(
          chatId: chatId,
          chatType: chatType,
          senderId: senderId,
        )) {
      if (_consumePairingCode(pairMatch.group(1)!)) {
        await SettingsService.instance.setTelegramOwnerChatId(chatId);
        await sendMessage(
          chatId,
          'JARVIS pairing complete. This private chat is now the owner chat. '
          'Send /help to see available commands.',
        );
      } else {
        await sendMessage(
          chatId,
          'Pairing code is invalid or expired. Generate a new code in JARVIS Settings.',
        );
      }
    } else {
      final settings = SettingsService.instance;
      final isAuthorized = RemoteCommandPolicy.isAuthorizedPrivateSender(
        chatId: chatId,
        chatType: chatType,
        senderId: senderId,
        ownerChatId: settings.telegramOwnerChatId,
        allowedChatIds: settings.telegramAllowedChats,
      );

      // Unknown users, group chats and mismatched sender/chat identities are
      // deliberately ignored without disclosing pairing or bot information.
      if (isAuthorized && mediaDescriptor != null && onMedia != null) {
        try {
          final media = await _downloadMedia(mediaDescriptor);
          await onMedia!(chatId, media);
        } catch (_) {
          await sendMessage(chatId, 'Media could not be downloaded or processed. Check the Android bridge and local worker status.');
        }
      } else if (isAuthorized && command.isNotEmpty && onCommand != null) {
        await onCommand!(chatId, command);
      } else if (isAuthorized && command.isNotEmpty) {
        await sendMessage(chatId, 'JARVIS command handler is not ready.');
      }
    }

    // Advance only after processing so a process interruption does not
    // silently discard the current update.
    if (updateId is int) {
      await SettingsService.instance.setTelegramUpdateOffset(updateId + 1);
    }
  }

  String _safeError(Object error) {
    // Do not surface request URLs because Telegram bot tokens are in the URL.
    final value = error.toString();
    if (value.contains('api.telegram.org/bot')) {
      return 'Telegram request failed. Check the token and network connection.';
    }
    final sanitized = value.replaceAll(
      RegExp(r'bot[0-9]+:[A-Za-z0-9_-]+'),
      'bot[REDACTED]',
    );
    return RemoteCommandPolicy.sanitizeOutboundText(
      sanitized,
      secrets: [
        _token,
        SettingsService.instance.apiKey,
        SettingsService.instance.homeAssistantToken,
      ],
    );
  }

  // ------------------------------------------------------------------
  // Sending
  // ------------------------------------------------------------------

  Future<bool> sendMessage(
    String chatId,
    String text, {
    Map<String, dynamic>? replyMarkup,
    String? parseMode,
  }) async {
    if (_token.isEmpty) return false;
    try {
      final safeText = RemoteCommandPolicy.sanitizeOutboundText(
        text,
        secrets: [
        _token,
        SettingsService.instance.apiKey,
        SettingsService.instance.homeAssistantToken,
      ],
      );
      await _callApi('sendMessage', body: {
        'chat_id': chatId,
        'text': safeText.length > 4000
            ? '${safeText.substring(0, 4000)}…'
            : safeText,
        if (replyMarkup != null) 'reply_markup': replyMarkup,
        if (parseMode != null) 'parse_mode': parseMode,
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> answerCallbackQuery(
    String callbackQueryId, {
    String? text,
    bool showAlert = false,
  }) async {
    if (callbackQueryId.isEmpty) return;
    try {
      await _callApi('answerCallbackQuery', body: {
        'callback_query_id': callbackQueryId,
        if (text != null) 'text': text,
        'show_alert': showAlert,
      });
    } catch (_) {}
  }

  Future<bool> editMessage(
    String chatId,
    int messageId,
    String text, {
    Map<String, dynamic>? replyMarkup,
  }) async {
    try {
      final safeText = RemoteCommandPolicy.sanitizeOutboundText(
        text,
        secrets: [
        _token,
        SettingsService.instance.apiKey,
        SettingsService.instance.homeAssistantToken,
      ],
      );
      await _callApi('editMessageText', body: {
        'chat_id': chatId,
        'message_id': messageId,
        'text': safeText.length > 4000
            ? '${safeText.substring(0, 4000)}…'
            : safeText,
        if (replyMarkup != null) 'reply_markup': replyMarkup,
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Sends a PNG/JPEG screenshot encoded as base64.
  Future<bool> sendScreenshot(String chatId, String base64Image,
      {String? caption}) {
    return sendPhoto(chatId, base64Image,
        caption: caption ?? 'JARVIS screenshot');
  }

  Future<bool> sendPhoto(String chatId, dynamic photoData,
      {String? caption}) async {
    if (_token.isEmpty) return false;
    try {
      final List<int> bytes = photoData is String
          ? base64Decode(photoData)
          : (photoData as List<int>);
      if (bytes.isEmpty) return false;

      final request = http.MultipartRequest('POST', _apiUri('sendPhoto'))
        ..fields['chat_id'] = chatId
        ..fields['caption'] = RemoteCommandPolicy.sanitizeOutboundText(
          caption ?? 'JARVIS screenshot',
          secrets: [
        _token,
        SettingsService.instance.apiKey,
        SettingsService.instance.homeAssistantToken,
      ],
        )
        ..files.add(http.MultipartFile.fromBytes(
          'photo',
          bytes,
          filename: 'jarvis-screen.jpg',
        ));

      final response = await _httpClient.send(request).timeout(
            const Duration(seconds: 30),
          );
      final body = await response.stream.bytesToString();
      if (response.statusCode != 200) return false;
      final decoded = jsonDecode(body);
      return decoded is Map && decoded['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  _TelegramMediaDescriptor? _describeMedia(Map message) {
    final caption = (message['caption'] ?? '').toString();
    final photos = message['photo'];
    if (photos is List && photos.isNotEmpty) {
      final sizes = photos.whereType<Map>().toList();
      if (sizes.isNotEmpty) {
        sizes.sort((a, b) =>
            ((a['file_size'] as num?)?.toInt() ?? 0).compareTo(
              (b['file_size'] as num?)?.toInt() ?? 0,
            ));
        final photo = sizes.last;
        final fileId = (photo['file_id'] ?? '').toString();
        if (fileId.isNotEmpty) {
          return _TelegramMediaDescriptor(
            fileId: fileId,
            kind: 'image',
            mimeType: 'image/jpeg',
            fileName: 'telegram-photo.jpg',
            fileSize: (photo['file_size'] as num?)?.toInt() ?? 0,
            caption: caption,
          );
        }
      }
    }
    final video = message['video'];
    if (video is Map) {
      final fileId = (video['file_id'] ?? '').toString();
      if (fileId.isNotEmpty) {
        return _TelegramMediaDescriptor(
          fileId: fileId,
          kind: 'video',
          mimeType: (video['mime_type'] ?? 'video/mp4').toString(),
          fileName: (video['file_name'] ?? 'telegram-video.mp4').toString(),
          fileSize: (video['file_size'] as num?)?.toInt() ?? 0,
          caption: caption,
        );
      }
    }
    final document = message['document'];
    if (document is Map) {
      final mimeType = (document['mime_type'] ?? '').toString();
      final kind = mimeType.startsWith('image/')
          ? 'image'
          : mimeType.startsWith('video/')
              ? 'video'
              : '';
      final fileId = (document['file_id'] ?? '').toString();
      if (kind.isNotEmpty && fileId.isNotEmpty) {
        return _TelegramMediaDescriptor(
          fileId: fileId,
          kind: kind,
          mimeType: mimeType,
          fileName: (document['file_name'] ?? 'telegram-media').toString(),
          fileSize: (document['file_size'] as num?)?.toInt() ?? 0,
          caption: caption,
        );
      }
    }
    return null;
  }

  Future<TelegramMedia> _downloadMedia(_TelegramMediaDescriptor descriptor) async {
    const maxBytes = 20 * 1024 * 1024;
    if (descriptor.fileSize > maxBytes) {
      throw StateError('Telegram media exceeds the supported 20 MB download limit.');
    }
    final file = await _callApi('getFile', query: {'file_id': descriptor.fileId});
    final filePath = (file['file_path'] ?? '').toString();
    if (filePath.isEmpty) throw StateError('Telegram did not return a media file path.');
    final uri = Uri.https('api.telegram.org', '/file/bot$_token/$filePath');
    final response = await _httpClient.get(uri).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty ||
        response.bodyBytes.length > maxBytes) {
      throw StateError('Telegram media download failed or exceeded the size limit.');
    }
    return TelegramMedia(
      kind: descriptor.kind,
      bytes: response.bodyBytes,
      mimeType: descriptor.mimeType,
      fileName: descriptor.fileName,
      caption: descriptor.caption,
    );
  }

  Future<bool> sendVideo(String chatId, List<int> videoData, {String? caption}) async {
    if (_token.isEmpty || videoData.isEmpty) return false;
    try {
      final safeCaption = RemoteCommandPolicy.sanitizeOutboundText(
        caption ?? 'JARVIS video',
        secrets: [
          _token,
          SettingsService.instance.apiKey,
          SettingsService.instance.homeAssistantToken,
        ],
      );
      final request = http.MultipartRequest('POST', _apiUri('sendVideo'))
        ..fields['chat_id'] = chatId
        ..fields['caption'] = safeCaption
        ..files.add(http.MultipartFile.fromBytes(
          'video',
          videoData,
          filename: 'jarvis-output.mp4',
        ));
      final response = await _httpClient.send(request).timeout(const Duration(minutes: 3));
      final body = await response.stream.bytesToString();
      if (response.statusCode != 200) return false;
      final decoded = jsonDecode(body);
      return decoded is Map && decoded['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  String formatTaskResult(TaskHistoryEntry entry) {
    final icon = switch (entry.status) {
      TaskStatus.success => '✅',
      TaskStatus.cancelled => '⏹️',
      TaskStatus.failed => '❌',
    };
    final duration = entry.duration;
    final seconds = duration == null ? '' : ' in ${duration.inSeconds}s';
    return '$icon ${entry.goal}\n'
        'Status: ${entry.status.name} • ${entry.steps} step(s)$seconds';
  }
}
