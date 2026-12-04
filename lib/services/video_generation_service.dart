import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Client for a JARVIS Video Worker API adapter.
///
/// The adapter runs the selected SVD / AnimateDiff / compatible Diffusers
/// pipeline on a user-provided GPU runtime. It is deliberately separate from
/// the chat-completion API: an LLM endpoint is never treated as a video model.
class VideoGenerationService {
  VideoGenerationService._();
  static final VideoGenerationService instance = VideoGenerationService._();
  static const _vault = FlutterSecureStorage();
  static const _endpointKey = 'video_worker_endpoint';
  static const _modelKey = 'video_worker_model';
  static const _tokenKey = 'video_worker_token';
  final http.Client _client = http.Client();

  String _endpoint = '';
  String _model = 'guoyww/animatediff-motion-adapter-v1-5-2';
  String _token = '';

  String get endpoint => _endpoint;
  String get model => _model;
  bool get configured => _endpoint.isNotEmpty && _model.isNotEmpty;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _endpoint = prefs.getString(_endpointKey) ?? '';
    _model = prefs.getString(_modelKey) ?? _model;
    _token = await _vault.read(key: _tokenKey) ?? '';
  }

  Future<void> configure({required String endpoint, required String model, String? token}) async {
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null || !uri.hasAuthority || !['https', 'http'].contains(uri.scheme)) {
      throw ArgumentError('Enter a valid HTTP or HTTPS video worker URL.');
    }
    if (uri.scheme != 'https' && !['localhost', '127.0.0.1', '10.0.2.2'].contains(uri.host)) {
      throw ArgumentError('Remote video workers must use HTTPS.');
    }
    final cleanEndpoint = endpoint.trim().replaceFirst(RegExp(r'/+$'), '');
    final cleanModel = model.trim();
    if (cleanModel.isEmpty) throw ArgumentError('Choose a video model identifier.');
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_endpointKey, cleanEndpoint);
    await prefs.setString(_modelKey, cleanModel);
    if (token != null) {
      _token = token.trim();
      if (_token.isEmpty) {
        await _vault.delete(key: _tokenKey);
      } else {
        await _vault.write(key: _tokenKey, value: _token);
      }
    }
    _endpoint = cleanEndpoint;
    _model = cleanModel;
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    if (_token.isNotEmpty) 'Authorization': 'Bearer $_token',
  };

  Future<Map<String, dynamic>> _json(http.Response response) async {
    dynamic decoded;
    try { decoded = jsonDecode(response.body); } catch (_) { decoded = {'detail': response.body}; }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final detail = decoded is Map ? (decoded['detail'] ?? decoded['error'] ?? decoded['message']) : null;
      throw Exception(detail?.toString() ?? 'Video worker request failed (HTTP ${response.statusCode}).');
    }
    if (decoded is! Map) throw Exception('Video worker returned an invalid response.');
    return Map<String, dynamic>.from(decoded);
  }

  Future<Map<String, dynamic>> health() async {
    if (!configured) throw StateError('Configure a video worker endpoint and model first.');
    final response = await _client.get(Uri.parse('$_endpoint/health'), headers: _headers).timeout(const Duration(seconds: 15));
    return _json(response);
  }

  Future<Map<String, dynamic>> models() async {
    if (!configured) throw StateError('Configure a video worker endpoint and model first.');
    final response = await _client.get(Uri.parse('$_endpoint/v1/video/models'), headers: _headers).timeout(const Duration(seconds: 20));
    return _json(response);
  }

  Future<Map<String, dynamic>> submit({
    required String prompt,
    required String resolution,
    required int durationSeconds,
    required int fps,
  }) async {
    if (!configured) throw StateError('Configure a video worker endpoint and model first.');
    if (prompt.trim().isEmpty) throw ArgumentError('Enter a video prompt.');
    final response = await _client.post(
      Uri.parse('$_endpoint/v1/video/generations'),
      headers: _headers,
      body: jsonEncode({
        'model': _model,
        'prompt': prompt.trim(),
        'resolution': resolution,
        'duration_seconds': durationSeconds,
        'fps': fps,
        'output_format': 'mp4',
      }),
    ).timeout(const Duration(seconds: 30));
    return _json(response);
  }

  Future<Map<String, dynamic>> status(String id) async {
    final response = await _client.get(Uri.parse('$_endpoint/v1/video/generations/${Uri.encodeComponent(id)}'), headers: _headers).timeout(const Duration(seconds: 20));
    return _json(response);
  }

  Future<void> cancel(String id) async {
    final response = await _client.delete(Uri.parse('$_endpoint/v1/video/generations/${Uri.encodeComponent(id)}'), headers: _headers).timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Cancellation failed (HTTP ${response.statusCode}).');
    }
  }

  Future<File> download(String url) async {
    final parsed = Uri.tryParse(url);
    final uri = parsed != null && parsed.hasAuthority
        ? parsed
        : Uri.parse('$_endpoint/').resolve(url);
    final configured = Uri.parse(_endpoint);
    if (!uri.hasAuthority ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host != configured.host ||
        uri.port != configured.port) {
      throw Exception('Worker returned an invalid or cross-origin MP4 URL.');
    }
    if (uri.scheme != 'https' && !['localhost', '127.0.0.1'].contains(uri.host)) {
      throw Exception('Video download URL must use HTTPS.');
    }
    final response = await _client.get(uri, headers: _headers).timeout(const Duration(minutes: 10));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw Exception('MP4 download failed (HTTP ${response.statusCode}).');
    }
    final bytes = response.bodyBytes;
    if (bytes.length < 12 || String.fromCharCodes(bytes.sublist(4, 8)) != 'ftyp') {
      throw Exception('The generated file is not a valid MP4 container.');
    }
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/JARVIS_VIDEO_${DateTime.now().millisecondsSinceEpoch}.mp4');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  void dispose() => _client.close();
}
