import 'package:flutter/material.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Interaction mode of the home screen.
///
/// - [agent]: agent mode — tasks are executed on the device via the
///   observe → think → act loop (accessibility service required).
/// - [chat]: plain chatbot mode — messages get a conversational LLM reply,
///   no screen reading and no device actions.
/// - [jarvis]: JARVIS mode — hands-free voice-first autonomous agent & assistant
///   with live holographic Iron Man HUD animation, intelligent action/chat routing,
///   and full device control.
enum AppMode { agent, chat, jarvis }

/// Visual HUD display style for JARVIS mode.
///
/// - [arcReactor]: Arc Reactor (3D spherical consciousness core with gyroscopic armillary rings).
/// - [jarvis]: Jarvis (3D Iron Man hologram suit avatar with reactive telemetry).
enum JarvisScreenStyle { arcReactor, jarvis }

/// Selectable JARVIS neon accent palette, persisted locally.
enum JarvisAccentTheme { red, blue, green }

/// Central, observable store for all user-configurable settings.
///
/// Backed by SharedPreferences. Access via [SettingsService.instance] after
/// calling [init] once at app start.
class SettingsService extends ChangeNotifier {
  SettingsService._();
  static final SettingsService instance = SettingsService._();

  SharedPreferences? _prefs;
  static const FlutterSecureStorage _vault = FlutterSecureStorage();
  String _apiKeyCache = '';
  String _telegramTokenCache = '';
  String _homeAssistantTokenCache = '';

