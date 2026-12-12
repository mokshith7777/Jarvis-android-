import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';

import 'edge_tts_service.dart';
import 'settings_service.dart';

enum DuplexVoiceState { idle, wakeWordStandby, listening, thinking, speaking }

/// Voice interaction: native continuous speech-to-text for commands,
/// and high-quality studio text-to-speech for vocal responses.
class VoiceService {
  VoiceService._() {
    _initNativeSpeechChannel();
  }
  static final VoiceService instance = VoiceService._();

  static const MethodChannel _nativeSpeechChannel =
      MethodChannel('com.mokshith.jarvis/speech');
  final FlutterTts _tts = FlutterTts();

  bool _speechReady = false;
  bool _wakeWordStandby = false;
  bool _wakePhraseHeard = false;
  ValueChanged<String>? onWakeWordCommand;
  ValueChanged<String>? onDuplexCommand;
  final ValueNotifier<DuplexVoiceState> duplexState =
      ValueNotifier<DuplexVoiceState>(DuplexVoiceState.idle);
  bool _ttsReady = false;
  bool _listening = false;
  bool lastPermissionPermanentlyDenied = false;
  String? lastError;
  String? _activeOwner;
  final Map<String, void Function(String, bool, List<String>)> _ownerCallbacks = {};
  Completer<void>? _speakCompleter;

  final ValueNotifier<bool> isSpeaking = ValueNotifier<bool>(false);
  final ValueNotifier<double> soundLevel = ValueNotifier<double>(0.0);
  final ValueNotifier<bool> listeningNotifier = ValueNotifier<bool>(false);

  void Function(bool isListening)? onListeningChanged;
  void Function(String status)? onSpeechStatus;
  void Function(String words, bool isFinal, List<String> candidates)? onSpeechResult;

  bool get isListening => _listening;
  bool get isAvailable => _speechReady;

  void _setDuplexState(DuplexVoiceState value) {
    duplexState.value = value;
    final phase = switch (value) {
      DuplexVoiceState.idle || DuplexVoiceState.wakeWordStandby => 'idle',
      DuplexVoiceState.listening => 'listening',
      DuplexVoiceState.thinking => 'thinking',
      DuplexVoiceState.speaking => 'speaking',
    };
    final status = switch (value) {
      DuplexVoiceState.idle => 'STANDBY',
      DuplexVoiceState.wakeWordStandby => 'WAKE-WORD STANDBY',
      DuplexVoiceState.listening => 'LISTENING',
      DuplexVoiceState.thinking => 'THINKING',
      DuplexVoiceState.speaking => 'SPEAKING',
    };
    unawaited(FlutterOverlayWindow.shareData(jsonEncode({
      'type': 'jarvis_state', 'phase': phase, 'status': status,
    })).catchError((_) => false));
  }

  @visibleForTesting
  static List<String> splitSentenceChunks(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return const [];
    return RegExp(r'[^.!?\\n]+[.!?]*|\\n+')
        .allMatches(clean)
        .map((match) => match.group(0)!.trim())
        .where((part) => part.isNotEmpty)
        .toList(growable: false);
  }

