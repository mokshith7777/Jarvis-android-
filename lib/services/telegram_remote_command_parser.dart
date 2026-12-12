class TelegramRemoteCommandParser {
  TelegramRemoteCommandParser._();

  static final RegExp _screenSnapshotPattern = RegExp(
    r'^(?:please\\s+)?(?:take|capture|send(?:\\s+me)?)\\s+(?:a\\s+)?(?:screen\\s*shot|snapshot(?:\\s+of\\s+(?:the\\s+)?screen)?)\\b',
    caseSensitive: false,
  );

  static bool isScreenSnapshotRequest(String input) {
    final value = input.trim().toLowerCase();
    return value == '/screenshot' ||
        value == '/snap' ||
        _screenSnapshotPattern.hasMatch(value);
  }

  static bool canRunScreenSnapshot({required bool ownerAuthorized, required bool optedIn}) =>
      ownerAuthorized && optedIn;
}
