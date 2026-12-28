import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class ChatConversation {
  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<Map<String, String>> messages;

  ChatConversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.messages,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'messages': messages,
      };

  factory ChatConversation.fromJson(Map<String, dynamic> json) =>
      ChatConversation(
        id: json['id'] as String,
        title: json['title'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        updatedAt: DateTime.parse(json['updatedAt'] as String),
        messages: (json['messages'] as List)
            .map((m) => Map<String, String>.from(m))
            .toList(),
      );
}

/// File-based history, one JSON file per conversation under
/// appDocuments/lyra_chats named by timestamp id.
/// Never stores API keys — only role/content turns.
/// Writes are atomic (tmp + rename) so a kill mid-write cannot corrupt a file.
class ChatHistoryStore {
  /// Cap on saved conversations; oldest trimmed on save.
  static const maxConversations = 200;

  /// Longest allowed user-edited title. Auto-derived titles stay ≤43 chars;
  /// renamed ones get more room without bloating list rows or files.
  static const maxTitleLength = 80;

  final Directory? _root;
  List<ChatConversation> _conversations = [];
  String? _dirPath;
  int _lastId = 0;

  /// [root] overrides the storage directory; production always uses
  /// appDocuments/lyra_chats.
  ChatHistoryStore({Directory? root}) : _root = root;

  Future<String> get _dir async {
    if (_dirPath != null) return _dirPath!;
    final dirPath = _root?.path ??
        '${(await getApplicationDocumentsDirectory()).path}/lyra_chats';
    final chatDir = Directory(dirPath);
    if (!await chatDir.exists()) {
      await chatDir.create(recursive: true);
    }
    _dirPath = dirPath;
    return _dirPath!;
  }

  Future<List<ChatConversation>> loadAll() async {
    final dirPath = await _dir;
    // Async directory walk: listSync() blocks the UI isolate, and this runs
    // while the drawer is opening.
    final files = <File>[];
    await for (final entity
        in Directory(dirPath).list(followLinks: false)) {
      if (entity is File && entity.path.endsWith('.json')) files.add(entity);
    }
    _conversations = [];
    for (final f in files) {
      try {
        final json = jsonDecode(await f.readAsString());
        final c = ChatConversation.fromJson(
            Map<String, dynamic>.from(json as Map));
        _conversations.add(c);
      } catch (_) {
        // Malformed file (partial write from an older build / disk error):
        // skip it rather than losing the whole history list.
        await _quarantine(f);
      }
    }
    _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return _conversations;
  }

  Future<void> _quarantine(File f) async {
    try {
      final bad = File('${f.path}.corrupt');
      await f.rename(bad.path);
    } catch (_) {}
  }

  Future<ChatConversation> save(List<Map<String, String>> messages) async {
    final dirPath = await _dir;
    final now = DateTime.now();
    final id = _nextId().toString();
    final convo = ChatConversation(
      id: id,
      title: _deriveTitle(messages),
      createdAt: now,
      updatedAt: now,
      messages: messages,
    );
    final target = File('$dirPath/$id.json');
    final tmp = File('$dirPath/$id.json.tmp');
    await tmp.writeAsString(jsonEncode(convo.toJson()), flush: true);
    if (await target.exists()) await target.delete();
    await tmp.rename(target.path);

    _conversations.insert(0, convo);
    await _trim(dirPath);
    return convo;
  }

