import 'package:flutter/material.dart';
import '../widgets/chalk_text.dart';
import '../services/chat_history_store.dart';
import '../services/chat_settings.dart';
import '../services/grammar_correction.dart';
import '../services/languages.dart';
import '../services/tutor_prefs.dart';
import '../services/tutor_reply.dart';
import '../theme.dart';
import '../widgets/correction_card.dart';
import '../widgets/language_picker.dart';
import '../widgets/lyra_dropdown.dart';

class ChatDetailScreen extends StatefulWidget {
  final ChatConversation conversation;
  final ChatHistoryStore? store;

  /// Shows a Continue button, which closes the screen with 'continue'.
  final bool canContinue;
  const ChatDetailScreen(
      {super.key,
      required this.conversation,
      this.store,
      this.canContinue = false});

  @override
  State<ChatDetailScreen> createState() => _ChatDetailScreenState();
}

class _ChatDetailScreenState extends State<ChatDetailScreen> {
  late final ChatHistoryStore _store = widget.store ?? ChatHistoryStore();
  late ChatConversation _convo = widget.conversation;

  /// Screen-owned for the same reason as the history list's: the dialog's
  /// exit animation outlives a dialog-local controller.
  final _renameCtl = TextEditingController();

  @override
  void dispose() {
    _renameCtl.dispose();
    super.dispose();
  }

