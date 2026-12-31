/// Build-time configuration. No secrets here — only public endpoints and the
/// fallback model id. Every one of these is overridable at build time:
///
///   flutter build apk --release \
///     --dart-define=LYRA_OPENROUTER_BASE_URL=https://openrouter.ai/api/v1 \
///     --dart-define=LYRA_MODEL=openai/gpt-4o-mini \
///     --dart-define=LYRA_FISH_CLOUD_URL=https://api.fish.audio
///
/// API keys never appear here: the OpenRouter key and the Fish Speech key are
/// entered by the user in Settings and live in Android secure storage.
class LyraConfig {
  /// OpenAI-compatible base. OpenRouter is the LLM provider.
  static const String openrouterBaseUrl = String.fromEnvironment(
    'LYRA_OPENROUTER_BASE_URL',
    defaultValue: 'https://openrouter.ai/api/v1',
  );

  /// Used only when the user left the Settings model field empty.
  static const String defaultModel = String.fromEnvironment(
    'LYRA_MODEL',
    defaultValue: 'openai/gpt-4o-mini',
  );

  /// Fish Speech base used when a Fish API key is set and no server URL is.
  static const String fishCloudUrl = String.fromEnvironment(
    'LYRA_FISH_CLOUD_URL',
    defaultValue: 'https://api.fish.audio',
  );

  /// Fish Speech base baked into the build. Must be an internet-reachable
  /// host (https://...) — never localhost or a LAN address, the phone cannot
  /// reach the developer's machine. Empty = no build-time default.
  static const String fishServerUrl = String.fromEnvironment(
    'LYRA_FISH_SERVER_URL',
    defaultValue: '',
  );
}
