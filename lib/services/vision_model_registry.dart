import 'dart:convert';

import 'package:http/http.dart' as http;

/// A chat model whose image-input support was explicitly advertised by
/// OmniRoute's live model catalog.
class VisionModelCandidate {
  const VisionModelCandidate(this.id);

  final String id;
}

/// Discovers image-capable chat models from OmniRoute. Model names are never
/// used to infer capabilities: only capabilities.vision == true is accepted.
class VisionModelRegistry {
  VisionModelRegistry._({http.Client? client})
      : _client = client ?? http.Client();

  factory VisionModelRegistry.forTesting({required http.Client client}) =>
      VisionModelRegistry._(client: client);

  static final VisionModelRegistry instance = VisionModelRegistry._();

  final http.Client _client;
  static const Duration _cacheDuration = Duration(minutes: 5);

  String? _cachedBaseUrl;
  String? _cachedApiKey;
  DateTime? _cachedAt;
  List<VisionModelCandidate> _cachedCandidates = const [];

  /// Returns candidates ordered with [preferredModel] first when it is
  /// explicitly present in the live vision-capable chat catalog.
  Future<List<VisionModelCandidate>> discover({
    required String baseUrl,
    required String apiKey,
    String? preferredModel,
    bool forceRefresh = false,
  }) async {
    final normalizedBase = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (normalizedBase.isEmpty) {
      throw Exception('Configure the OmniRoute /v1 base URL before image analysis.');
    }

    final now = DateTime.now();
    final isFresh = !forceRefresh &&
        _cachedBaseUrl == normalizedBase &&
        _cachedApiKey == apiKey &&
        _cachedAt != null &&
        now.difference(_cachedAt!) < _cacheDuration;
    if (!isFresh) {
      final candidates = <VisionModelCandidate>[];
      final seen = <String>{};
      String? after;
      for (var page = 0; page < 10; page++) {
        final response = await _client.get(
          _modelsUri(normalizedBase, after: after),
          headers: {
            'Accept': 'application/json',
            if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
          },
        ).timeout(const Duration(seconds: 15));

        if (response.statusCode != 200) {
          throw Exception(
            'OmniRoute model discovery failed (HTTP ${response.statusCode}). '
            'Check the gateway URL, API key and /v1/models access.',
          );
        }

        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is! Map || decoded['data'] is! List) {
          throw const FormatException(
            'OmniRoute /v1/models returned an unexpected catalog format.',
          );
        }

        final rows = decoded['data'] as List;
        for (final item in rows) {
          if (item is! Map) continue;
          final id = (item['id'] ?? '').toString().trim();
          final type = (item['type'] ?? '').toString().trim().toLowerCase();
          final capabilities = item['capabilities'];
          // OmniRoute treats rows without a type as chat models. Any explicit
          // non-chat type is excluded because image-generation/embedding models
          // cannot be sent to /chat/completions.
          if (id.isEmpty || (type.isNotEmpty && type != 'chat')) continue;
          if (capabilities is! Map || capabilities['vision'] != true) continue;
          if (seen.add(id)) candidates.add(VisionModelCandidate(id));
        }

        if (decoded['has_more'] != true || rows.isEmpty) break;
        final lastRow = rows.last;
        final nextAfter = decoded['last_id']?.toString() ??
            (lastRow is Map ? lastRow['id']?.toString() : null);
        if (nextAfter == null || nextAfter.isEmpty || nextAfter == after) break;
        after = nextAfter;
      }

      _cachedBaseUrl = normalizedBase;
      _cachedApiKey = apiKey;
      _cachedAt = now;
      _cachedCandidates = List.unmodifiable(candidates);
    }

    final ordered = List<VisionModelCandidate>.from(_cachedCandidates);
    final preferred = preferredModel?.trim() ?? '';
    if (preferred.isNotEmpty) {
      final index = ordered.indexWhere((candidate) => candidate.id == preferred);
      if (index > 0) {
        final selected = ordered.removeAt(index);
        ordered.insert(0, selected);
      }
    }
    if (ordered.isEmpty) {
      throw const FormatException(
        'OmniRoute /v1/models did not advertise any chat model with '
        'capabilities.vision=true. No model was selected by name or guesswork.',
      );
    }
    return List.unmodifiable(ordered);
  }

  static Uri _modelsUri(String baseUrl, {String? after}) {
    final base = Uri.parse(baseUrl);
    if (!base.hasScheme || base.host.isEmpty) {
      throw const FormatException('OmniRoute base URL must be an absolute HTTP(S) URL.');
    }
    if (base.scheme != 'http' && base.scheme != 'https') {
      throw const FormatException('OmniRoute base URL must use HTTP or HTTPS.');
    }
    final path = base.path.replaceFirst(RegExp(r'/+$'), '');
    return base.replace(
      path: '${path.isEmpty ? '' : path}/models',
      queryParameters: {
        'capability': 'vision',
        'kind': 'chat',
        'limit': '100',
        if (after != null && after.isNotEmpty) 'after': after,
      },
      fragment: '',
    );
  }
}
