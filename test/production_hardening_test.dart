import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_android/services/ai_service.dart';
import 'package:jarvis_android/services/local_worker_service.dart';
import 'package:jarvis_android/services/image_payload_validator.dart';
import 'dart:convert';
import 'package:jarvis_android/services/vision_model_registry.dart';

void main() {
  group('Local backend address validation', () {
    test('accepts loopback, private LAN, and Tailscale CGNAT', () {
      for (final url in [
        'http://localhost:9000/v1',
        'http://127.0.0.1:9000/v1',
        'http://10.2.3.4:9000/v1',
        'http://172.16.0.1:9000/v1',
        'http://172.31.255.254:9000/v1',
        'http://192.168.1.20:9000/v1',
        'http://100.64.0.1:9000/v1',
        'http://100.127.255.254:9000/v1',
        'http://jarvis-device.local:9000/v1',
        'http://device.tailnet.ts.net:9000/v1',
        'http://[::1]:9000/v1',
      ]) {
        expect(
          AiService.isLocalBackendConfig(provider: 'custom', baseUrl: url),
          isTrue,
          reason: url,
        );
      }
    });

    test('rejects public addresses and non-Tailscale 100/8 addresses', () {
      for (final url in [
        'https://api.example.com/v1',
        'http://8.8.8.8:9000/v1',
        'http://172.15.255.255:9000/v1',
        'http://172.32.0.1:9000/v1',
        'http://100.63.255.255:9000/v1',
        'http://100.128.0.1:9000/v1',
        'http://100.10.0.1:9000/v1',
      ]) {
        expect(
          AiService.isLocalBackendConfig(provider: 'custom', baseUrl: url),
          isFalse,
          reason: url,
        );
      }
    });

    test('explicit local providers and privacy mode remain local', () {
      expect(
        AiService.isLocalBackendConfig(
          provider: 'jarvis_local',
          baseUrl: 'https://remote.example',
        ),
        isTrue,
      );
      expect(
        AiService.isLocalBackendConfig(
          provider: 'ollama',
          baseUrl: 'https://remote.example',
        ),
        isTrue,
      );
      expect(
        AiService.isLocalBackendConfig(
          provider: 'custom',
          baseUrl: 'https://remote.example',
          localFirstPrivacyMode: true,
        ),
        isTrue,
      );
    });
  });

  group('Local worker error parsing', () {
    test('uses API detail and appends HTTP status', () async {
      final service = LocalWorkerService.forTesting(
        client: MockClient((request) async => http.Response(
          '{"detail":"Model is not configured"}',
          503,
        )),
        baseUrl: 'http://127.0.0.1:9000',
      );
      await expectLater(
        service.browse('test'),
        throwsA(predicate((error) =>
            error.toString().contains('Model is not configured (HTTP 503)'))),
      );
    });

    test('handles malformed error JSON without crashing the parser', () async {
      final service = LocalWorkerService.forTesting(
        client: MockClient((request) async =>
            http.Response('upstream unavailable', 502)),
        baseUrl: 'http://127.0.0.1:9000',
      );
      await expectLater(
        service.health(),
        throwsA(predicate((error) =>
            error.toString().contains('upstream unavailable (HTTP 502)'))),
      );
    });
  });
  group('Multimodal image payload validation', () {
    test('detects JPEG, PNG and WEBP from their byte signatures', () {
      final jpeg = <int>[0xFF, 0xD8, 0xFF, ...List<int>.filled(12, 0)];
      final png = <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        ...List<int>.filled(8, 0),
      ];
      final webp = <int>[
        0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
      ];

      expect(
        ImagePayloadValidator.toDataUrl(base64.encode(jpeg)),
        startsWith('data:image/jpeg;base64,'),
      );
      expect(
        ImagePayloadValidator.toDataUrl(base64.encode(png)),
        startsWith('data:image/png;base64,'),
      );
      expect(
        ImagePayloadValidator.toDataUrl(base64.encode(webp)),
        startsWith('data:image/webp;base64,'),
      );
    });

    test('uses detected MIME when a data URL declares the wrong image type', () {
      final png = <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        ...List<int>.filled(8, 0),
      ];
      final input = 'data:image/jpeg;base64,${base64.encode(png)}';
      expect(
        ImagePayloadValidator.toDataUrl(input),
        startsWith('data:image/png;base64,'),
      );
    });

    test('rejects malformed and unsupported image payloads', () {
      expect(
        () => ImagePayloadValidator.toDataUrl('not-base64'),
        throwsFormatException,
      );
      expect(
        () => ImagePayloadValidator.toDataUrl(
          base64.encode(List<int>.filled(16, 0)),
        ),
        throwsFormatException,
      );
    });
  });

  group('OmniRoute verified vision model discovery', () {
    test('accepts only chat models with explicit capabilities.vision true', () async {
      final registry = VisionModelRegistry.forTesting(
        client: MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/v1/models');
          expect(request.url.queryParameters['capability'], 'vision');
          expect(request.url.queryParameters['kind'], 'chat');
          return http.Response(jsonEncode({
            'object': 'list',
            'data': [
              {'id': 'provider/text-only', 'type': 'chat', 'capabilities': {'vision': false}},
              {'id': 'provider/unknown', 'type': 'chat'},
              {'id': 'provider/vision-chat', 'type': 'chat', 'capabilities': {'vision': true}},
              {'id': 'provider/image-generation', 'type': 'image', 'capabilities': {'vision': true}},
              {'id': 'provider/vision-chat', 'type': 'chat', 'capabilities': {'vision': true}},
              {'id': 'provider/legacy-chat', 'capabilities': {'vision': true}},
            ],
          }), 200);
        }),
      );

      final models = await registry.discover(
        baseUrl: 'http://127.0.0.1:20128/v1',
        apiKey: 'test-key',
        preferredModel: 'provider/legacy-chat',
      );

      expect(
        models.map((model) => model.id).toList(),
        ['provider/legacy-chat', 'provider/vision-chat'],
      );
    });

    test('does not infer vision from model names or missing capability metadata', () async {
      final registry = VisionModelRegistry.forTesting(
        client: MockClient((_) async => http.Response(jsonEncode({
          'data': [
            {'id': 'provider/vision-pro-max', 'type': 'chat'},
            {'id': 'provider/unknown', 'type': 'chat', 'capabilities': {}},
          ],
        }), 200)),
      );

      await expectLater(
        registry.discover(
          baseUrl: 'http://127.0.0.1:20128/v1',
          apiKey: '',
        ),
        throwsFormatException,
      );
    });

    test('rejects malformed catalog responses', () async {
      final registry = VisionModelRegistry.forTesting(
        client: MockClient((_) async => http.Response('[]', 200)),
      );

      await expectLater(
        registry.discover(
          baseUrl: 'http://127.0.0.1:20128/v1',
          apiKey: '',
        ),
        throwsFormatException,
      );
    });
  });

}