  bool get isReady => _prefs != null;

  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
    // Migrate the legacy single API key into the selected provider's
    // Android Keystore entry. Each provider now retains its own credential.
    final legacyApiKey = await _vault.read(key: 'ai_api_key') ??
        _prefs?.getString('ai_api_key') ?? '';
    final selectedProviderKey = _providerApiKeyStorageKey(provider);
    _apiKeyCache = await _vault.read(key: selectedProviderKey) ?? '';
    if (_apiKeyCache.isEmpty && legacyApiKey.isNotEmpty) {
      await _vault.write(key: selectedProviderKey, value: legacyApiKey);
      _apiKeyCache = legacyApiKey;
    }
    await _vault.delete(key: 'ai_api_key');
    await _prefs?.remove('ai_api_key');
    _homeAssistantTokenCache = await _vault.read(key: 'home_assistant_token') ?? '';
    if (_homeAssistantTokenCache.isEmpty) {
      _homeAssistantTokenCache = _prefs?.getString('smart_home_ha_token') ?? '';
      if (_homeAssistantTokenCache.isNotEmpty) {
        // Write secure storage first. Remove the legacy preference only after
        // the write succeeds, so an interrupted migration never loses the token.
        await _vault.write(key: 'home_assistant_token', value: _homeAssistantTokenCache);
      }
    }
    // Remove any old plaintext copy, including when secure storage already had
    // the credential from an earlier interrupted migration.
    await _prefs?.remove('smart_home_ha_token');
    _telegramTokenCache = await _vault.read(key: 'telegram_token') ?? '';
    if (_telegramTokenCache.isEmpty) {
      _telegramTokenCache = _prefs?.getString('telegram_token') ?? '';
      if (_telegramTokenCache.isNotEmpty) {
        await _vault.write(key: 'telegram_token', value: _telegramTokenCache);
        await _prefs?.remove('telegram_token');
      }
    }
    // Privacy migration: older builds defaulted to continuous microphone listening.
    // Disable that behaviour once on upgrade; users can explicitly re-enable it in Settings.
    if (_prefs?.getBool('mic_privacy_migration_v1') != true) {
      await _prefs?.setBool('jarvis_always_on', false);
      await _prefs?.setBool('mic_privacy_migration_v1', true);
    }
    // v3 migration: move the legacy DeepSeek default to local-first routing once.
    // A user-selected non-DeepSeek provider is left untouched.
    if (_prefs?.getBool('local_index_ai_provider_migration_v1') != true) {
      final savedProvider = _prefs?.getString('ai_provider');
      if (savedProvider == null || savedProvider == 'deepseek') {
        await _prefs?.setString('ai_provider', 'jarvis_local');
        await _prefs?.setString('ai_base_url', 'http://127.0.0.1:9000/v1');
        await _prefs?.setString('ai_model', 'local-vision');
      }
      await _prefs?.setBool('local_index_ai_provider_migration_v1', true);
    }
    // Migrate the former demo/index model identifier to the first real
    // llama.cpp model profile without disturbing other provider selections.
    if (_prefs?.getString('ai_provider') == 'jarvis_local' &&
        _prefs?.getString('ai_model') == 'local-vision') {
      await _prefs?.setString('ai_model', 'jarvis-local');
    }
    // Ensure system prompt is enabled so models always receive the agent action grammar
    if (_prefs?.getBool('ai_use_system_prompt') != true) {
      await _prefs?.setBool('ai_use_system_prompt', true);
    }
  }

  // ------------------------------------------------------------------
  // AI provider
  // ------------------------------------------------------------------

  /// JARVIS-branded model profiles exposed by the local llama.cpp worker.
  /// The model weights are downloaded separately into Termux storage.
  static const Map<String, ({String label, String description})> localModelProfiles = {
    'jarvis-local': (
      label: 'JARVIS Local',
      description: 'Lightweight everyday chat and basic assistance.',
    ),
    'jarvis-local-high': (
      label: 'JARVIS Local High',
      description: 'Higher-capacity general chat, coding assistance and analysis. Requires substantially more free RAM.',
    ),
  };

  /// Well-known OpenAI-compatible providers.
  static const Map<String, ({String label, String baseUrl, String model})>
  providers = {
    'jarvis_local': (
      label: 'JARVIS Local',
      baseUrl: 'http://127.0.0.1:9000/v1',
      model: 'jarvis-local',
    ),
    'deepseek': (
      label: 'DeepSeek',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-chat',
    ),
    'openai': (
      label: 'OpenAI',
      baseUrl: 'https://api.openai.com/v1',
      model: 'gpt-4o-mini',
    ),
    'gemini': (
      label: 'Google Gemini',
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
      model: 'gemini-2.0-flash',
    ),
    'openrouter': (
      label: 'OpenRouter',
      baseUrl: 'https://openrouter.ai/api/v1',
      model: 'openai/gpt-4o-mini',
    ),
    'nvidia': (
      label: 'NVIDIA NIM',
      baseUrl: 'https://integrate.api.nvidia.com/v1',
      model: 'meta/llama-3.3-70b-instruct',
    ),
    'groq': (
      label: 'Groq',
      baseUrl: 'https://api.groq.com/openai/v1',
      model: 'llama-3.3-70b-versatile',
    ),
    'ollama': (
      label: 'Ollama (local)',
      baseUrl: 'http://127.0.0.1:11434/v1',
      model: 'llama3.2',
    ),
    'custom': (label: 'Custom (OpenAI-compatible)', baseUrl: '', model: ''),
  };

  String get provider => _prefs?.getString('ai_provider') ?? 'jarvis_local';

  String _providerApiKeyStorageKey(String providerId) =>
      'ai_api_key_provider_${providerId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}';

  Future<void> setProvider(String value) async {
    if (!providers.containsKey(value)) {
      throw ArgumentError.value(value, 'value', 'Unsupported AI provider');
    }
    await _prefs?.setString('ai_provider', value);
    _apiKeyCache = await _vault.read(key: _providerApiKeyStorageKey(value)) ?? '';
    final preset = providers[value];
    if (preset != null && preset.baseUrl.isNotEmpty) {
      await _prefs?.setString('ai_base_url', preset.baseUrl);
      await _prefs?.setString('ai_model', preset.model);
    }
    notifyListeners();
    try {
      await FirebaseAnalytics.instance.logEvent(
        name: 'ai_provider_selected',
        parameters: {'provider': value},
      );
    } catch (_) {}
  }

  String get baseUrl =>
      _prefs?.getString('ai_base_url') ??
      providers[provider]?.baseUrl ??
      providers['jarvis_local']!.baseUrl;
  Future<void> setBaseUrl(String value) async {
    await _prefs?.setString('ai_base_url', value.trim());
    notifyListeners();
  }

  String get apiKey => _apiKeyCache;

  /// Saves the credential only for the currently selected provider.
  /// Secrets never enter SharedPreferences or the repository.
  Future<void> setApiKey(String value) async {
    _apiKeyCache = value.trim();
    final storageKey = _providerApiKeyStorageKey(provider);
    if (_apiKeyCache.isEmpty) {
      await _vault.delete(key: storageKey);
    } else {
      await _vault.write(key: storageKey, value: _apiKeyCache);
    }
    await _vault.delete(key: 'ai_api_key');
    await _prefs?.remove('ai_api_key');
    notifyListeners();
  }

  String get model =>
      _prefs?.getString('ai_model') ??
      providers[provider]?.model ??
      'local-vision';
  Future<void> setModel(String value) async {
    await _prefs?.setString('ai_model', value.trim());
    notifyListeners();
  }

  /// Defaults to 2048 so reasoning models (which burn completion tokens on
  /// hidden thinking before answering) still have budget left for the reply.
  int get maxTokens => _prefs?.getInt('ai_max_tokens') ?? 2048;
  Future<void> setMaxTokens(int value) async {
    await _prefs?.setInt('ai_max_tokens', value.clamp(128, 16384));
    notifyListeners();
  }

  double get temperature => _prefs?.getDouble('ai_temperature') ?? 0.2;
  Future<void> setTemperature(double value) async {
    await _prefs?.setDouble('ai_temperature', value.clamp(0.0, 2.0));
    notifyListeners();
  }

  bool get useSystemPrompt => _prefs?.getBool('ai_use_system_prompt') ?? true;
  Future<void> setUseSystemPrompt(bool value) async {
    await _prefs?.setBool('ai_use_system_prompt', value);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Agent loop
  // ------------------------------------------------------------------

  int get maxSteps => _prefs?.getInt('agent_max_steps') ?? 15;
  Future<void> setMaxSteps(int value) async {
    await _prefs?.setInt('agent_max_steps', value.clamp(3, 40));
    notifyListeners();
  }

  /// Delay between loop iterations, lets the UI settle after each action.
  int get stepDelayMs => _prefs?.getInt('agent_step_delay_ms') ?? 1200;
  Future<void> setStepDelayMs(int value) async {
    await _prefs?.setInt('agent_step_delay_ms', value.clamp(200, 10000));
    notifyListeners();
  }

  bool get skillsEnabled => _prefs?.getBool('agent_skills_enabled') ?? true;
  Future<void> setSkillsEnabled(bool value) async {
    await _prefs?.setBool('agent_skills_enabled', value);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Telegram
  // ------------------------------------------------------------------

  bool get telegramEnabled => _prefs?.getBool('telegram_enabled') ?? false;
  Future<void> setTelegramEnabled(bool value) async {
    await _prefs?.setBool('telegram_enabled', value);
    notifyListeners();
  }

  String get telegramToken => _telegramTokenCache;
  Future<void> setTelegramToken(String value) async {
    _telegramTokenCache = value.trim();
    if (_telegramTokenCache.isEmpty) {
      await _vault.delete(key: 'telegram_token');
    } else {
      await _vault.write(key: 'telegram_token', value: _telegramTokenCache);
    }
    await _prefs?.remove('telegram_token');
    notifyListeners();
  }

  /// Private chat IDs explicitly allowed to control the device. Group chats
  /// are never authorized; pair an owner or add a private chat ID.
  List<String> get telegramAllowedChats =>
      _prefs?.getStringList('telegram_allowed_chats') ?? const [];
  Future<void> setTelegramAllowedChats(List<String> value) async {
    await _prefs?.setStringList('telegram_allowed_chats', value);
    notifyListeners();
  }

  String get telegramOwnerChatId =>
      _prefs?.getString('telegram_owner_chat') ?? '';
  Future<void> setTelegramOwnerChatId(String value) async {
    await _prefs?.setString('telegram_owner_chat', value.trim());
    notifyListeners();
  }

  int get telegramUpdateOffset => _prefs?.getInt('telegram_offset') ?? 0;
  Future<void> setTelegramUpdateOffset(int value) async {
    await _prefs?.setInt('telegram_offset', value);
  }

  // ------------------------------------------------------------------
  // ------------------------------------------------------------------
  // Interaction mode
  // ------------------------------------------------------------------

  /// Whether the home screen sends messages to the agent loop
  /// ([AppMode.agent]), treats them as plain conversation
  /// ([AppMode.chat]), or enters voice-first hands-free ([AppMode.jarvis]).
  AppMode get appMode {
    final raw = _prefs?.getString('ui_app_mode') ?? 'agent';
    if (raw == 'genie') return AppMode.agent;
    return AppMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => AppMode.agent,
    );
  }

  Future<void> setAppMode(AppMode mode) async {
    await _prefs?.setString('ui_app_mode', mode.name);
    notifyListeners();
  }

  // Appearance, voice & onboarding
  // ------------------------------------------------------------------

  /// Persisted application-wide neon accent palette.
  JarvisAccentTheme get accentTheme {
    final raw = _prefs?.getString('ui_accent_theme') ?? 'red';
    return JarvisAccentTheme.values.firstWhere(
      (value) => value.name == raw,
      orElse: () => JarvisAccentTheme.red,
    );
  }

  Future<void> setAccentTheme(JarvisAccentTheme value) async {
    await _prefs?.setString('ui_accent_theme', value.name);
    notifyListeners();
  }

  /// Visual HUD display style for JARVIS mode.
  /// Options: [JarvisScreenStyle.arcReactor] ("Arc Reactor"), [JarvisScreenStyle.jarvis] ("Jarvis").
  JarvisScreenStyle get jarvisScreenStyle {
    final raw = _prefs?.getString('jarvis_screen_style') ?? 'arcReactor';
    return JarvisScreenStyle.values.firstWhere(
      (s) => s.name == raw,
      orElse: () => JarvisScreenStyle.arcReactor,
    );
  }

  Future<void> setJarvisScreenStyle(JarvisScreenStyle value) async {
    await _prefs?.setString('jarvis_screen_style', value.name);
    notifyListeners();
  }

  /// Whether JARVIS listens continuously like Google Home without tapping.
  // Retained for backwards compatibility with older settings data. The
  // runtime always reports false and clears stale opt-in values.
  bool get jarvisAlwaysOn => false;
  Future<void> setJarvisAlwaysOn(bool value) async {
    await _prefs?.setBool('jarvis_always_on', false);
    notifyListeners();
  }

  /// Remote screen snapshots are disabled until the device owner opts in.
  bool get remoteScreenshotEnabled =>
      _prefs?.getBool('remote_screenshot_enabled') ?? false;
  Future<void> setRemoteScreenshotEnabled(bool value) async {
    await _prefs?.setBool('remote_screenshot_enabled', value);
    notifyListeners();
  }

  bool get includePublicHolidays =>
      _prefs?.getBool('calendar_include_public_holidays') ?? true;
  Future<void> setIncludePublicHolidays(bool value) async {
    await _prefs?.setBool('calendar_include_public_holidays', value);
    notifyListeners();
  }

  String get calendarHolidayRegion =>
      _prefs?.getString('calendar_holiday_region') ?? 'IN';
  Future<void> setCalendarHolidayRegion(String value) async {
    await _prefs?.setString('calendar_holiday_region', value.toUpperCase());
    notifyListeners();
  }

  bool get wakeWordEnabled => _prefs?.getBool('wake_word_enabled') ?? false;
  Future<void> setWakeWordEnabled(bool value) async {
    await _prefs?.setBool('wake_word_enabled', value);
    notifyListeners();
  }

  bool get duplexModeEnabled => _prefs?.getBool('duplex_mode_enabled') ?? false;
  Future<void> setDuplexModeEnabled(bool value) async {
    await _prefs?.setBool('duplex_mode_enabled', value);
    notifyListeners();
  }

  bool get notificationAutomationEnabled =>
      _prefs?.getBool('notification_automation_enabled') ?? false;
  Future<void> setNotificationAutomationEnabled(bool value) async {
    await _prefs?.setBool('notification_automation_enabled', value);
    notifyListeners();
  }

  /// Voice profile: 'paul' (British Jarvis), 'friday' (Irish), 'stark' (US), 'kip' (Deep), 'cortana' (Smooth).
  String get jarvisVoice => _prefs?.getString('jarvis_voice') ?? 'paul';
  Future<void> setJarvisVoice(String value) async {
    await _prefs?.setString('jarvis_voice', value);
    notifyListeners();
  }

  /// Studio Neural Voice (Edge-TTS) for ultra-realistic human speech.
  /// Defaults to en-GB-RyanNeural (Paul Bettany British JARVIS style).
  String get jarvisNeuralVoice =>
      _prefs?.getString('jarvis_neural_voice') ?? 'en-GB-RyanNeural';
  Future<void> setJarvisNeuralVoice(String value) async {
    await _prefs?.setString('jarvis_neural_voice', value);
    notifyListeners();
  }

  /// Whether to prioritize ultra-realistic neural human voices over offline TTS.
  bool get useNeuralVoice =>
      _prefs?.getBool('jarvis_use_neural_voice') ?? true;
  Future<void> setUseNeuralVoice(bool value) async {
    await _prefs?.setBool('jarvis_use_neural_voice', value);
    notifyListeners();
  }

  /// Self-evolving skills & workflows like Hermes Agent.
  bool get jarvisWorkflowsEnabled =>
      _prefs?.getBool('jarvis_workflows_enabled') ?? true;
  Future<void> setJarvisWorkflowsEnabled(bool value) async {
    await _prefs?.setBool('jarvis_workflows_enabled', value);
    notifyListeners();
  }

  /// Local-First Privacy Mode: routes chat to the loopback-only JARVIS
  /// Termux worker (127.0.0.1:9000), which runs llama.cpp with local GGUF
  /// weights. Offline voice synthesis is selected separately.
  bool get localFirstPrivacyMode =>
      _prefs?.getBool('local_first_privacy_mode') ?? false;
  Future<void> setLocalFirstPrivacyMode(bool value) async {
    await _prefs?.setBool('local_first_privacy_mode', value);
    if (value) {
      await setProvider('jarvis_local');
      await setUseNeuralVoice(false);
    }
    notifyListeners();
  }

  /// Permission system: prompts for explicit confirmation before high-risk operations
  /// (e.g. sending messages, placing calls, deleting data, purchases).
  bool get confirmRiskyActions =>
      _prefs?.getBool('confirm_risky_actions') ?? true;
  Future<void> setConfirmRiskyActions(bool value) async {
    await _prefs?.setBool('confirm_risky_actions', value);
    notifyListeners();
  }

  ThemeMode get themeMode {
    final raw = _prefs?.getString('ui_theme_mode') ?? 'system';
    return ThemeMode.values.firstWhere(
      (m) => m.name == raw,
      orElse: () => ThemeMode.system,
    );
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await _prefs?.setString('ui_theme_mode', mode.name);
    notifyListeners();
  }

  bool get onboardingComplete =>
      _prefs?.getBool('onboarding_complete') ?? false;
  Future<void> setOnboardingComplete(bool value) async {
    await _prefs?.setBool('onboarding_complete', value);
    notifyListeners();
  }

  /// Whether the assistant should speak results aloud via TTS.
  bool get voiceFeedback => _prefs?.getBool('voice_feedback') ?? false;
  Future<void> setVoiceFeedback(bool value) async {
    await _prefs?.setBool('voice_feedback', value);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Advanced Features: Smart Home, Commute, Jarvis Eye, Macro Recorder
  // ------------------------------------------------------------------

  /// Smart Home / Home Assistant URL (e.g. http://192.168.1.100:8123)
  String get homeAssistantUrl =>
      _prefs?.getString('smart_home_ha_url') ?? 'http://homeassistant.local:8123';
  Future<void> setHomeAssistantUrl(String value) async {
    await _prefs?.setString('smart_home_ha_url', value.trim());
    notifyListeners();
  }

  /// Home Assistant Long-Lived Access Token
  String get homeAssistantToken => _homeAssistantTokenCache;
  Future<void> setHomeAssistantToken(String value) async {
    _homeAssistantTokenCache = value.trim();
    if (_homeAssistantTokenCache.isEmpty) {
      await _vault.delete(key: 'home_assistant_token');
    } else {
      await _vault.write(
        key: 'home_assistant_token',
        value: _homeAssistantTokenCache,
      );
    }
    // Clean up any stale legacy value regardless of whether the new value is set.
    await _prefs?.remove('smart_home_ha_token');
    notifyListeners();
  }

  /// Whether Smart Home integration is enabled
  bool get smartHomeEnabled =>
      _prefs?.getBool('smart_home_enabled') ?? true;
  Future<void> setSmartHomeEnabled(bool value) async {
    await _prefs?.setBool('smart_home_enabled', value);
    notifyListeners();
  }

  /// Default Smart Home entity ID (e.g. light.living_room)
  String get smartHomeDefaultEntity =>
      _prefs?.getString('smart_home_default_entity') ?? 'light.living_room';
  Future<void> setSmartHomeDefaultEntity(String value) async {
    await _prefs?.setString('smart_home_default_entity', value.trim());
    notifyListeners();
  }

  /// Commute: Home address / origin
  String get commuteHomeAddress =>
      _prefs?.getString('commute_home_address') ?? 'Downtown';
  Future<void> setCommuteHomeAddress(String value) async {
    await _prefs?.setString('commute_home_address', value.trim());
    notifyListeners();
  }

  /// Commute: Work / standard destination address
  String get commuteWorkAddress =>
      _prefs?.getString('commute_work_address') ?? 'Tech Park';
  Future<void> setCommuteWorkAddress(String value) async {
    await _prefs?.setString('commute_work_address', value.trim());
    notifyListeners();
  }

  /// Commute travel mode: 'driving', 'transit', 'walking', 'cycling'
  String get commuteMode =>
      _prefs?.getString('commute_mode') ?? 'driving';
  Future<void> setCommuteMode(String value) async {
    await _prefs?.setString('commute_mode', value);
    notifyListeners();
  }

  /// Proactive Commute & Traffic warnings before meetings
  bool get proactiveCommuteEnabled =>
      _prefs?.getBool('proactive_commute_enabled') ?? true;
  Future<void> setProactiveCommuteEnabled(bool value) async {
    await _prefs?.setBool('proactive_commute_enabled', value);
    notifyListeners();
  }

  /// Jarvis Eye Multimodal Camera Perception
  bool get jarvisEyeEnabled =>
      _prefs?.getBool('jarvis_eye_enabled') ?? true;
  Future<void> setJarvisEyeEnabled(bool value) async {
    await _prefs?.setBool('jarvis_eye_enabled', value);
    notifyListeners();
  }

  /// Autonomous Macro Recorder
  bool get macroRecorderEnabled =>
      _prefs?.getBool('macro_recorder_enabled') ?? true;
  Future<void> setMacroRecorderEnabled(bool value) async {
    await _prefs?.setBool('macro_recorder_enabled', value);
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Autonomous Proactive Vocalization & Scheduled Nudges
  // ------------------------------------------------------------------

  /// Master switch: whether JARVIS can speak up proactively on its own
  bool get jarvisAutoSpeakEnabled =>
      _prefs?.getBool('jarvis_auto_speak_enabled') ?? true;
  Future<void> setJarvisAutoSpeakEnabled(bool value) async {
    await _prefs?.setBool('jarvis_auto_speak_enabled', value);
    notifyListeners();
  }

  /// Whether JARVIS automatically opens a hands-free confirmation window
  /// ("Yes" or "No") after asking a proactive question
  bool get proactiveVoiceConfirmationEnabled =>
      _prefs?.getBool('proactive_voice_confirmation_enabled') ?? true;
  Future<void> setProactiveVoiceConfirmationEnabled(bool value) async {
    await _prefs?.setBool('proactive_voice_confirmation_enabled', value);
    notifyListeners();
  }

  /// Proactive Bedtime / Night Mode prompt (around 9:30 PM - 11 PM)
  bool get proactiveNightModePrompt =>
      _prefs?.getBool('proactive_night_mode_prompt') ?? true;
  Future<void> setProactiveNightModePrompt(bool value) async {
    await _prefs?.setBool('proactive_night_mode_prompt', value);
    notifyListeners();
  }

  /// Proactive Morning Briefing prompt (around 7:30 AM - 9 AM)
  bool get proactiveMorningBriefingPrompt =>
      _prefs?.getBool('proactive_morning_briefing_prompt') ?? true;
  Future<void> setProactiveMorningBriefingPrompt(bool value) async {
    await _prefs?.setBool('proactive_morning_briefing_prompt', value);
    notifyListeners();
  }

  /// Proactive Study & Focus Protocol prompt (afternoon study session)
  bool get proactiveStudyPrompt =>
      _prefs?.getBool('proactive_study_prompt') ?? true;
  Future<void> setProactiveStudyPrompt(bool value) async {
    await _prefs?.setBool('proactive_study_prompt', value);
    notifyListeners();
  }

  /// Proactive Remaining Tasks Review (late afternoon agenda check)
  bool get proactiveTaskReminderPrompt =>
      _prefs?.getBool('proactive_task_reminder_prompt') ?? true;
  Future<void> setProactiveTaskReminderPrompt(bool value) async {
    await _prefs?.setBool('proactive_task_reminder_prompt', value);
    notifyListeners();
  }

  /// Proactive Upcoming Meeting Reminders (15-30m before calendar events)
  bool get proactiveMeetingReminders =>
      _prefs?.getBool('proactive_meeting_reminders') ?? true;
  Future<void> setProactiveMeetingReminders(bool value) async {
    await _prefs?.setBool('proactive_meeting_reminders', value);
    notifyListeners();
  }

  /// Proactive Low Battery Warning (< 20%)
  bool get proactiveBatteryAlert =>
      _prefs?.getBool('proactive_battery_alert') ?? true;
  Future<void> setProactiveBatteryAlert(bool value) async {
    await _prefs?.setBool('proactive_battery_alert', value);
    notifyListeners();
  }
}
