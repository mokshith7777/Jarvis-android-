class TelegramRemoteCommandParser {
  TelegramRemoteCommandParser._();

  static final RegExp _slashSnapshot = RegExp(
    r'^/(?:screenshot|snap|ss)(?:@\w+)?(?:\s|$)',
    caseSensitive: false,
  );
  static final RegExp _snapshotPhrase = RegExp(
    r'\b(?:screenshot|screen\s*shot|screen\s+snapshot|snapshot\s+of\s+(?:the\s+)?screen|ss)\b',
    caseSensitive: false,
  );
  static final RegExp _questionOrDefinition = RegExp(
    r"^(?:what(?:\s+is|'s)|define|explain|how\s+does)\b",
    caseSensitive: false,
  );

  static bool isScreenSnapshotRequest(String input) {
    final value = input.trim();
    if (value.isEmpty) return false;
    if (_slashSnapshot.hasMatch(value)) return true;
    if (_questionOrDefinition.hasMatch(value)) return false;
    if (RegExp(r'^(?:screenshot|screen\\s*shot|screen snapshot|snapshot of the screen|ss)[.!]?
    if (RegExp(r'^ss[.!]?$', caseSensitive: false).hasMatch(value)) return true;
    return RegExp(
      r'\b(?:please|jarvis|take|capture|send|get|show|give|grab|share)\b',
      caseSensitive: false,
    ).hasMatch(value);
  }

  static bool canRunScreenSnapshot({required bool ownerAuthorized, required bool optedIn}) =>
      ownerAuthorized && optedIn;
}
, caseSensitive: false).hasMatch(value)) return true;
    if (!_snapshotPhrase.hasMatch(value)) return false;
    if (RegExp(r'^ss[.!]?$', caseSensitive: false).hasMatch(value)) return true;
    return RegExp(
      r'\b(?:please|jarvis|take|capture|send|get|show|give|grab|share)\b',
      caseSensitive: false,
    ).hasMatch(value);
  }

  static bool canRunScreenSnapshot({required bool ownerAuthorized, required bool optedIn}) =>
      ownerAuthorized && optedIn;
}