  /// Replaces the messages of a saved conversation, keeping its id, title and
  /// createdAt. Returns false when the file no longer exists; storage errors
  /// throw, so the caller can tell "deleted" from "try again".
  Future<bool> updateMessages(
      String id, List<Map<String, String>> messages) async {
    final dirPath = await _dir;
    final file = File('$dirPath/$id.json');
    if (!await file.exists()) return false;
    final old = ChatConversation.fromJson(
        Map<String, dynamic>.from(jsonDecode(await file.readAsString())));
    final updated = ChatConversation(
      id: old.id,
      title: old.title,
      createdAt: old.createdAt,
      updatedAt: DateTime.now(),
      messages: messages,
    );
    final tmp = File('$dirPath/$id.json.tmp');
    await tmp.writeAsString(jsonEncode(updated.toJson()), flush: true);
    await tmp.rename(file.path);
    final i = _conversations.indexWhere((c) => c.id == id);
    if (i >= 0) {
      _conversations[i] = updated;
      _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
    return true;
  }

  /// Two saves started in the same clock tick used to pick the same filename
  /// and collide on rename. Ids stay plain microsecond integers — the stored
  /// format is unchanged — they are just nudged forward within a process.
  int _nextId() {
    final micros = DateTime.now().microsecondsSinceEpoch;
    _lastId = micros > _lastId ? micros : _lastId + 1;
    return _lastId;
  }

  Future<void> _trim(String dirPath) async {
    while (_conversations.length > maxConversations) {
      final old = _conversations.removeLast();
      try {
        final f = File('$dirPath/${old.id}.json');
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  /// Delete that reports whether the conversation is durably gone. True when
  /// the file was removed or was already absent (idempotent: repeated deletes
  /// and missing files are successes, not errors). False only when the id is
  /// unusable or storage itself failed — callers must not claim success then.
  Future<bool> delete(String id) async {
    bool removed = false;
    try {
      final dirPath = await _dir;
      // id is generated by us, but never trust a path built from it.
      final safe = id.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '');
      if (safe.isEmpty) return false;
      final file = File('$dirPath/$safe.json');
      if (await file.exists()) await file.delete();
      removed = true;
    } catch (_) {
      return false;
    }
    _conversations.removeWhere((c) => c.id == id);
    return removed;
  }

  /// Rename a conversation's persisted title. Trims whitespace, rejects empty
  /// titles, truncates to [maxTitleLength]. Reads the file (not just the
  /// in-memory list, which may be stale or from another store instance),
  /// rewrites it atomically, and refreshes the cached entry. Id, messages and
  /// createdAt are preserved; updatedAt moves to now so the renamed row
  /// resurfaces like any recently touched conversation. Returns false when
  /// the title is invalid or the file is missing/unreadable — and changes
  /// nothing in those cases.
  Future<bool> rename(String id, String newTitle) async {
    final title = normalizeTitle(newTitle);
    if (title == null) return false;
    try {
      final dirPath = await _dir;
      final safe = id.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '');
      if (safe.isEmpty) return false;
      final file = File('$dirPath/$safe.json');
      if (!await file.exists()) return false;
      final convo = ChatConversation.fromJson(
          Map<String, dynamic>.from(jsonDecode(await file.readAsString())));
      if (convo.id != id) return false;
      final now = DateTime.now();
      final updated = ChatConversation(
        id: convo.id,
        title: title,
        createdAt: convo.createdAt,
        updatedAt: now,
        messages: convo.messages,
      );
      final tmp = File('$dirPath/$safe.json.tmp');
      await tmp.writeAsString(jsonEncode(updated.toJson()), flush: true);
      await tmp.rename(file.path);
      final i = _conversations.indexWhere((c) => c.id == id);
      if (i >= 0) {
        _conversations[i] = updated;
        _conversations.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Validated title, or null when empty/whitespace-only. Pure and static so
  /// dialogs and tests share the exact rule the store enforces.
  static String? normalizeTitle(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    return t.length > maxTitleLength ? t.substring(0, maxTitleLength) : t;
  }

  String _deriveTitle(List<Map<String, String>> messages) {
    for (final m in messages) {
      if (m['role'] == 'user') {
        final text = m['content'] ?? '';
        if (text.length > 40) return '${text.substring(0, 40)}...';
        return text;
      }
    }
    return 'New conversation';
  }
}

/// Search the history list by title and message text. Trimmed,
/// case-insensitive substring match; an empty query returns the whole list.
/// Pure and synchronous: the list is capped at [ChatHistoryStore.maxConversations]
/// (200) small maps, so filtering on each keystroke is sub-millisecond and
/// needs no isolate — and it never touches storage, so searching cannot
/// modify or delete anything.
List<ChatConversation> filterConversations(
    List<ChatConversation> convos, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return List<ChatConversation>.of(convos);
  return convos.where((c) {
    if (c.title.toLowerCase().contains(q)) return true;
    for (final m in c.messages) {
      if ((m['content'] ?? '').toLowerCase().contains(q)) return true;
    }
    return false;
  }).toList();
}
