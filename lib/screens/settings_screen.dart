import 'package:flutter/material.dart';
import '../services/connection_tester.dart';
import '../services/language_support.dart';
import '../services/languages.dart';
import '../services/learning_profile.dart';
import '../services/settings_store.dart';
import '../services/tutor_prefs.dart';
import '../theme.dart';
import '../widgets/correction_card.dart';
import '../widgets/glass.dart';
import '../widgets/language_picker.dart';
import '../widgets/lyra_dropdown.dart';

class SettingsScreen extends StatefulWidget {
  final SettingsStore store;
  final TutorPrefsStore? prefsStore;
  final ConnectionTester? tester;
  final LanguageCheck languageCheck;
  const SettingsScreen({
    super.key,
    required this.store,
    this.prefsStore,
    this.tester,
    this.languageCheck = checkDeviceLanguage,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<ApiConfig> _configs = [];
  int _activeIndex = 0;
  bool _saved = false;
  String? _error;
  String? _status;
  bool _statusOk = true;
  bool _obscure = true;
  bool _obscureFish = true;
  bool _probing = false;

  /// Whether the choices most people never need are open.
  bool _advanced = false;
  final _scroll = ScrollController();

  final _key = TextEditingController();
  final _model = TextEditingController();
  final _voice = TextEditingController();
  final _fishUrl = TextEditingController();
  final _fishKey = TextEditingController();
  final _rate = TextEditingController();
  final _language = TextEditingController();
  final _goals = TextEditingController();
  final _aiUrl = TextEditingController();
  final _contact = TextEditingController();

  late final TutorPrefsStore _prefsStore =
      widget.prefsStore ?? TutorPrefsStore();
  TutorPrefs _prefs = const TutorPrefs();
  String? _languageWarning;
  int _languageCheckId = 0;

  /// Learning prefs live in [LearnerProfileStore] (plain file, non-secret),
  /// not in the secure-storage API profiles. Loaded alongside configs so the
  /// form always reflects what the tutor actually uses.
  FeedbackStyle _feedback = FeedbackStyle.balanced;
  CefrLevel _level = CefrLevel.a1;
  String _difficulty = 'normal';
  int _dailyGoal = 10;

  late final ConnectionTester _tester = widget.tester ?? ConnectionTester();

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
    final prefs = await _prefsStore.load();
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _configs = configs;
      if (!readable) {
        _error =
            'Saved settings could not be read. Reopen this screen before saving.';
      }
      _activeIndex = configs.isEmpty ? 0 : idx.clamp(0, configs.length - 1);
      _feedback = profile.feedbackStyle;
      _level = profile.estimatedLevel;
      _difficulty = profile.difficulty;
      _dailyGoal = profile.dailyGoalMinutes;
    });
    _loadField(_activeIndex);
    _goals.text = profile.goals.join(', ');
    _contact.text = prefs.contactName;
    if (mounted) setState(() {});
    _checkLanguages();
  }

  /// Tells the learner before the call, not during it, that the phone lacks
  /// something for the chosen languages.
  Future<void> _checkLanguages() async {
    final id = ++_languageCheckId;
    final l = _prefs.languages;
    final accent = _language.text.trim();
    final code = l.voice.isEmpty ? l.conversation : l.voice;
    final found = await widget.languageCheck(
        l.speechLocale(accent), localeFor(code, accent));
    if (!mounted || id != _languageCheckId) return;
    // The phone was asked about the language that is really used.
    String name(String c) => languageOf(c).borrows ?? languageOf(c).name;
    final hears = name(l.speechCode), speaks = name(code);
    setState(() => _languageWarning = [
          borrowNote({l.speechCode, code}),
          found.warning(hears == speaks ? hears : '$hears/$speaks'),
        ].nonNulls.join('\n\n'));
  }

  void _setLanguages(LanguagePrefs l) {
    setState(() => _prefs = _prefs.copyWith(languages: l));
    _checkLanguages();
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
      _aiUrl.text = c.aiBaseUrl;
    } else {
      _key.clear();
      _model.clear();
      _voice.clear();
      _fishUrl.clear();
      _fishKey.clear();
      _rate.text = '0.48';
      _language.text = 'en_US';
      _aiUrl.clear();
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
    _aiUrl.dispose();
    _contact.dispose();
    _scroll.dispose();
    if (widget.tester == null) _tester.dispose();
    super.dispose();
  }

  ApiConfig _draft() => ApiConfig(
        apiKey: _key.text.trim(),
        model: _model.text.trim(),
        fishUrl: _fishUrl.text.trim(),
        fishKey: _fishKey.text.trim(),
        ttsVoice: _voice.text.trim(),
        speechRate: double.tryParse(_rate.text.trim())?.clamp(0.1, 1.0) ?? 0.48,
        language:
            _language.text.trim().isEmpty ? 'en_US' : _language.text.trim(),
        aiBaseUrl: _aiUrl.text.trim(),
      );

  /// Lyra has no server of its own, so the only hard requirement is a key.
  /// Fish Speech is optional: without it the phone speaks in its own voice.
  String? _validate(ApiConfig c) {
    if (!c.isConfigured) {
      return 'Enter your OpenRouter API key to start a call.';
    }
    final endpoint = Uri.tryParse(c.apiBaseUrl);
    if (endpoint == null ||
        endpoint.scheme != 'https' ||
        endpoint.host.isEmpty) {
      return 'The AI endpoint must be a secure address, like https://openrouter.ai/api/v1';
    }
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
    // Languages and learning choices do not depend on a working key.
    final learningSaved = await _saveLearning();
    if (!mounted) return;
    final c = _draft();
    final invalid = _validate(c);
    if (invalid != null || !learningSaved) {
      setState(() {
        if (c.isConfigured && invalid != null) _advanced = true;
        _error = invalid ??
            'Learning settings could not be saved on this phone. Try again.';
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
    if (!mounted) return;
    setState(() {
      _error = null;
      _saved = true;
    });
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _saved = false);
    });
  }

  /// Saved by the same button: one Save, everything stored.
  Future<bool> _saveLearning() async {
    try {
      await _prefsStore.save(_prefs.copyWith(
          setupSeen: true, contactName: TutorPrefs.contactFrom(_contact.text)));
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
        // A level the learner picks starts with fresh evidence.
        evidence:
            _level == prev.estimatedLevel ? null : const PracticeSample(''),
        difficulty: _difficulty,
        dailyGoalMinutes: _dailyGoal,
        goals: goals,
      ));
      return true;
    } catch (_) {
      return false;
    }
  }

  void _addNew() {
    setState(() {
      _configs.add(const ApiConfig(apiKey: ''));
      _activeIndex = _configs.length - 1;
    });
    _loadField(_activeIndex);
    // The key field is at the top.
    if (_scroll.hasClients) {
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    }
  }

  Future<void> _delete(int i) async {
    if (i >= _configs.length) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this profile?'),
        content: const Text(
            'Its API keys are removed from this phone. This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child:
                  const Text('Delete', style: TextStyle(color: Palette.blush))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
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

  /// Checks the key and model as typed, only when the user asks for it.
  Future<void> _test() async {
    final c = _draft();
    final invalid = _validate(c);
    if (invalid != null) {
      setState(() {
        if (c.isConfigured) _advanced = true;
        _status = invalid;
        _statusOk = false;
      });
      return;
    }
    setState(() {
      _status = 'Testing…';
      _statusOk = true;
      _probing = true;
    });
    final result = await _tester.test(c);
    if (!mounted) return;
    setState(() {
      _probing = false;
      _status = result.message;
      _statusOk = result.ok;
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
              controller: _scroll,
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
                  ..._basics(textTheme),
                  const SizedBox(height: 12),
                  _advancedHeader(textTheme),
                  if (_advanced) ..._advancedSection(textTheme),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: const TextStyle(color: Palette.blush)),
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
                                  style:
                                      TextStyle(fontWeight: FontWeight.w600)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                      'Your key stays in this phone\'s secure storage and is sent only to your AI provider.',
                      style: textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _heading(TextTheme t, String text) => Padding(
        padding: const EdgeInsets.only(top: 22),
        child: Text(text,
            style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
      );

  /// A choice or text field under its name, with an optional hint.
  Widget _named(TextTheme t, String title, Widget field, {String? hint}) =>
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: t.bodyMedium),
            const SizedBox(height: 4),
            field,
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(hint, style: t.bodySmall),
              ),
          ],
        ),
      );

  Widget _pick(
          TextTheme t, String title, String value, ValueChanged<String> set,
          {String? auto}) =>
      _named(
          t, title, LanguagePicker(value: value, onChanged: set, auto: auto));

  Widget _toggle(TextTheme t, String title, String detail, bool value,
          TutorPrefs Function(bool) set) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title, style: t.bodyLarge),
        subtitle: Text(detail, style: t.bodySmall),
        value: value,
        onChanged: (v) => setState(() => _prefs = set(v)),
      );

  /// The language for meanings and corrections follows the learner's own
  /// language, unless they chose another one under Advanced.
  void _setNative(String v) {
    final l = _prefs.languages;
    _setLanguages(l.copyWith(
        native: v,
        explanation: l.explanation == l.native ? v : null,
        correction: l.correction == l.native ? v : null));
  }

  void _setTarget(String v) {
    final l = _prefs.languages;
    _setLanguages(l.copyWith(
        target: v, conversation: l.conversation == l.target ? v : null));
  }

  /// What nearly everyone needs.
  List<Widget> _basics(TextTheme t) {
    final l = _prefs.languages;
    return [
      if (_configs.length > 1)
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
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
                      Icon(active ? Icons.check_circle : Icons.circle_outlined,
                          size: 14,
                          color: active ? Palette.teal : Colors.white54),
                      const SizedBox(width: 6),
                      Text(c.label,
                          style: t.bodySmall?.copyWith(
                              color: active ? Palette.teal : Colors.white70)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      _named(
          t,
          'OpenRouter API key',
          _secret(_key, _obscure, () => setState(() => _obscure = !_obscure),
              label: 'sk-or-v1-…')),
      const SizedBox(height: 10),
      ChalkChip(_probing ? 'Testing…' : 'Test connection',
          color: Palette.teal, onTap: _probing ? () {} : _test),
      if (_status != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_status!,
              style: t.bodySmall
                  ?.copyWith(color: _statusOk ? Palette.teal : Palette.blush)),
        ),
      const SizedBox(height: 10),
      _pick(t, 'My language', l.native, _setNative),
      _pick(t, 'I am learning', l.target, _setTarget),
      if (_languageWarning?.isNotEmpty == true)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_languageWarning!,
              style: t.bodySmall?.copyWith(color: Palette.amber)),
        ),
      _named(
          t,
          'My level',
          _drop<CefrLevel>(
            value: _level,
            items: CefrLevel.values,
            label: cefrLabel,
            onChanged: (v) => setState(() => _level = v ?? _level),
          )),
      _named(
          t,
          'Show corrections',
          LyraDropdown<CorrectionMode>(
            value: _prefs.corrections,
            items: CorrectionMode.values,
            label: (m) => m.label,
            onChanged: (m) =>
                setState(() => _prefs = _prefs.copyWith(corrections: m)),
          ),
          hint: _prefs.corrections == CorrectionMode.important
              ? 'More professional versions are not shown with this choice.'
              : null),
      _toggle(
          t,
          'Read corrections aloud',
          'Also reads a more professional version when your sentence was already correct.',
          _prefs.speakCorrections,
          (v) => _prefs.copyWith(speakCorrections: v)),
      _named(
          t,
          'Lyra answers after',
          LyraDropdown<int>(
            value: _prefs.waitMs,
            items: TutorPrefs.waits.keys.toList(),
            label: (v) => TutorPrefs.waits[v]!,
            onChanged: (v) =>
                setState(() => _prefs = _prefs.copyWith(waitMs: v)),
          ),
          hint: 'Choose a longer time if she cuts you off.'),
      _named(t, 'Name on the call screen',
          _field(_contact, TutorPrefs.defaultContact),
          hint: 'For example Mom or Office, so it looks like any other call.'),
    ];
  }

  Widget _advancedHeader(TextTheme t) => Semantics(
        button: true,
        expanded: _advanced,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Advanced', style: t.bodyLarge),
          subtitle: Text('AI model, voices, more languages and extras',
              style: t.bodySmall),
          trailing: Icon(_advanced
              ? Icons.expand_less_rounded
              : Icons.expand_more_rounded),
          onTap: () => setState(() => _advanced = !_advanced),
        ),
      );

  List<Widget> _advancedSection(TextTheme t) {
    final l = _prefs.languages;
    String capital(String v) => '${v[0].toUpperCase()}${v.substring(1)}';
    return [
      _heading(t, 'AI'),
      _named(t, 'Model', _field(_model, 'openai/gpt-4o-mini'),
          hint:
              'Leave empty for the default. A stronger model finds more mistakes, but can cost more.'),
      _named(t, 'AI address', _field(_aiUrl, 'https://openrouter.ai/api/v1'),
          hint: 'Your key is sent here. Leave empty for OpenRouter.'),
      _toggle(
          t,
          'Prefer the fastest AI provider',
          'OpenRouter only. Some models may cost more this way.',
          _prefs.fastest,
          (v) => _prefs.copyWith(fastest: v)),
      Wrap(spacing: 10, runSpacing: 8, children: [
        ChalkChip('Add a backup key', color: Palette.teal, onTap: _addNew),
        if (_activeIndex < _configs.length)
          ChalkChip('Delete this key',
              color: Palette.blush, onTap: () => _delete(_activeIndex)),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('Backup keys are tried when the first one fails.',
            style: t.bodySmall),
      ),
      _heading(t, 'Voice'),
      _named(
          t,
          'Fish Speech key',
          _secret(_fishKey, _obscureFish,
              () => setState(() => _obscureFish = !_obscureFish),
              label: 'Optional'),
          hint:
              'For a more natural voice. Without it, your phone\'s own voice is used.'),
      _named(t, 'Fish Speech voice ID', _field(_voice, 'Default voice')),
      _named(
          t, 'Fish Speech address', _field(_fishUrl, 'https://api.fish.audio')),
      _named(t, 'Phone voice speed (0.1 to 1.0)', _field(_rate, '0.48')),
      _named(t, 'Accent', _field(_language, 'en_US'),
          hint: 'For example en_US, en_GB or en_IN.'),
      _heading(t, 'More languages'),
      _pick(t, 'Lyra talks with me in', l.conversation,
          (v) => _setLanguages(l.copyWith(conversation: v))),
      _pick(t, 'Lessons and meanings are explained in', l.explanation,
          (v) => _setLanguages(l.copyWith(explanation: v))),
      _pick(t, 'Corrections are explained in', l.correction,
          (v) => _setLanguages(l.copyWith(correction: v))),
      _pick(t, 'I speak to Lyra in', l.speech,
          (v) => _setLanguages(l.copyWith(speech: v)),
          auto: 'Same as conversation'),
      _pick(t, "Lyra's voice", l.voice,
          (v) => _setLanguages(l.copyWith(voice: v)),
          auto: 'Match the text'),
      _heading(t, 'Conversation and learning'),
      _named(
          t,
          'Tone',
          LyraDropdown<String>(
            value: _prefs.tone,
            items: TutorPrefs.tones,
            label: capital,
            onChanged: (v) => setState(() => _prefs = _prefs.copyWith(tone: v)),
          )),
      _named(
          t,
          'Correction detail',
          _drop<FeedbackStyle>(
            value: _feedback,
            items: FeedbackStyle.values,
            label: (v) => capital(v.name),
            onChanged: (v) => setState(() => _feedback = v ?? _feedback),
          )),
      _named(
          t,
          'Difficulty',
          _drop<String>(
            value: _difficulty,
            items: const ['easy', 'normal', 'hard'],
            label: capital,
            onChanged: (v) => setState(() => _difficulty = v ?? _difficulty),
          )),
      _named(
          t,
          'Daily goal',
          _drop<int>(
            value: _dailyGoal,
            items: const [5, 10, 15],
            label: (v) => '$v minutes',
            onChanged: (v) => setState(() => _dailyGoal = v ?? _dailyGoal),
          )),
      _named(t, 'My goals, separated by commas',
          _field(_goals, 'For example interviews, travel')),
      _toggle(t, 'Lyra speaks first', 'She greets you when a call starts.',
          _prefs.lyraStarts, (v) => _prefs.copyWith(lyraStarts: v)),
      _toggle(
          t,
          'Use my learning summary',
          'Remembers a few things you tell Lyra, and sends them with your level, goals, top mistake and words to review. Older chats are sent only if you continue them.',
          _prefs.shareLearning,
          (v) => _prefs.copyWith(shareLearning: v)),
      _toggle(
          t,
          'Show reply timing',
          'Shows how long the wait, the AI and the voice took.',
          _prefs.showTiming,
          (v) => _prefs.copyWith(showTiming: v)),
    ];
  }

  Widget _secret(TextEditingController c, bool obscure, VoidCallback toggle,
          {required String label}) =>
      TextField(
        controller: c,
        obscureText: obscure,
        autocorrect: false,
        enableSuggestions: false,
        style: Theme.of(context).textTheme.bodyLarge,
        decoration: InputDecoration(
          labelText: label,
          labelStyle: Theme.of(context).textTheme.bodyMedium,
          filled: true,
          fillColor: Palette.tileHigh,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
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
          fillColor: Palette.tileHigh,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        ),
      );

  /// Dropdown in the same filled/bordered style as [_field].
  Widget _drop<T>({
    required T value,
    required List<T> items,
    required String Function(T) label,
    required ValueChanged<T?> onChanged,
  }) =>
      LyraDropdown<T>(
          value: value, items: items, label: label, onChanged: onChanged);
}
