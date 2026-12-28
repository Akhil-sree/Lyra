import 'package:flutter/material.dart';
import '../services/learning_profile.dart';
import '../services/network_status_service.dart';
import '../services/settings_store.dart';
import '../theme.dart';
import '../widgets/glass.dart';

class SettingsScreen extends StatefulWidget {
  final SettingsStore store;
  const SettingsScreen({super.key, required this.store});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<ApiConfig> _configs = [];
  int _activeIndex = 0;
  bool _saved = false;
  String? _error;
  String? _status;
  bool _obscure = true;
  bool _obscureFish = true;
  bool _probing = false;

  final _key = TextEditingController();
  final _model = TextEditingController();
  final _voice = TextEditingController();
  final _fishUrl = TextEditingController();
  final _fishKey = TextEditingController();
  final _rate = TextEditingController();
  final _language = TextEditingController();
  final _goals = TextEditingController();

  /// Learning prefs live in [LearnerProfileStore] (plain file, non-secret),
  /// not in the secure-storage API profiles. Loaded alongside configs so the
  /// form always reflects what the tutor actually uses.
  FeedbackStyle _feedback = FeedbackStyle.balanced;
  CefrLevel _level = CefrLevel.a1;
  String _difficulty = 'normal';
  int _dailyGoal = 10;

