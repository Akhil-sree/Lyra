import 'package:flutter/material.dart';
import '../widgets/chalk_text.dart';
import '../services/chat_history_store.dart';
import '../services/grammar_correction.dart';
import '../theme.dart';

class ChatDetailScreen extends StatefulWidget {
  final ChatConversation conversation;
  final ChatHistoryStore? store;
  const ChatDetailScreen({super.key, required this.conversation, this.store});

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
          backgroundColor: const Color(0xFF1F1F1F),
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
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14)),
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
      final updated = ChatConversation(
        id: _convo.id,
        title: title,
        createdAt: _convo.createdAt,
        updatedAt: DateTime.now(),
        messages: _convo.messages,
      );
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
            backgroundColor: const Color(0xFF1F1F1F),
            title: Text('Delete conversation?',
                style: chalk(24,
                    weight: FontWeight.w700, color: Colors.white)),
            content: Text(
                'Delete "${_convo.title}"? This cannot be undone.',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: chalk(18, color: Colors.white70)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text('Cancel',
                    style: chalk(18, color: Palette.lilac)),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child:
                    Text('Delete', style: chalk(18, color: Palette.blush)),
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

  @override
  Widget build(BuildContext context) {
    final conversation = _convo;
    return Scaffold(
      backgroundColor: const Color(0xFF0D0D0D),
      body: SafeArea(
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1F1F1F),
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
                            '${conversation.title} • ${conversation.messages.length} messages',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: chalk(14,
                                color: Colors.white.withValues(alpha: .3))),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert_rounded,
                        size: 22,
                        color: Colors.white.withValues(alpha: .4)),
                    color: const Color(0xFF1F1F1F),
                    padding: EdgeInsets.zero,
                    onSelected: (v) async {
                      if (v == 'rename') {
                        await _rename();
                      } else if (v == 'delete') {
                        await _delete();
                      }
                    },
                    itemBuilder: (_) => [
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
                  // Tutor corrections arrive as a suffix in the reply text.
                  // Surface the correction as its own line so learners can
                  // scan what to fix without re-reading every bubble.
                  final correction =
                      isUser ? null : parseCorrectionSuffix(content);
                  final body = correction == null
                      ? content
                      : content
                          .replaceFirst(
                              RegExp(
                                  r"\(By the way\s*[—–-]\s*we say\s*'.*?',\s*not\s*'.*?'\.?\)",
                                  caseSensitive: false),
                              '')
                          .trim();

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
                                if (correction != null) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                      "✔ ${correction.corrected} (${correction.category})",
                                      style: chalk(17,
                                          color: Palette.teal)),
                                  Text(correction.explanation,
                                      style: chalk(16,
                                          color: Colors.white.withValues(
                                              alpha: .55))),
                                ],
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
          ],
        ),
      ),
    );
  }
}
