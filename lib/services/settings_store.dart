import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../config.dart';

/// A BYOK profile: everything the phone needs to call OpenRouter and Fish
/// Speech straight over the Internet. There is no Lyra server any more — the
/// app talks to both providers itself, so nothing here is a local address.
///
/// - apiKey: the user's OpenRouter key. Required; without it a call cannot run.
/// - model: optional LLM override. Empty = [LyraConfig.defaultModel].
/// - fishUrl: Fish Speech base (e.g. https://api.fish.audio or a self-hosted
///   https://host). Empty = the Fish cloud base when a key is present.
/// - fishKey: Fish Speech API key. Empty = unauthenticated self-hosted server.
/// - ttsVoice: optional Fish Speech reference_id. Empty = server default voice.
/// - speechRate: android-TTS fallback rate (0.1-1.0, Flutter's 0..1 scale).
/// - language: accent for speech and voice, e.g. en_US or en_GB. Which language
///   is spoken is chosen in [LanguagePrefs].
/// - aiBaseUrl: optional OpenAI-compatible endpoint. Empty = OpenRouter.
class ApiConfig {
  final String apiKey;
  final String model;
  final String fishUrl;
  final String fishKey;
  final String ttsVoice;
  final double speechRate;
  final String language;
  final String aiBaseUrl;

  const ApiConfig({
    required this.apiKey,
    this.model = '',
    this.fishUrl = '',
    this.fishKey = '',
    this.ttsVoice = '',
    this.speechRate = 0.48,
    this.language = 'en_US',
    this.aiBaseUrl = '',
  });

  /// The same profile speaking another language or at another speed.
  ApiConfig withVoice({required String language, required double speechRate}) =>
      ApiConfig(
        apiKey: apiKey,
        model: model,
        fishUrl: fishUrl,
        fishKey: fishKey,
        ttsVoice: ttsVoice,
        speechRate: speechRate,
        language: language,
        aiBaseUrl: aiBaseUrl,
      );

  String get apiBaseUrl {
    final url = aiBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return url.isEmpty ? LyraConfig.openrouterBaseUrl : url;
  }

  bool get usesOpenRouter =>
      Uri.tryParse(apiBaseUrl)?.host.endsWith('openrouter.ai') ?? false;

  /// A profile can drive a conversation only with an OpenRouter key.
  bool get isConfigured => apiKey.trim().isNotEmpty;

  /// Fish Speech is tried as the primary voice when a URL, a key, or a
  /// build-time server URL is configured; otherwise the on-device engine
  /// speaks every turn.
  bool get fishEnabled =>
      fishUrl.trim().isNotEmpty ||
      fishKey.trim().isNotEmpty ||
      LyraConfig.fishServerUrl.trim().isNotEmpty;

  /// Base for `POST {base}/v1/tts`. Falls back to the cloud endpoint so a
  /// key-only setup needs no URL.
  String get fishBaseUrl {
    final url = fishUrl.trim();
    if (url.isNotEmpty) return url.replaceAll(RegExp(r'/+$'), '');
    if (fishKey.trim().isNotEmpty) return LyraConfig.fishCloudUrl;
    final baked = LyraConfig.fishServerUrl.trim();
    return baked.isEmpty ? '' : baked.replaceAll(RegExp(r'/+$'), '');
  }

  String get openrouterModel =>
      model.trim().isEmpty ? LyraConfig.defaultModel : model.trim();

  /// Tabs and logs identify a profile without ever showing the key.
  String get label {
    if (model.trim().isNotEmpty) return model.trim();
    return isConfigured ? 'OpenRouter' : 'New';
  }

  Map<String, String> toJson() => {
        'apiKey': apiKey,
        'model': model,
        'fishUrl': fishUrl,
        'fishKey': fishKey,
        'ttsVoice': ttsVoice,
        'speechRate': speechRate.toString(),
        'language': language,
        'aiBaseUrl': aiBaseUrl,
      };

  /// Legacy `backendUrl`/`baseUrl` (the retired FastAPI URL) are read and
  /// dropped on purpose: carrying a `http://10.0.2.2:8000` style value into
  /// the Fish field would send synthesis to the developer's PC.
  factory ApiConfig.fromJson(Map<String, String> json) => ApiConfig(
        apiKey: json['apiKey'] ?? '',
        model: json['model'] ?? '',
        fishUrl: json['fishUrl'] ?? '',
        fishKey: json['fishKey'] ?? '',
        ttsVoice: json['ttsVoice'] ?? '',
        speechRate: double.tryParse(json['speechRate'] ?? '') ?? 0.48,
        language:
            (json['language'] ?? '').isEmpty ? 'en_US' : json['language']!,
        aiBaseUrl: json['aiBaseUrl'] ?? '',
      );
}

class SettingsStore {
  static const _storage = FlutterSecureStorage();
  static const _kConfigs = 'lyra_configs';
  static const _kActive = 'lyra_active_index';
  static const _legacyKeys = ['lyra_api_key', 'lyra_model', 'lyra_voice'];

  Future<List<ApiConfig>> loadAll() async {
    final raw = await _storage.read(key: _kConfigs);
    if (raw == null || raw.isEmpty) {
      final single = await _loadLegacy();
      if (single != null) {
        await saveAll([single], 0);
        return [single];
      }
      return [];
    }
    // One damaged profile must not take the others, or the app, down with it.
    // A failing read still throws: "unreadable" is not the same as "empty".
    Object? list;
    try {
      list = jsonDecode(raw);
    } catch (_) {}
    if (list is! List) return [];
    return [
      for (final e in list)
        if (e is Map)
          ApiConfig.fromJson({
            for (final entry in e.entries)
              if (entry.value != null) '${entry.key}': '${entry.value}',
          }),
    ];
  }

  Future<int> loadActiveIndex() async {
    final raw = await _storage.read(key: _kActive);
    return int.tryParse(raw ?? '') ?? 0;
  }

  Future<ApiConfig> load() async {
    final configs = await loadAll();
    if (configs.isEmpty) return const ApiConfig(apiKey: '');
    final idx = await loadActiveIndex();
    return configs[idx.clamp(0, configs.length - 1)];
  }

  Future<void> saveAll(List<ApiConfig> configs, int activeIndex) async {
    await _storage.write(
        key: _kConfigs,
        value: jsonEncode(configs.map((c) => c.toJson()).toList()));
    await _storage.write(key: _kActive, value: activeIndex.toString());
    // The key now lives in the profile list. Without this, a key the user
    // deletes would survive in the entry an old version wrote.
    for (final old in _legacyKeys) {
      try {
        await _storage.delete(key: old);
      } catch (_) {}
    }
  }

  Future<void> save(ApiConfig c) async {
    final configs = await loadAll();
    if (configs.isEmpty) {
      await saveAll([c], 0);
    } else {
      final idx = await loadActiveIndex();
      configs[idx.clamp(0, configs.length - 1)] = c;
      await saveAll(configs, idx);
    }
  }

  /// Pre-multi-profile builds stored the provider URL, key and model as three
  /// flat keys. The key and model still mean the same thing, so carry them.
  Future<ApiConfig?> _loadLegacy() async {
    const storage = FlutterSecureStorage();
    final key = await storage.read(key: 'lyra_api_key') ?? '';
    final model = await storage.read(key: 'lyra_model') ?? '';
    final voice = await storage.read(key: 'lyra_voice') ?? '';
    if (key.isEmpty && model.isEmpty) return null;
    return ApiConfig(apiKey: key, model: model, ttsVoice: voice);
  }
}