  Future<bool> startWakeWordStandby({required ValueChanged<String> onCommand}) async {
    if (!SettingsService.instance.wakeWordEnabled) return false;
    _wakeWordStandby = true;
    _wakePhraseHeard = false;
    onWakeWordCommand = onCommand;
    _setDuplexState(DuplexVoiceState.wakeWordStandby);
    final started = await startListening(
      continuous: true,
      onResult: (words, isFinal, candidates) {
        if (!_wakeWordStandby || !isFinal) return;
        final value = words.trim();
        if (value.isEmpty) return;
        final match = RegExp(r'^(?:hey\\s+)?jarvis\\b[\\s,.:;-]*(.*)

  void _initNativeSpeechChannel() {
    _nativeSpeechChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onSpeechResult':
          final args = call.arguments as Map?;
          final text = (args?['text'] ?? '').toString();
          final isFinal = args?['isFinal'] == true;
          final candidates = (args?['candidates'] as List?)
                  ?.map((e) => e.toString())
                  .toList() ??
              (text.isNotEmpty ? [text] : <String>[]);
          if (text.isNotEmpty || candidates.isNotEmpty) {
            final callback = _activeOwner == null ? null : _ownerCallbacks[_activeOwner]; if (callback != null) callback(text, isFinal, candidates); else onSpeechResult?.call(text, isFinal, candidates);
          }
          break;
        case 'onSpeechStatus':
          final status = call.arguments.toString();
          onSpeechStatus?.call(status);
          if (status == 'listening') {
            _listening = true;
            listeningNotifier.value = true;
            onListeningChanged?.call(true);
            if (!_wakeWordStandby) _setDuplexState(DuplexVoiceState.listening);
          } else if (status == 'notListening') {
            _listening = false;
            listeningNotifier.value = false;
            onListeningChanged?.call(false);
            if (!_wakeWordStandby && !isSpeaking.value) _setDuplexState(DuplexVoiceState.idle);
          }
          break;
        case 'onSoundLevel':
          final level = (call.arguments as num?)?.toDouble() ?? 0.0;
          soundLevel.value = level;
          break;
      }
    });
  }

  Future<bool> _ensureMicPermission() async {
    try {
      var status = await Permission.microphone.status; lastPermissionPermanentlyDenied = status.isPermanentlyDenied || status.isRestricted; if (!status.isGranted && !lastPermissionPermanentlyDenied) status = await Permission.microphone.request(); lastPermissionPermanentlyDenied = status.isPermanentlyDenied || status.isRestricted; lastError = status.isGranted ? null : 'permission_denied'; return status.isGranted;
    } catch (e) {
      debugPrint('[VoiceService] Microphone permission request failed: $e');
      return false;
    }
  }

  Future<bool> initSpeech() async {
    if (!await _ensureMicPermission()) { _speechReady = false; return false; }
    try {
      final available =
          await _nativeSpeechChannel.invokeMethod<bool>('isAvailable') ?? true;
      _speechReady = available;
    } catch (e) { lastError = 'unavailable: $e'; _speechReady = false; }
    return _speechReady;
  }

  Future<void> initTts({String? voiceProfile}) async {
    final profile = voiceProfile ?? SettingsService.instance.jarvisVoice;
    try {
      switch (profile) {
        case 'friday':
          await _tts.setLanguage('en-IE');
          await _tts.setPitch(1.05);
          await _tts.setSpeechRate(0.52);
          break;
        case 'stark':
          await _tts.setLanguage('en-US');
          await _tts.setPitch(0.95);
          await _tts.setSpeechRate(0.55);
          break;
        case 'kip':
          await _tts.setLanguage('en-GB');
          await _tts.setPitch(0.78);
          await _tts.setSpeechRate(0.48);
          break;
        case 'cortana':
          await _tts.setLanguage('en-US');
          await _tts.setPitch(1.10);
          await _tts.setSpeechRate(0.52);
          break;
        case 'paul':
        default:
          await _tts.setLanguage('en-GB');
          await _tts.setPitch(0.86);
          await _tts.setSpeechRate(0.48);

          try {
            final dynamic voices = await _tts.getVoices;
            if (voices is List && voices.isNotEmpty) {
              for (final v in voices) {
                if (v is Map) {
                  final name = (v['name'] ?? '').toString().toLowerCase();
                  final locale = (v['locale'] ?? '').toString().toLowerCase();
                  if (locale.contains('en-gb') || locale.contains('en_gb')) {
                    if (name.contains('gbd') ||
                        name.contains('gbb') ||
                        name.contains('male') ||
                        name.contains('-r-') ||
                        name.contains('language') && name.contains('b')) {
                      await _tts.setVoice({
                        'name': v['name'].toString(),
                        'locale': v['locale'].toString(),
                      });
                      break;
                    }
                  }
                }
              }
            }
          } catch (_) {}
          break;
      }

      await _tts.awaitSpeakCompletion(true);

      _tts.setStartHandler(() {
        isSpeaking.value = true;
    _setDuplexState(DuplexVoiceState.speaking);
      });
      _tts.setCompletionHandler(() {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });
      _tts.setErrorHandler((_) {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });
      _tts.setCancelHandler(() {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });

      _ttsReady = true;
    } catch (_) {
      try {
        await _tts.setLanguage('en-US');
        _ttsReady = true;
      } catch (_) {
        _ttsReady = false;
      }
    }
  }

  /// Forces re-initialization of TTS with a new voice profile.
  Future<void> reconfigureVoice([String? profile]) async {
    _ttsReady = false;
    await initTts(voiceProfile: profile);
  }

  /// Starts native continuous speech recognition.
  /// [onResult] receives primary recognized words, isFinal, and N-best candidates.
  Future<bool> startListening({
    required void Function(String words, bool isFinal, List<String> candidates) onResult,
    bool continuous = true,
    bool manual = false,
    String? owner,
  }) async {
    if (!await initSpeech()) return false;
    if (owner != null) { _activeOwner = owner; _ownerCallbacks[owner] = onResult; } else { onSpeechResult = onResult; _activeOwner = null; }
    if (_listening && continuous && !manual) {
      // Already running continuous listening loop
      return true;
    }
    try {
      final started = await _nativeSpeechChannel.invokeMethod<bool>('startListening', {'continuous': continuous, 'manual': manual}) ?? false; _listening = started; listeningNotifier.value = started; onListeningChanged?.call(started); lastError = started ? null : 'native_start_failed'; if (started && !_wakeWordStandby) _setDuplexState(DuplexVoiceState.listening); return started;
    } catch (e) {
      debugPrint('[VoiceService] startListening error: $e');
      lastError = e.toString();
      _listening = false;
      listeningNotifier.value = false;
      onListeningChanged?.call(false);
      return false;
    }
  }

  /// Notifies the native audio engine that media/music playback has started
  /// so that speech recognition yields audio focus to YouTube/Spotify.
  Future<void> notifyMediaPlaybackStarted({Duration duration = const Duration(seconds: 45)}) async {
    try {
      await _nativeSpeechChannel.invokeMethod('notifyMediaStarted', {
        'durationMs': duration.inMilliseconds,
      });
    } catch (_) {}
  }

  Future<void> releaseSpeechOwner(String owner, {bool stopIfActive = true}) async { _ownerCallbacks.remove(owner); if (_activeOwner == owner) { _activeOwner = _ownerCallbacks.containsKey('jarvis') ? 'jarvis' : null; if (stopIfActive) await stopListening(); } }

  /// Stops speech recognition immediately.
  Future<void> stopListening() async {
    _listening = false;
    listeningNotifier.value = false;
    onListeningChanged?.call(false);
    if (!_wakeWordStandby && !isSpeaking.value) _setDuplexState(DuplexVoiceState.idle);
    try {
      await _nativeSpeechChannel.invokeMethod('stopListening');
    } catch (_) {}
  }

  /// Sanitizes text so speech synthesizers pronounce acronyms like Jarvis naturally
  /// instead of spelling out letters like "J dot A dot R dot V dot I dot S".
  String sanitizeForSpeech(String text) {
    return text
        .replaceAll(RegExp(r'J\.A\.R\.V\.I\.S\.?', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'\bJ\.A\.R\.V\.I\.S\b', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'J\s*\.\s*A\s*\.\s*R\s*\.\s*V\s*\.\s*I\s*\.\s*S\.?', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'\bJARVIS\b'), 'Jarvis')
        .replaceAll('*', '')
        .replaceAll('#', '')
        .replaceAll('`', '')
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
  }

  Future<void> speak(String text) async {
    final clean = sanitizeForSpeech(text);
    if (clean.isEmpty) return;

    // Temporarily pause microphone while speaking to eliminate echo and feedback
    final wasListening = _listening;
    if (wasListening) {
      await stopListening();
    }

    await stopSpeaking();
    isSpeaking.value = true;

    try {
      // 1. Try Ultra-Realistic Studio Neural Voice if enabled
      if (SettingsService.instance.useNeuralVoice) {
        try {
          final played = await EdgeTtsService.instance.speak(clean);
          if (played) {
            return;
          }
        } catch (e) {
          debugPrint('[VoiceService] Neural voice error, falling back to local TTS: $e');
        }
      }

      // 2. Fall back to local FlutterTts (offline safe)
      await initTts();
      if (!_ttsReady) {
        return;
      }
      try {
        _speakCompleter = Completer<void>();
        await _tts.speak(clean);
        // Wait for audio synthesis and speaker playback to finish completely
        await _speakCompleter?.future;
      } catch (_) {
      } finally {
        _speakCompleter = null;
      }
    } finally {
      isSpeaking.value = false;
      if (_wakeWordStandby) {
        _setDuplexState(DuplexVoiceState.wakeWordStandby);
      } else if (!SettingsService.instance.duplexModeEnabled) {
        _setDuplexState(DuplexVoiceState.idle);
      }
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await EdgeTtsService.instance.stop();
      await _tts.stop();
      isSpeaking.value = false;
      if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
        _speakCompleter!.complete();
      }
    } catch (_) {}
  }
}
, caseSensitive: false)
            .firstMatch(value);
        if (match != null) {
          final command = (match.group(1) ?? '').trim();
          if (command.isNotEmpty) {
            _wakeWordStandby = false;
            _wakePhraseHeard = false;
            unawaited(stopListening());
            _setDuplexState(DuplexVoiceState.thinking);
            onWakeWordCommand?.call(command);
          } else {
            _wakePhraseHeard = true;
            _setDuplexState(DuplexVoiceState.listening);
          }
        } else if (_wakePhraseHeard) {
          _wakeWordStandby = false;
          _wakePhraseHeard = false;
          unawaited(stopListening());
          _setDuplexState(DuplexVoiceState.thinking);
          onWakeWordCommand?.call(value);
        }
      },
    );
    if (!started) {
      _wakeWordStandby = false;
      _setDuplexState(DuplexVoiceState.idle);
    }
    return started;
  }

  Future<void> stopWakeWordStandby() async {
    _wakeWordStandby = false;
    _wakePhraseHeard = false;
    await stopListening();
    _setDuplexState(DuplexVoiceState.idle);
  }

  Future<void> listenOrBargeIn({ValueChanged<String>? onCommand}) async {
    if (isSpeaking.value) await stopSpeaking();
    final handler = onCommand ?? onDuplexCommand;
    if (handler == null) return;
    _setDuplexState(DuplexVoiceState.listening);
    await startListening(onResult: (words, isFinal, candidates) {
      if (!isFinal || words.trim().isEmpty) return;
      final command = words.trim().toLowerCase();
      if (command == 'stop' || command == "that's all") {
        unawaited(stopListening());
        _setDuplexState(DuplexVoiceState.idle);
      } else {
        _setDuplexState(DuplexVoiceState.thinking);
        handler(words.trim());
      }
    });
  }

  Future<void> speakStreaming(String text) async {
    final chunks = splitSentenceChunks(text);
    if (chunks.isEmpty) return;
    for (final chunk in chunks) {
      if (!SettingsService.instance.duplexModeEnabled && !SettingsService.instance.useNeuralVoice) {
        // Local TTS and neural TTS share the same cancellation path.
      }
      await speak(chunk);
    }
    if (SettingsService.instance.duplexModeEnabled && onDuplexCommand != null) {
      await listenOrBargeIn();
    } else if (_wakeWordStandby) {
      _setDuplexState(DuplexVoiceState.wakeWordStandby);
    } else {
      _setDuplexState(DuplexVoiceState.idle);
    }
  }

  void _initNativeSpeechChannel() {
    _nativeSpeechChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onSpeechResult':
          final args = call.arguments as Map?;
          final text = (args?['text'] ?? '').toString();
          final isFinal = args?['isFinal'] == true;
          final candidates = (args?['candidates'] as List?)
                  ?.map((e) => e.toString())
                  .toList() ??
              (text.isNotEmpty ? [text] : <String>[]);
          if (text.isNotEmpty || candidates.isNotEmpty) {
            final callback = _activeOwner == null ? null : _ownerCallbacks[_activeOwner]; if (callback != null) callback(text, isFinal, candidates); else onSpeechResult?.call(text, isFinal, candidates);
          }
          break;
        case 'onSpeechStatus':
          final status = call.arguments.toString();
          onSpeechStatus?.call(status);
          if (status == 'listening') {
            _listening = true;
            listeningNotifier.value = true;
            onListeningChanged?.call(true);
          } else if (status == 'notListening') {
            _listening = false;
            listeningNotifier.value = false;
            onListeningChanged?.call(false);
          }
          break;
        case 'onSoundLevel':
          final level = (call.arguments as num?)?.toDouble() ?? 0.0;
          soundLevel.value = level;
          break;
      }
    });
  }

  Future<bool> _ensureMicPermission() async {
    try {
      var status = await Permission.microphone.status; lastPermissionPermanentlyDenied = status.isPermanentlyDenied || status.isRestricted; if (!status.isGranted && !lastPermissionPermanentlyDenied) status = await Permission.microphone.request(); lastPermissionPermanentlyDenied = status.isPermanentlyDenied || status.isRestricted; lastError = status.isGranted ? null : 'permission_denied'; return status.isGranted;
    } catch (e) {
      debugPrint('[VoiceService] Microphone permission request failed: $e');
      return false;
    }
  }

  Future<bool> initSpeech() async {
    if (!await _ensureMicPermission()) { _speechReady = false; return false; }
    try {
      final available =
          await _nativeSpeechChannel.invokeMethod<bool>('isAvailable') ?? true;
      _speechReady = available;
    } catch (e) { lastError = 'unavailable: $e'; _speechReady = false; }
    return _speechReady;
  }

  Future<void> initTts({String? voiceProfile}) async {
    final profile = voiceProfile ?? SettingsService.instance.jarvisVoice;
    try {
      switch (profile) {
        case 'friday':
          await _tts.setLanguage('en-IE');
          await _tts.setPitch(1.05);
          await _tts.setSpeechRate(0.52);
          break;
        case 'stark':
          await _tts.setLanguage('en-US');
          await _tts.setPitch(0.95);
          await _tts.setSpeechRate(0.55);
          break;
        case 'kip':
          await _tts.setLanguage('en-GB');
          await _tts.setPitch(0.78);
          await _tts.setSpeechRate(0.48);
          break;
        case 'cortana':
          await _tts.setLanguage('en-US');
          await _tts.setPitch(1.10);
          await _tts.setSpeechRate(0.52);
          break;
        case 'paul':
        default:
          await _tts.setLanguage('en-GB');
          await _tts.setPitch(0.86);
          await _tts.setSpeechRate(0.48);

          try {
            final dynamic voices = await _tts.getVoices;
            if (voices is List && voices.isNotEmpty) {
              for (final v in voices) {
                if (v is Map) {
                  final name = (v['name'] ?? '').toString().toLowerCase();
                  final locale = (v['locale'] ?? '').toString().toLowerCase();
                  if (locale.contains('en-gb') || locale.contains('en_gb')) {
                    if (name.contains('gbd') ||
                        name.contains('gbb') ||
                        name.contains('male') ||
                        name.contains('-r-') ||
                        name.contains('language') && name.contains('b')) {
                      await _tts.setVoice({
                        'name': v['name'].toString(),
                        'locale': v['locale'].toString(),
                      });
                      break;
                    }
                  }
                }
              }
            }
          } catch (_) {}
          break;
      }

      await _tts.awaitSpeakCompletion(true);

      _tts.setStartHandler(() {
        isSpeaking.value = true;
      });
      _tts.setCompletionHandler(() {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });
      _tts.setErrorHandler((_) {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });
      _tts.setCancelHandler(() {
        isSpeaking.value = false;
        if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
          _speakCompleter!.complete();
        }
      });

      _ttsReady = true;
    } catch (_) {
      try {
        await _tts.setLanguage('en-US');
        _ttsReady = true;
      } catch (_) {
        _ttsReady = false;
      }
    }
  }

  /// Forces re-initialization of TTS with a new voice profile.
  Future<void> reconfigureVoice([String? profile]) async {
    _ttsReady = false;
    await initTts(voiceProfile: profile);
  }

  /// Starts native continuous speech recognition.
  /// [onResult] receives primary recognized words, isFinal, and N-best candidates.
  Future<bool> startListening({
    required void Function(String words, bool isFinal, List<String> candidates) onResult,
    bool continuous = true,
    bool manual = false,
    String? owner,
  }) async {
    if (!await initSpeech()) return false;
    if (owner != null) { _activeOwner = owner; _ownerCallbacks[owner] = onResult; } else { onSpeechResult = onResult; _activeOwner = null; }
    if (_listening && continuous && !manual) {
      // Already running continuous listening loop
      return true;
    }
    try {
      final started = await _nativeSpeechChannel.invokeMethod<bool>('startListening', {'continuous': continuous, 'manual': manual}) ?? false; _listening = started; listeningNotifier.value = started; onListeningChanged?.call(started); lastError = started ? null : 'native_start_failed'; return started;
    } catch (e) {
      debugPrint('[VoiceService] startListening error: $e');
      lastError = e.toString();
      _listening = false;
      listeningNotifier.value = false;
      onListeningChanged?.call(false);
      return false;
    }
  }

  /// Notifies the native audio engine that media/music playback has started
  /// so that speech recognition yields audio focus to YouTube/Spotify.
  Future<void> notifyMediaPlaybackStarted({Duration duration = const Duration(seconds: 45)}) async {
    try {
      await _nativeSpeechChannel.invokeMethod('notifyMediaStarted', {
        'durationMs': duration.inMilliseconds,
      });
    } catch (_) {}
  }

  Future<void> releaseSpeechOwner(String owner, {bool stopIfActive = true}) async { _ownerCallbacks.remove(owner); if (_activeOwner == owner) { _activeOwner = _ownerCallbacks.containsKey('jarvis') ? 'jarvis' : null; if (stopIfActive) await stopListening(); } }

  /// Stops speech recognition immediately.
  Future<void> stopListening() async {
    _listening = false;
    listeningNotifier.value = false;
    onListeningChanged?.call(false);
    try {
      await _nativeSpeechChannel.invokeMethod('stopListening');
    } catch (_) {}
  }

  /// Sanitizes text so speech synthesizers pronounce acronyms like Jarvis naturally
  /// instead of spelling out letters like "J dot A dot R dot V dot I dot S".
  String sanitizeForSpeech(String text) {
    return text
        .replaceAll(RegExp(r'J\.A\.R\.V\.I\.S\.?', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'\bJ\.A\.R\.V\.I\.S\b', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'J\s*\.\s*A\s*\.\s*R\s*\.\s*V\s*\.\s*I\s*\.\s*S\.?', caseSensitive: false), 'Jarvis')
        .replaceAll(RegExp(r'\bJARVIS\b'), 'Jarvis')
        .replaceAll('*', '')
        .replaceAll('#', '')
        .replaceAll('`', '')
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
  }

  Future<void> speak(String text) async {
    final clean = sanitizeForSpeech(text);
    if (clean.isEmpty) return;

    // Temporarily pause microphone while speaking to eliminate echo and feedback
    final wasListening = _listening;
    if (wasListening) {
      await stopListening();
    }

    await stopSpeaking();
    isSpeaking.value = true;

    try {
      // 1. Try Ultra-Realistic Studio Neural Voice if enabled
      if (SettingsService.instance.useNeuralVoice) {
        try {
          final played = await EdgeTtsService.instance.speak(clean);
          if (played) {
            return;
          }
        } catch (e) {
          debugPrint('[VoiceService] Neural voice error, falling back to local TTS: $e');
        }
      }

      // 2. Fall back to local FlutterTts (offline safe)
      await initTts();
      if (!_ttsReady) {
        return;
      }
      try {
        _speakCompleter = Completer<void>();
        await _tts.speak(clean);
        // Wait for audio synthesis and speaker playback to finish completely
        await _speakCompleter?.future;
      } catch (_) {
      } finally {
        _speakCompleter = null;
      }
    } finally {
      isSpeaking.value = false;
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await EdgeTtsService.instance.stop();
      await _tts.stop();
      isSpeaking.value = false;
      if (_speakCompleter != null && !_speakCompleter!.isCompleted) {
        _speakCompleter!.complete();
      }
    } catch (_) {}
  }
}
