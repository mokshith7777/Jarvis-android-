/// Central policy for commands and data crossing the Telegram remote boundary.
class RemoteCommandPolicy {
  RemoteCommandPolicy._();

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
    required String ownerChatId,
    required Iterable<String> allowedChatIds,
  }) {
    if (!isPrivateSelfChat(
      chatId: chatId,
      chatType: chatType,
      senderId: senderId,
    )) {
      return false;
    }

    return (ownerChatId.isNotEmpty && chatId == ownerChatId) ||
        allowedChatIds.contains(chatId);
  }

  /// Returns a user-safe explanation when an operation must be initiated on
  /// the Android device rather than through Telegram.
  static String? localOnlyReason(String command) {
    final value = command.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (value.isEmpty) return null;

    // Read-only status requests are safe to answer remotely. If a status
    // request also contains an action verb, the device-local policy below
    // still blocks it.
    const deviceActionVerbs = [
      'enable',
      'disable',
      'start',
      'stop',
      'turn on',
      'turn off',
      'grant',
      'revoke',
      'change',
      'request',
      'capture',
      'record',
      'open',
      'activate',
      'take',
      'scan',
    ];
    final isReadOnlyStatusQuery = value.contains('status') &&
        !deviceActionVerbs.any(
          (verb) => RegExp(r'\b' + RegExp.escape(verb) + r'\b')
              .hasMatch(value),
        );
    final mentionsDeviceControl =
        value.contains('microphone') ||
        RegExp(r'\bmic\b').hasMatch(value) ||
        value.contains('camera') ||
        value.contains('permission') ||
        value.contains('sound radar');
    if (isReadOnlyStatusQuery && mentionsDeviceControl) return null;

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
