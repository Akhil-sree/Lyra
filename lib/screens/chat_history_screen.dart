import 'package:flutter/material.dart';
import '../widgets/chalk_text.dart';
import '../services/chat_history_store.dart';
import '../theme.dart';
import 'chat_detail_screen.dart';

class ChatHistoryScreen extends StatefulWidget {
  final ChatHistoryStore? store;
  const ChatHistoryScreen({super.key, this.store});

  @override
  State<ChatHistoryScreen> createState() => _ChatHistoryScreenState();
}

class _ChatHistoryScreenState extends State<ChatHistoryScreen> {
  late final ChatHistoryStore _store = widget.store ?? ChatHistoryStore();
  List<ChatConversation> _conversations = [];
  bool _loading = true;
  final _searchCtl = TextEditingController();
  String _query = '';

  /// Owned by the screen, not the dialog: the rename dialog is disposed by
  /// its own pop transition, so a dialog-local controller would be used
  /// after dispose during the exit animation.
  final _renameCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    _renameCtl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final list = await _store.loadAll();
    if (!mounted) return;
    setState(() {
      _conversations = list;
      _loading = false;
    });
  }

  /// Conversations matching the current search, or everything when the query
  /// is empty. Synchronous and cheap (capped list); searching never touches
  /// storage, so it cannot modify or delete anything.
  List<ChatConversation> get _visible =>
      filterConversations(_conversations, _query);

  Future<void> _delete(ChatConversation convo) async {
    final ok = await _store.delete(convo.id);
    if (!mounted) return;
    if (ok) {
      setState(() => _conversations.removeWhere((c) => c.id == convo.id));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not delete "${convo.title}". Try again.',
            style: chalk(18)),
      ));
    }
  }

  /// Shared delete confirmation, naming the conversation so the choice is
  /// unambiguous. Returns true only for an explicit Delete tap.
  Future<bool> _confirmDelete(ChatConversation convo) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF1F1F1F),
            title: Text('Delete conversation?',
                style: chalk(24,
                    weight: FontWeight.w700, color: Colors.white)),
            content: Text(
                'Delete "${convo.title}"? This cannot be undone.',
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
                child: Text('Delete',
                    style: chalk(18, color: Palette.blush)),
              ),
            ],
          ),
        ) ??
        false;
  }

  /// Rename dialog: prefilled with the current title, Save/Cancel. Empty or
  /// whitespace-only input is rejected inline and the dialog stays open;
  /// Cancel changes nothing.
  Future<void> _rename(ChatConversation convo) async {
    _renameCtl.text = convo.title;
    String? error;
    String rawTitle = convo.title;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF1F1F1F),
          title: Text('Rename conversation',
              style:
                  chalk(24, weight: FontWeight.w700, color: Colors.white)),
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
            onSubmitted: (_) async {
              final title = ChatHistoryStore.normalizeTitle(rawTitle);
              if (title == null) {
                setDialogState(() => error = 'Enter a title.');
              } else {
                Navigator.pop(ctx, true);
              }
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child:
                  Text('Cancel', style: chalk(18, color: Palette.lilac)),
            ),
            TextButton(
              onPressed: () {
                final title = ChatHistoryStore.normalizeTitle(rawTitle);
                if (title == null) {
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
    final ok = await _store.rename(convo.id, title);
    if (!mounted) return;
    if (ok) {
      setState(() {
        final i = _conversations.indexWhere((c) => c.id == convo.id);
        if (i >= 0) {
          _conversations[i] = ChatConversation(
            id: convo.id,
            title: title,
            createdAt: convo.createdAt,
            updatedAt: DateTime.now(),
            messages: convo.messages,
          );
          _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        }
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Could not rename "${convo.title}". Try again.',
            style: chalk(18)),
      ));
    }
  }

  /// Open the detail screen and apply what comes back: 'deleted' removes the
  /// row (safe return from an open-then-deleted conversation), an updated
  /// conversation replaces it (rename from detail), null leaves it alone.
  Future<void> _openDetail(ChatConversation convo) async {
    final result = await Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, animation, __) => FadeTransition(
          opacity: animation,
          child: ChatDetailScreen(conversation: convo, store: _store),
        ),
      ),
    );
    if (!mounted) return;
    if (result == 'deleted') {
      setState(() => _conversations.removeWhere((c) => c.id == convo.id));
    } else if (result is ChatConversation && result.id == convo.id) {
      setState(() {
        final i = _conversations.indexWhere((c) => c.id == convo.id);
        if (i >= 0) {
          _conversations[i] = result;
          _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        }
      });
    }
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return '${dt.month}/${dt.day}/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text('Chat History',
                style: chalk(32, weight: FontWeight.w700, color: Colors.white)),
          ),
          // Compact search: title + message text, case-insensitive, live as
          // you type. Same rounded/bordered row style as the list below.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded,
                      size: 20, color: Colors.white.withValues(alpha: .4)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _searchCtl,
                      onChanged: (v) => setState(() => _query = v),
                      style: chalk(19, color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Search conversations',
                        hintStyle: chalk(19,
                            color: Colors.white.withValues(alpha: .3)),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                  if (_query.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        _searchCtl.clear();
                        setState(() => _query = '');
                      },
                      child: Icon(Icons.clear_rounded,
                          size: 20,
                          color: Colors.white.withValues(alpha: .4)),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(
                        color: Palette.lilac, strokeWidth: 2))
                : _conversations.isEmpty
                    ? Center(
                        child: Text('No conversations yet',
                            style: chalk(22,
                                color: Colors.white.withValues(alpha: .35))))
                    : _visible.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 32),
                              child: Text(
                                  'No matches for "${_query.trim()}"',
                                  textAlign: TextAlign.center,
                                  style: chalk(22,
                                      color: Colors.white
                                          .withValues(alpha: .35))),
                            ),
                          )
                        : _historyList(),
          ),
        ],
      ),
    );
  }

  /// The conversation list itself, unchanged apart from search filtering and
  /// the per-row action menu. Swipe-to-delete is kept with the same confirm
  /// dialog (now naming the conversation); the menu offers Rename + Delete.
  Widget _historyList() {
    final shown = _visible;
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      itemCount: shown.length,
      itemBuilder: (context, i) {
        final convo = shown[i];
        return Dismissible(
          key: Key(convo.id),
          direction: DismissDirection.endToStart,
          background: Container(
            alignment: Alignment.centerRight,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.only(right: 20),
            decoration: BoxDecoration(
              color: Palette.blush.withValues(alpha: .3),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.delete_rounded,
                color: Palette.blush, size: 24),
          ),
          confirmDismiss: (_) => _confirmDelete(convo),
          onDismissed: (_) => _delete(convo),
          child: GestureDetector(
            onTap: () => _openDetail(convo),
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.08),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color:
                          Palette.lilac.withValues(alpha: .15),
                    ),
                    child: Center(
                      child: Text('L',
                          style: chalk(18,
                              weight: FontWeight.w700,
                              color: Palette.lilac)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Text(convo.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: chalk(20,
                                weight: FontWeight.w600,
                                color: Colors.white)),
                        const SizedBox(height: 2),
                        Text(
                            '${convo.messages.length} messages  •  ${_formatDate(convo.updatedAt)}',
                            style: chalk(15,
                                color: Colors.white
                                    .withValues(alpha: .3))),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert_rounded,
                        size: 20,
                        color: Colors.white.withValues(alpha: .4)),
                    color: const Color(0xFF1F1F1F),
                    padding: EdgeInsets.zero,
                    onSelected: (v) async {
                      if (v == 'rename') {
                        await _rename(convo);
                      } else if (v == 'delete') {
                        if (await _confirmDelete(convo)) {
                          await _delete(convo);
                        }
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
                            style:
                                chalk(18, color: Palette.blush)),
                      ),
                    ],
                  ),
                  Icon(Icons.chevron_right_rounded,
                      color:
                          Colors.white.withValues(alpha: .15)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