  final NetworkStatusService _net = NetworkStatusService();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var configs = <ApiConfig>[];
    var idx = 0;
    var readable = true;
    try {
      configs = await widget.store.loadAll();
      idx = await widget.store.loadActiveIndex();
    } catch (_) {
      readable = false;
    }
    LearnerProfile profile = const LearnerProfile();
    try {
      profile = await LearnerProfileStore().load();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _configs = configs;
      if (!readable) {
        _error = 'Saved settings could not be read. Reopen this screen before saving.';
      }
      _activeIndex = configs.isEmpty ? 0 : idx.clamp(0, configs.length - 1);
      _feedback = profile.feedbackStyle;
      _level = profile.estimatedLevel;
      _difficulty = profile.difficulty;
      _dailyGoal = profile.dailyGoalMinutes;
    });
    _loadField(_activeIndex);
    _goals.text = profile.goals.join(', ');
    if (mounted) setState(() {});
  }

  void _loadField(int i) {
    if (i < _configs.length) {
      final c = _configs[i];
      _key.text = c.apiKey;
      _model.text = c.model;
      _voice.text = c.ttsVoice;
      _fishUrl.text = c.fishUrl;
      _fishKey.text = c.fishKey;
      _rate.text = c.speechRate.toString();
      _language.text = c.language;
    } else {
      _key.clear();
      _model.clear();
      _voice.clear();
      _fishUrl.clear();
      _fishKey.clear();
      _rate.text = '0.48';
      _language.text = 'en_US';
    }
  }

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    _voice.dispose();
    _fishUrl.dispose();
    _fishKey.dispose();
    _rate.dispose();
    _language.dispose();
    _goals.dispose();
    _net.dispose();
    super.dispose();
  }

  ApiConfig _draft() => ApiConfig(
        apiKey: _key.text.trim(),
        model: _model.text.trim(),
        fishUrl: _fishUrl.text.trim(),
        fishKey: _fishKey.text.trim(),
        ttsVoice: _voice.text.trim(),
        speechRate: double.tryParse(_rate.text.trim())?.clamp(0.1, 1.0) ?? 0.48,
        language: _language.text.trim().isEmpty
            ? 'en_US'
            : _language.text.trim(),
      );

  /// Lyra has no server of its own, so the only hard requirement is a key.
  /// Fish Speech is optional: without it the phone speaks in its own voice.
  String? _validate(ApiConfig c) {
    if (!c.isConfigured) return 'Enter your OpenRouter API key to start a call.';
    final url = c.fishUrl.trim();
    if (url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !(uri.scheme == 'http' || uri.scheme == 'https') ||
          uri.host.isEmpty) {
        return 'Fish Speech URL must look like https://api.fish.audio';
      }
    }
    return null;
  }

  Future<void> _save() async {
    final c = _draft();
    final invalid = _validate(c);
    if (invalid != null) {
      setState(() {
        _error = invalid;
        _saved = false;
      });
      return;
    }
    if (_activeIndex < _configs.length) {
      _configs[_activeIndex] = c;
    } else {
      _configs.add(c);
    }
    if (!await _persist()) return;
    // Learning prefs save with the same button: one Save, everything stored.
    try {
      final store = LearnerProfileStore();
      final prev = await store.load();
      final goals = _goals.text
          .split(',')
          .map((g) => g.trim())
          .where((g) => g.isNotEmpty)
          .take(10)
          .toList();
      await store.save(prev.copyWith(
        feedbackStyle: _feedback,
        estimatedLevel: _level,
        difficulty: _difficulty,
        dailyGoalMinutes: _dailyGoal,
        goals: goals,
      ));
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _error = null;
      _saved = true;
    });
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _saved = false);
    });
  }

  void _addNew() {
    setState(() {
      _configs.add(const ApiConfig(apiKey: ''));
      _activeIndex = _configs.length - 1;
    });
    _loadField(_activeIndex);
  }

  Future<void> _delete(int i) async {
    setState(() => _configs.removeAt(i));
    if (_configs.isEmpty) {
      _activeIndex = 0;
      _loadField(0);
    } else {
      _activeIndex = _activeIndex.clamp(0, _configs.length - 1);
      _loadField(_activeIndex);
    }
    await _persist();
  }

  Future<void> _select(int i) async {
    setState(() => _activeIndex = i);
    _loadField(i);
    await _persist();
  }

  /// Never reports "saved" when secure storage refused the write.
  Future<bool> _persist() async {
    try {
      await widget.store.saveAll(_configs, _activeIndex);
      return true;
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Settings could not be saved on this phone. Try again.';
          _saved = false;
        });
      }
      return false;
    }
  }

  /// One real request to OpenRouter, only when the user asks for it.
  Future<void> _test() async {
    final c = _draft();
    final invalid = _validate(c);
    if (invalid != null) {
      setState(() => _status = invalid);
      return;
    }
    setState(() {
      _status = 'Testing…';
      _probing = true;
    });
    final status = await _net.probe(c);
    if (!mounted) return;
    setState(() {
      _probing = false;
      _status = switch (status) {
        NetStatus.online => 'OpenRouter reachable.',
        NetStatus.providerDown => 'OpenRouter is busy. Try again shortly.',
        NetStatus.offline => 'No internet connection on this device.',
        NetStatus.notConfigured => 'Enter your OpenRouter API key first.',
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      body: GlassBackground(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    GlassIconButton(
                      icon: Icons.arrow_back_rounded,
                      onTap: () => Navigator.pop(context),
                    ),
                    const SizedBox(width: 12),
                    Text('Settings', style: textTheme.titleLarge),
                  ]),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Text('API Key Profiles',
                          style: textTheme.bodyLarge
                              ?.copyWith(fontWeight: FontWeight.w600)),
                      const Spacer(),
                      GlassIconButton(icon: Icons.add_rounded, onTap: _addNew),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                      'Backup profiles are tried automatically if the first one fails.',
                      style: textTheme.bodyMedium),
                  const SizedBox(height: 12),
                  if (_configs.isNotEmpty)
                    SizedBox(
                      height: 40,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _configs.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, i) {
                          final c = _configs[i];
                          final active = i == _activeIndex;
                          return GestureDetector(
                            onTap: () => _select(i),
                            onLongPress: () => _delete(i),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                color: active
                                    ? Palette.teal.withValues(alpha: .3)
                                    : Colors.white.withValues(alpha: .1),
                                border: Border.all(
                                    color: active
                                        ? Palette.teal
                                        : Colors.white.withValues(alpha: .2)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                      active
                                          ? Icons.check_circle
                                          : Icons.circle_outlined,
                                      size: 14,
                                      color: active
                                          ? Palette.teal
                                          : Colors.white54),
                                  const SizedBox(width: 6),
                                  Text(c.label,
                                      style: textTheme.bodySmall?.copyWith(
                                          color: active
                                              ? Palette.teal
                                              : Colors.white70)),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 20),
                  Text('OpenRouter API Key',
                      style: textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  _secret(_key, _obscure, () => setState(() => _obscure = !_obscure)),
                  const SizedBox(height: 14),
                  Text('Model (optional — a fast default is used if empty)',
                      style: textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  _field(_model, 'openai/gpt-4o-mini'),
                  const SizedBox(height: 14),
                  Text('Voice ID (Fish Speech reference, optional)',
                      style: textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  _field(_voice, 'server default voice'),
                  const SizedBox(height: 14),
                  Text('Fish Speech server URL (optional)',
                      style: textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  _field(_fishUrl, 'https://api.fish.audio'),
                  const SizedBox(height: 14),
                  Text('Fish Speech API key (optional)',
                      style: textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  _secret(_fishKey, _obscureFish,
                      () => setState(() => _obscureFish = !_obscureFish)),
                  const SizedBox(height: 14),
                  Text('Fallback speaking rate (0.1–1.0)',
                      style: textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  _field(_rate, '0.48'),
                  const SizedBox(height: 14),
                  Text('Language / locale (e.g. en_US)',
                      style: textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  _field(_language, 'en_US'),
                  const SizedBox(height: 20),
                  Text('Learning',
                      style: textTheme.bodyLarge
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                      'Correction style, level, goals and daily practice time. Used by lessons, review and feedback.',
                      style: textTheme.bodyMedium),
                  const SizedBox(height: 12),
                  _drop<FeedbackStyle>(
                    value: _feedback,
                    items: FeedbackStyle.values,
                    label: (v) =>
                        '${v.name[0].toUpperCase()}${v.name.substring(1)}',
                    onChanged: (v) =>
                        setState(() => _feedback = v ?? _feedback),
                  ),
                  const SizedBox(height: 10),
                  _drop<CefrLevel>(
                    value: _level,
                    items: CefrLevel.values,
                    label: (v) => 'Level ${cefrLabel(v)}',
                    onChanged: (v) =>
                        setState(() => _level = v ?? _level),
                  ),
                  const SizedBox(height: 10),
                  _drop<String>(
                    value: _difficulty,
                    items: const ['easy', 'normal', 'hard'],
                    label: (v) =>
                        'Difficulty: ${v[0].toUpperCase()}${v.substring(1)}',
                    onChanged: (v) =>
                        setState(() => _difficulty = v ?? _difficulty),
                  ),
                  const SizedBox(height: 10),
                  _drop<int>(
                    value: _dailyGoal,
                    items: const [5, 10, 15],
                    label: (v) => 'Daily goal: $v min',
                    onChanged: (v) =>
                        setState(() => _dailyGoal = v ?? _dailyGoal),
                  ),
                  const SizedBox(height: 10),
                  _field(_goals, 'Goals, comma separated (e.g. interviews, travel)'),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: Text(
                          'Voices: fish_speech (primary) → flutter_tts (fallback)',
                          style: textTheme.bodySmall),
                    ),
                    GlassIconButton(
                      icon: _probing
                          ? Icons.hourglass_top_rounded
                          : Icons.network_check_rounded,
                      onTap: _probing ? () {} : _test,
                    ),
                  ]),
                  if (_status != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(_status!,
                          style: textTheme.bodySmall
                              ?.copyWith(color: Palette.teal)),
                    ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: const TextStyle(color: Palette.blush)),
                  ],
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: GestureDetector(
                      onTap: _save,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(24),
                          color: Colors.white.withValues(alpha: .12),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: .3)),
                        ),
                        child: Center(
                          child: _saved
                              ? const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.check_circle_rounded,
                                        color: Palette.teal),
                                    SizedBox(width: 8),
                                    Text('Saved!',
                                        style: TextStyle(
                                            color: Palette.teal,
                                            fontWeight: FontWeight.w600)),
                                  ],
                                )
                              : const Text('Save',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                      'Long-press a profile tab to delete it. Tap to switch. Lyra calls OpenRouter and Fish Speech directly from this phone — your keys are stored on-device only and sent to those providers per request, never logged or stored by Lyra.',
                      style: textTheme.bodyMedium?.copyWith(fontSize: 12)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _secret(TextEditingController c, bool obscure, VoidCallback toggle) =>
      TextField(
        controller: c,
        obscureText: obscure,
        style: Theme.of(context).textTheme.bodyLarge,
        decoration: InputDecoration(
          labelText: 'sk-or-v1-…',
          labelStyle: Theme.of(context).textTheme.bodyMedium,
          filled: true,
          fillColor: Theme.of(context)
              .colorScheme
              .surface
              .withValues(alpha: .6),
          border:
              OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
          suffixIcon: IconButton(
            icon: Icon(obscure
                ? Icons.visibility_off_rounded
                : Icons.visibility_rounded),
            onPressed: toggle,
          ),
        ),
      );

  Widget _field(TextEditingController c, String hint) => TextField(
        controller: c,
        style: Theme.of(context).textTheme.bodyLarge,
        decoration: InputDecoration(
          hintText: hint,
          labelStyle: Theme.of(context).textTheme.bodyMedium,
          hintStyle:
              Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
          filled: true,
          fillColor:
              Theme.of(context).colorScheme.surface.withValues(alpha: .6),
          border:
              OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );

  /// Dropdown in the same filled/bordered style as [_field].
  Widget _drop<T>({
    required T value,
    required List<T> items,
    required String Function(T) label,
    required ValueChanged<T?> onChanged,
  }) =>
      DropdownButtonFormField<T>(
        initialValue: value,
        items: [
          for (final i in items)
            DropdownMenuItem(value: i, child: Text(label(i))),
        ],
        onChanged: onChanged,
        style: Theme.of(context).textTheme.bodyLarge,
        dropdownColor: Theme.of(context).colorScheme.surface,
        decoration: InputDecoration(
          filled: true,
          fillColor:
              Theme.of(context).colorScheme.surface.withValues(alpha: .6),
          border:
              OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );
}