import 'package:flutter/material.dart';

import '../services/connection_tester.dart';
import '../services/languages.dart';
import '../services/settings_store.dart';
import '../services/tutor_prefs.dart';
import '../theme.dart';
import '../widgets/chalk_text.dart';
import '../widgets/correction_card.dart';
import '../widgets/glass.dart';
import '../widgets/language_picker.dart';

/// First launch: pick languages, paste an API key, start talking. Everything
/// here can be changed later in Settings.
class WelcomeScreen extends StatefulWidget {
  final SettingsStore settings;
  final TutorPrefsStore prefs;
  final ConnectionTester? tester;
  const WelcomeScreen(
      {super.key, required this.settings, required this.prefs, this.tester});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  late final ConnectionTester _tester = widget.tester ?? ConnectionTester();
  final _key = TextEditingController();
  String _native = 'en';
  String _target = 'en';
  bool _busy = false;
  bool _hidden = true;
  String? _problem;

  @override
  void dispose() {
    _key.dispose();
    if (widget.tester == null) _tester.dispose();
    super.dispose();
  }

  Future<void> _savePrefs() async {
    final old = await widget.prefs.load();
    await widget.prefs.save(old.copyWith(
      setupSeen: true,
      languages: LanguagePrefs(
          native: _native,
          target: _target,
          conversation: _target,
          explanation: _native,
          correction: _native),
    ));
  }

  Future<void> _start() async {
    final config = ApiConfig(apiKey: _key.text.trim());
    setState(() {
      _busy = true;
      _problem = null;
    });
    final result = await _tester.test(config);
    if (!mounted) return;
    if (!result.ok) {
      // The key stays in the field, so nothing has to be typed again.
      setState(() {
        _busy = false;
        _problem = result.message;
      });
      return;
    }
    try {
      await widget.settings.saveAll([config], 0);
      await _savePrefs();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _problem = 'Settings could not be saved on this phone. Try again.';
      });
    }
  }

  Future<void> _skip() async {
    try {
      await _savePrefs();
    } catch (_) {}
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final body = Theme.of(context).textTheme.bodyMedium;
    return Scaffold(
      body: GlassBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text('Welcome to Lyra',
                  style: chalk(44, weight: FontWeight.w700)),
              Text('Your voice tutor. Two quick steps.', style: chalk(22)),
              const SizedBox(height: 24),
              Text('1. Your languages',
                  style: chalk(26, weight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text('I speak', style: body),
              const SizedBox(height: 4),
              LanguagePicker(
                value: _native,
                onChanged: (v) => setState(() => _native = v),
              ),
              const SizedBox(height: 10),
              Text('I want to practise', style: body),
              const SizedBox(height: 4),
              LanguagePicker(
                value: _target,
                onChanged: (v) => setState(() => _target = v),
              ),
              const SizedBox(height: 24),
              Text('2. Your OpenRouter API key',
                  style: chalk(26, weight: FontWeight.w700)),
              const SizedBox(height: 8),
              SelectableText(
                  'Create a key at openrouter.ai/keys and paste it here. It is stored encrypted on this phone and sent only to OpenRouter.',
                  style: body),
              const SizedBox(height: 8),
              TextField(
                controller: _key,
                obscureText: _hidden,
                autocorrect: false,
                enableSuggestions: false,
                style: Theme.of(context).textTheme.bodyLarge,
                decoration: InputDecoration(
                  labelText: 'sk-or-v1-…',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16)),
                  suffixIcon: IconButton(
                    tooltip: _hidden ? 'Show key' : 'Hide key',
                    icon: Icon(_hidden
                        ? Icons.visibility_off_rounded
                        : Icons.visibility_rounded),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  ),
                ),
              ),
              if (_problem != null) ...[
                const SizedBox(height: 10),
                Text(_problem!, style: const TextStyle(color: Palette.blush)),
              ],
              const SizedBox(height: 20),
              Wrap(spacing: 12, runSpacing: 12, children: [
                ChalkChip(_busy ? 'Checking the key…' : 'Test key and start',
                    color: Palette.teal, onTap: _busy ? () {} : _start),
                ChalkChip('Skip for now', onTap: _busy ? () {} : _skip),
              ]),
              const SizedBox(height: 12),
              Text(
                  'Without a key you can still use offline lessons and word review.',
                  style: body),
            ],
          ),
        ),
      ),
    );
  }
}