  /// Rename from the detail screen: same dialog rules as the list. On success
  /// the header updates and the updated conversation pops back so the list
  /// row updates too.
  Future<void> _rename() async {
    _renameCtl.text = _convo.title;
    String? error;
    String rawTitle = _convo.title;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: Palette.tile,
          title: Text('Rename conversation',
              style: chalk(24, weight: FontWeight.w700, color: Colors.white)),
          content: TextField(
            controller: _renameCtl,
            autofocus: true,
            maxLength: ChatHistoryStore.maxTitleLength,
            style: chalk(20, color: Colors.white),
            onChanged: (v) => rawTitle = v,
            decoration: InputDecoration(
              filled: true,
              fillColor: Colors.white.withValues(alpha: .06),
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              errorText: error,
              errorStyle: chalk(15, color: Palette.blush),
              counterStyle:
                  chalk(13, color: Colors.white.withValues(alpha: .4)),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Cancel', style: chalk(18, color: Palette.lilac)),
            ),
            TextButton(
              onPressed: () {
                if (ChatHistoryStore.normalizeTitle(rawTitle) == null) {
                  setDialogState(() => error = 'Enter a title.');
                } else {
                  Navigator.pop(ctx, true);
                }
              },
              child: Text('Save', style: chalk(18, color: Palette.teal)),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    final title = ChatHistoryStore.normalizeTitle(rawTitle);
    if (title == null) return;
    final ok = await _store.rename(_convo.id, title);
    if (!mounted) return;
    if (ok) {
      final updated = _convo.copyWith(title: title, updatedAt: DateTime.now());
      setState(() => _convo = updated);
      Navigator.pop(context, updated);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not rename "${_convo.title}". Try again.',
            style: chalk(18)),
      ));
    }
  }

  /// Delete the open conversation: confirm by title, then pop 'deleted' so
  /// the history list removes the row instead of showing a dead detail.
  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: Palette.tile,
            title: Text('Delete conversation?',
                style: chalk(24, weight: FontWeight.w700, color: Colors.white)),
            content: Text('Delete "${_convo.title}"? This cannot be undone.',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: chalk(18, color: Colors.white70)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text('Cancel', style: chalk(18, color: Palette.lilac)),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text('Delete', style: chalk(18, color: Palette.blush)),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    final ok = await _store.delete(_convo.id);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, 'deleted');
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not delete "${_convo.title}". Try again.',
            style: chalk(18)),
      ));
    }
  }

  /// The languages, tone and corrections used when this chat is continued.
  Future<void> _settings() async {
    final now = await TutorPrefsStore().load();
    if (!mounted) return;
    final chosen = await showModalBottomSheet<TutorPrefs>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Palette.tile,
      builder: (_) => _ChatSettings(prefs: withChatSettings(now, _convo.meta)),
    );
    if (chosen == null || !mounted) return;
    final updated = await _store.updateMeta(_convo.id, chatMeta(chosen));
    if (!mounted) return;
    if (updated != null) {
      setState(() => _convo = updated);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Could not save. Try again.', style: chalk(18))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final conversation = _convo;
    return Scaffold(
      backgroundColor: Palette.background,
      body: SafeArea(
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Palette.tile,
                border: Border(
                  bottom: BorderSide(
                      color: Colors.white.withValues(alpha: 0.06), width: 1),
                ),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Icon(Icons.arrow_back_rounded,
                        size: 22, color: Colors.white.withValues(alpha: .4)),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Palette.lilac.withValues(alpha: .15),
                    ),
                    child: Center(
                      child: Text('L',
                          style: chalk(18,
                              weight: FontWeight.w700, color: Palette.lilac)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Lyra',
                            style: chalk(20,
                                weight: FontWeight.w700, color: Colors.white)),
                        Text(
                            [
                              conversation.title,
                              '${conversation.messages.length} messages',
                              if (conversation.meta['conversation'] != null)
                                languageOf(conversation.meta['conversation'])
                                    .name,
                              if (conversation.meta['lesson'] != null)
                                'Lesson: ${conversation.meta['lesson']}',
                              if (conversation.meta['continues'] != null)
                                'Continued chat',
                              if (conversation.meta['activity'] != null)
                                conversation.meta['activity']!,
                            ].join(' • '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: chalk(14,
                                color: Colors.white.withValues(alpha: .3))),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert_rounded,
                        size: 22, color: Colors.white.withValues(alpha: .4)),
                    color: Palette.tile,
                    padding: EdgeInsets.zero,
                    onSelected: (v) async {
                      if (v == 'settings') {
                        await _settings();
                      } else if (v == 'rename') {
                        await _rename();
                      } else if (v == 'delete') {
                        await _delete();
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'settings',
                        child: Text('Chat settings',
                            style: chalk(18, color: Colors.white)),
                      ),
                      PopupMenuItem(
                        value: 'rename',
                        child: Text('Rename',
                            style: chalk(18, color: Colors.white)),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete',
                            style: chalk(18, color: Palette.blush)),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Messages
            Expanded(
              child: ListView.builder(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                itemCount: conversation.messages.length,
                itemBuilder: (context, i) {
                  final msg = conversation.messages[i];
                  final isUser = msg['role'] == 'user';
                  final content = msg['content'] ?? '';
                  // Corrections get their own card, so learners can scan what
                  // to fix without re-reading every bubble. Older chats kept
                  // them as a suffix in the reply text.
                  final correction = isUser ? null : correctionOf(msg);
                  final body =
                      isUser ? content : stripCorrectionSuffix(content);

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      mainAxisAlignment: isUser
                          ? MainAxisAlignment.end
                          : MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (!isUser) ...[
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Palette.lilac.withValues(alpha: .15),
                            ),
                            child: Center(
                              child: Text('L',
                                  style: chalk(14,
                                      weight: FontWeight.w700,
                                      color: Palette.lilac)),
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: isUser
                                  ? Palette.teal.withValues(alpha: .2)
                                  : Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.only(
                                topLeft: const Radius.circular(16),
                                topRight: const Radius.circular(16),
                                bottomLeft: Radius.circular(isUser ? 16 : 4),
                                bottomRight: Radius.circular(isUser ? 4 : 16),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(body,
                                    style: chalk(19,
                                        color: Colors.white
                                            .withValues(alpha: .9))),
                                if (!isUser && englishOf(msg).isNotEmpty)
                                  EnglishMeaning(englishOf(msg)),
                                if (correction != null) ...[
                                  const SizedBox(height: 8),
                                  CorrectionCard(correction,
                                      showOriginal: true,
                                      language:
                                          conversation.meta['target'] ?? 'en'),
                                ],
                                if (!isUser)
                                  for (final v in vocabOf(msg))
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: VocabCard(v),
                                    ),
                              ],
                            ),
                          ),
                        ),
                        if (isUser) ...[
                          const SizedBox(width: 6),
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Palette.teal.withValues(alpha: .15),
                            ),
                            child: Center(
                              child: Text('Y',
                                  style: chalk(14,
                                      weight: FontWeight.w700,
                                      color: Palette.teal)),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            if (widget.canContinue)
              Padding(
                padding: const EdgeInsets.all(14),
                child: SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(context, 'continue'),
                    icon: const Icon(Icons.call_rounded),
                    label: Text('Continue',
                        style: chalk(20,
                            weight: FontWeight.w500, color: Colors.black)),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChatSettings extends StatefulWidget {
  final TutorPrefs prefs;
  const _ChatSettings({required this.prefs});

  @override
  State<_ChatSettings> createState() => _ChatSettingsState();
}

class _ChatSettingsState extends State<_ChatSettings> {
  late TutorPrefs _p = widget.prefs;

  void _languages(LanguagePrefs l) =>
      setState(() => _p = _p.copyWith(languages: l));

  @override
  Widget build(BuildContext context) {
    final l = _p.languages;
    Widget named(String title, Widget field) => Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: chalk(17, color: Colors.white70)),
              const SizedBox(height: 4),
              field,
            ],
          ),
        );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Chat settings', style: chalk(26, weight: FontWeight.w500)),
          Text('Used only when you continue this chat.',
              style: chalk(17, color: Colors.white60)),
          named(
              'Lyra talks with me in',
              LanguagePicker(
                  value: l.conversation,
                  onChanged: (v) => _languages(l.copyWith(conversation: v)))),
          named(
              'I am learning',
              LanguagePicker(
                  value: l.target,
                  onChanged: (v) => _languages(l.copyWith(target: v)))),
          named(
              'Explain things in',
              LanguagePicker(
                  value: l.explanation,
                  onChanged: (v) =>
                      _languages(l.copyWith(explanation: v, correction: v)))),
          named(
              'Tone',
              LyraDropdown<String>(
                  value: _p.tone,
                  items: TutorPrefs.tones,
                  label: (v) => '${v[0].toUpperCase()}${v.substring(1)}',
                  onChanged: (v) => setState(() => _p = _p.copyWith(tone: v)))),
          named(
              'Show corrections',
              LyraDropdown<CorrectionMode>(
                  value: _p.corrections,
                  items: CorrectionMode.values,
                  label: (m) => m.label,
                  onChanged: (m) =>
                      setState(() => _p = _p.copyWith(corrections: m)))),
          const SizedBox(height: 20),
          Wrap(spacing: 10, children: [
            ChalkChip('Save',
                color: Palette.teal, onTap: () => Navigator.pop(context, _p)),
            ChalkChip('Cancel', onTap: () => Navigator.pop(context)),
          ]),
        ],
      ),
    );
  }
}
