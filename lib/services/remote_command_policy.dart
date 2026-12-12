/// Central policy for commands and data crossing the Telegram remote boundary.
class RemoteCommandPolicy {
  RemoteCommandPolicy._();

  static const Map<String, String> telegramCommandDescriptions = {
    'start': 'Start the bridge or run /start TASK',
    'jarvis': 'Post a notification to open the Android JARVIS agent',
    'sentry': 'Arm, disarm or check SENTRY status on the paired Android device',
    'screenshot': 'Send an owner-requested screen snapshot when device opt-in is enabled',
    'snap': 'Alias for /screenshot',
    'model': 'Show or switch the active AI provider and model',
    'pair': 'Pair this private chat using the app code',
    'status': 'Show agent, battery and model status',
    'pause': 'Pause the active task',
    'resume': 'Resume the active task',
    'stop': 'Stop the active task',
    'battery': 'Show battery level and charging state',
    'tokens': 'Show provider-reported token usage',
    'approve': 'Approve a pending action using its token',
    'reject': 'Reject a pending action using its token',
    'help': 'Show bridge commands',
  };

  static final List<String> supportedTelegramCommands =
      telegramCommandDescriptions.keys.toList();

  static bool isSupportedTelegramCommand(String command) =>
      supportedTelegramCommands.contains(
        command.toLowerCase().trim().replaceFirst(RegExp(r'^/'), ''),
      );

  static bool isSupportedMediaMimeType(String mimeType) {
    final value = mimeType.toLowerCase().trim();
    return value.startsWith('image/') || value.startsWith('video/');
  }

  static bool isPrivateSelfChat({
    required String chatId,
    required String chatType,
    required String senderId,
  }) {
    return chatType == 'private' &&
        chatId.isNotEmpty &&
        senderId.isNotEmpty &&
        chatId == senderId;
  }

  static bool isAuthorizedPrivateSender({
    required String chatId,
    required String chatType,
    required String senderId,
    required String allowedOwnerTelegramId,
  }) {
    if (chatType != 'private' ||
        chatId.isEmpty ||
        senderId.isEmpty ||
        allowedOwnerTelegramId.isEmpty) {
      return false;
    }
    // Telegram private-chat IDs and sender IDs must both match the paired owner.
    return senderId == allowedOwnerTelegramId &&
        chatId == allowedOwnerTelegramId;
  }

