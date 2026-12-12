import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android SQLite/FTS4 bridge with overlapping text chunks and local-only
/// retrieval. Non-Android hosts safely return empty results.
class LocalIndexService {
  LocalIndexService._();
  static final LocalIndexService instance = LocalIndexService._();
  static const MethodChannel _channel =
      MethodChannel('com.mokshith.jarvis/accessibility');

  static List<String> chunkText(
    String text, {
    int chunkSize = 500,
    int overlap = 80,
  }) {
    if (chunkSize < 1 || overlap < 0 || overlap >= chunkSize) {
      throw ArgumentError('Require chunkSize > overlap >= 0.');
    }
    final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (clean.isEmpty) return const [];
    if (clean.length <= chunkSize) return [clean];

    final chunks = <String>[];
    var start = 0;
    while (start < clean.length) {
      var end = (start + chunkSize).clamp(0, clean.length).toInt();
      if (end < clean.length) {
        final boundary = clean.lastIndexOf(' ', end);
        if (boundary > start + (chunkSize ~/ 2)) end = boundary;
      }
      final chunk = clean.substring(start, end).trim();
      if (chunk.isNotEmpty) chunks.add(chunk);
      if (end >= clean.length) break;
      start = (end - overlap).clamp(0, clean.length).toInt();
    }
    return chunks;
  }

  Future<int?> indexDocument({
    required String source,
    required String packageName,
    required String content,
    String title = '',
    String tags = '',
    int importance = 0,
    String sourceUri = '',
    int chunkSize = 500,
    int overlap = 80,
  }) async {
    final chunks = chunkText(content, chunkSize: chunkSize, overlap: overlap);
    if (chunks.isEmpty) return null;
    int? firstId;
    for (var i = 0; i < chunks.length; i++) {
      try {
        final value = await _channel.invokeMethod<dynamic>('indexDocument', {
          'source': source,
          'packageName': packageName,
          'content': chunks[i],
          'title': title,
          'tags': tags,
          'importance': importance,
          'sourceUri': sourceUri,
          'chunkIndex': i,
        });
        if (value is int && value > 0) firstId ??= value;
        if (value is num && value > 0) firstId ??= value.toInt();
      } on MissingPluginException {
        return null;
      } on PlatformException catch (error) {
        debugPrint('[LocalIndexService] indexDocument error: ${error.code}: ${error.message}');
        return firstId;
      }
    }
    return firstId;
  }

  Future<List<Map<String, dynamic>>> search(
    String query, {
    int limit = 8,
    String? sourceFilter,
  }) async {
    try {
      final rows = await _channel.invokeMethod<List<dynamic>>(
        'searchLocalIndex',
        {'query': query, 'limit': limit, if (sourceFilter != null) 'sourceFilter': sourceFilter},
      );
      return (rows ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (error) {
      debugPrint('[LocalIndexService] search error: ${error.code}: ${error.message}');
      return const [];
    }
  }

  Future<List<Map<String, dynamic>>> listRecent({
    int limit = 30,
    String? sourceFilter,
  }) async {
    try {
      final rows = await _channel.invokeMethod<List<dynamic>>(
        'listRecentLocalIndex',
        {'limit': limit, if (sourceFilter != null) 'sourceFilter': sourceFilter},
      );
      return (rows ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (error) {
      debugPrint('[LocalIndexService] recent list error: ${error.code}: ${error.message}');
      return const [];
    }
  }

  Future<bool> deleteById(int id) async {
    try {
      return await _channel.invokeMethod<bool>(
            'deleteLocalIndexEntry',
            {'id': id},
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('[LocalIndexService] delete error: ${error.code}: ${error.message}');
      return false;
    }
  }

  @visibleForTesting
  static String formatContextRows(
    List<Map<String, dynamic>> rows, {
    int maxChars = 2400,
  }) {
    final buffer = StringBuffer();
    for (final row in rows) {
      final title = (row['title'] ?? '').toString().trim();
      final source = (row['source'] ?? 'memory').toString();
      final tags = (row['tags'] ?? '').toString();
      final content = (row['content'] ?? '').toString().trim();
      if (content.isEmpty) continue;
      final entry = '[$source${title.isEmpty ? '' : ' · $title'}'
          '${tags.isEmpty ? '' : ' · $tags'}] $content';
      final remaining = maxChars - buffer.length;
      if (remaining <= 0) break;
      if (entry.length > remaining) {
        buffer.write(entry.substring(0, remaining));
        break;
      }
      if (buffer.isNotEmpty) buffer.writeln();
      buffer.write(entry);
    }
    return buffer.toString();
  }

  Future<String> buildContext(
    String query, {
    int limit = 5,
    int maxChars = 2400,
  }) async {
    final rows = await search(query, limit: limit);
    return formatContextRows(rows, maxChars: maxChars);
  }

  Future<Map<String, dynamic>> getStats() async {
    try {
      return Map<String, dynamic>.from(
        await _channel.invokeMapMethod<String, dynamic>('getLocalIndexStats') ??
            const {},
      );
    } on MissingPluginException {
      return const {};
    } on PlatformException catch (error) {
      debugPrint('[LocalIndexService] stats error: ${error.code}: ${error.message}');
      return const {};
    }
  }

  Future<void> clear() async {
    try {
      await _channel.invokeMethod<void>('clearLocalIndex');
    } on MissingPluginException {
      // Native index is unavailable in widget tests or non-Android hosts.
    } on PlatformException catch (error) {
      debugPrint('[LocalIndexService] clear error: ${error.code}: ${error.message}');
    }
  }

  Future<void> setSocialIndexingEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<void>(
        'setSocialIndexingEnabled',
        {'enabled': enabled},
      );
    } on MissingPluginException {
      // Native index is unavailable in tests or non-Android hosts.
    } on PlatformException catch (error) {
      debugPrint('[LocalIndexService] social indexing error: ${error.code}: ${error.message}');
    }
  }

  Future<bool> isSocialIndexingEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isSocialIndexingEnabled') ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('[LocalIndexService] social indexing state error: ${error.code}: ${error.message}');
      return false;
    }
  }
}
