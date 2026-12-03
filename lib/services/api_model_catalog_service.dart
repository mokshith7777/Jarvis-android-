import 'dart:convert';

import 'package:http/http.dart' as http;

import 'settings_service.dart';

/// Discovers the models exposed by the currently configured OpenAI-compatible
/// endpoint. The catalogue is fetched on demand and is never hardcoded.
class ApiModelCatalogService {
  ApiModelCatalogService._();
  static final ApiModelCatalogService instance = ApiModelCatalogService._();

  final http.Client _client = http.Client();

  Future<List<String>> discover({bool forceRefresh = true}) async {
    final settings = SettingsService.instance;
    final base = settings.baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (base.isEmpty) throw StateError('No AI API base URL is configured.');
    final baseUri = Uri.parse(base);
    if (!baseUri.hasScheme || baseUri.host.isEmpty ||
        (baseUri.scheme != 'http' && baseUri.scheme != 'https')) {
      throw const FormatException('The configured AI base URL is invalid.');
    }

    final models = <String>[];
    final seen = <String>{};
    String? after;
    for (var page = 0; page < 100; page++) {
      final path = '${baseUri.path.replaceFirst(RegExp(r'/+$'), '')}/models';
      final uri = baseUri.replace(
        path: path,
        queryParameters: {
          'limit': '100',
          if (after != null) 'after': after,
        },
        fragment: '',
      );
      final response = await _client.get(uri, headers: {
        'Accept': 'application/json',
        if (settings.apiKey.isNotEmpty)
          'Authorization': 'Bearer ${settings.apiKey}',
      }).timeout(const Duration(seconds: 25));
      if (response.statusCode != 200) {
        throw StateError('Model discovery failed (HTTP ${response.statusCode}). Verify the configured provider, API key and model-list access.');
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map || decoded['data'] is! List) {
        throw const FormatException('The provider returned an unsupported model catalogue format.');
      }
      final rows = decoded['data'] as List;
      for (final row in rows) {
        if (row is! Map) continue;
        final id = (row['id'] ?? '').toString().trim();
        if (id.isNotEmpty && seen.add(id)) models.add(id);
      }
      if (decoded['has_more'] != true || rows.isEmpty) break;
      final last = rows.last;
      final next = decoded['last_id']?.toString() ??
          (last is Map ? last['id']?.toString() : null);
      if (next == null || next.isEmpty || next == after) break;
      after = next;
    }
    if (models.isEmpty) {
      throw StateError('The configured API key returned no available models.');
    }
    models.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return List.unmodifiable(models);
  }
}