  /// Returns a user-safe explanation when an operation must be initiated on
  /// the Android device rather than through Telegram.
  static String? localOnlyReason(String command) {
    final value = command.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (value.isEmpty) return null;

    // Only a narrowly phrased, read-only status query is allowed through.
    // A status phrase cannot mask an action appended to the same command.
    final isReadOnlyStatusQuery = RegExp(
      r'^(?:(?:please\s+)?(?:show|display|get|check|what is)\s+)?(?:the\s+)?(?:my\s+)?(?:microphone|mic|camera|permission)(?:\s+permission)?\s+status[.!?]*$',
    ).hasMatch(value);
    if (isReadOnlyStatusQuery) return null;

    const microphoneActions = [
      'record audio',
      'record sound',
      'record voice',
      'record my voice',
      'capture audio',
      'audio recording',
      'voice recorder',
      'start recording',
      'stop recording',
      'start listening',
      'stop listening',
      'listen to',
      'listen for',
      'enable listening',
      'always on',
      'hands free',
      'hands-free',
      'continuous listening',
      'turn on always on',
      'enable always on',
      'activate always on',
      'start always on',
      'wake word',
      'wake-word',
      'activate wake word',
      'listen to the room',
      'what do you hear',
      'ambient sound',
      'identify this song',
      'identify music',
      'what song is playing',
      'voice capture',
      'start voice recognition',
      'stop voice listening',
      'enable microphone',
      'disable microphone',
      'turn on microphone',
      'turn off microphone',
      'start microphone',
      'microphone capture',
      'access microphone',
    ];
    final mentionsMicrophone =
        value.contains('microphone') || RegExp(r'\bmic\b').hasMatch(value);
    if (microphoneActions.any(value.contains) || mentionsMicrophone ||
        value.contains('sound radar')) {
      return 'Microphone and listening controls are device-only. Start or stop audio features directly in the JARVIS Android app.';
    }

    const cameraActions = [
      'open camera',
      'start camera',
      'activate camera',
      'turn on camera',
      'take a photo',
      'take photo',
      'take a picture',
      'take picture',
      'snap a photo',
      'capture photo',
      'capture image',
      'turn camera off',
      'turn camera on',
      'disable camera',
      'enable camera',
      'scan with camera',
      'scan qr',
      'look at this',
      'what is this',
      'scan this',
      'inspect this',
      'what do you see',
      'solve this',
      'solve equation',
      'inspect error',
      'split bill',
      'split this bill',
      'solve math',
      'analyze circuit',
      'jarvis eye',
      'optical solver',
    ];
    final mentionsCamera = value.contains('camera');
    if (cameraActions.any(value.contains) || mentionsCamera) {
      return 'Camera capture and camera-based tools must be started directly in the JARVIS Android app.';
    }

    const permissionActions = [
      'grant permission',
      'revoke permission',
      'change permission',
      'enable permission',
      'disable permission',
      'request permission',
      'open permission settings',
      'manage permissions',
      'change app permissions',
      'enable accessibility',
      'disable accessibility',
      'accessibility settings',
    ];
    if (permissionActions.any(value.contains) || value.contains('permission')) {
      return 'Android permission changes are device-only. Review and change permissions directly in Android Settings or the JARVIS app.';
    }

    return null;
  }

  /// Matches a one-time Telegram approval token to the exact pending action.
  static bool matchesApprovalToken({
    required String? expectedToken,
    required String suppliedToken,
  }) {
    return expectedToken != null &&
        expectedToken.isNotEmpty &&
        suppliedToken.isNotEmpty &&
        expectedToken == suppliedToken;
  }

  /// Redacts known configured secrets and common provider-token formats before
  /// text is sent to Telegram. This is a final output guard, not a substitute
  /// for never requesting credentials through chat.
  static String sanitizeOutboundText(
    String text, {
    Iterable<String> secrets = const [],
  }) {
    var value = text;

    final orderedSecrets = secrets
        .map((secret) => secret.trim())
        .where((secret) => secret.length >= 4)
        .toSet()
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));

    for (final secret in orderedSecrets) {
      value = value.replaceAll(secret, '[REDACTED]');
    }

    value = value.replaceAll(
      RegExp(r'https?://api\.telegram\.org/bot[^\s]+', caseSensitive: false),
      '[REDACTED TELEGRAM REQUEST]',
    );
    value = value.replaceAll(
      RegExp(r'bot[0-9]{5,}:[A-Za-z0-9_-]{20,}', caseSensitive: false),
      '[REDACTED BOT TOKEN]',
    );
    value = value.replaceAll(
      RegExp(
        r'\b(?:sk-or-v1-[A-Za-z0-9_-]{16,}|sk-[A-Za-z0-9_-]{16,}|gsk_[A-Za-z0-9_-]{16,}|nvapi-[A-Za-z0-9_-]{16,}|AIza[0-9A-Za-z_-]{20,})\b',
      ),
      '[REDACTED API KEY]',
    );
    value = value.replaceAll(
      RegExp(r'Bearer\s+[A-Za-z0-9._~+/-]{16,}', caseSensitive: false),
      'Bearer [REDACTED]',
    );
    value = value.replaceAll(
      RegExp(
        r'\b(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|client[_-]?secret)\b\s*[:=]\s*[^\s&;,]+',
        caseSensitive: false,
      ),
      '[REDACTED CREDENTIAL]',
    );
    return value;
  }
}
