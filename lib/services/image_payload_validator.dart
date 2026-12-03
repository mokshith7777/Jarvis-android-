import 'dart:convert';

/// Validates image payloads before sending them to a multimodal model.
class ImagePayloadValidator {
  const ImagePayloadValidator._();

  /// Returns a data URL whose MIME type is determined from the actual bytes.
  /// Existing data-URL MIME declarations are not trusted over file signatures.
  static String toDataUrl(String input, {String? declaredMimeType}) {
    final trimmed = input.trim();
    final match = RegExp(
      r'^data:(image/[a-zA-Z0-9.+-]+);base64,(.*)$',
      dotAll: true,
    ).firstMatch(trimmed);
    final encoded = (match?.group(2) ?? trimmed)
        .replaceAll(RegExp(r'\\s+'), '');
    if (encoded.isEmpty) {
      throw const FormatException('Image attachment is empty.');
    }

    late final List<int> bytes;
    try {
      bytes = base64.decode(encoded);
    } on FormatException {
      throw const FormatException('Image attachment is not valid Base64 data.');
    }
    if (bytes.length < 12) {
      throw const FormatException(
        'Image attachment is too small to be a valid image.',
      );
    }

    String? detectedMime;
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      detectedMime = 'image/jpeg';
    } else if (bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      detectedMime = 'image/png';
    } else if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      detectedMime = 'image/webp';
    }

    if (detectedMime == null) {
      throw const FormatException(
        'Unsupported or unrecognized image format. Supported formats: JPEG, PNG and WEBP.',
      );
    }

    final declared =
        (match?.group(1) ?? declaredMimeType ?? '').toLowerCase().trim();
    if (declared.isNotEmpty &&
        !const {'image/jpeg', 'image/jpg', 'image/png', 'image/webp'}
            .contains(declared)) {
      throw FormatException('Unsupported declared image MIME type: $declared.');
    }

    return 'data:$detectedMime;base64,$encoded';
  }
}
