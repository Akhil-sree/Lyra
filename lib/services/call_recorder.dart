import 'chat_history_store.dart';

typedef Messages = List<Map<String, String>>;

/// Keeps one history file per call, however many times it is saved.
///
/// The app autosaves whenever it is backgrounded, and the call can carry on
/// afterwards, so a later save must extend the same conversation.
class CallRecorder {
  final ChatHistoryStore _store;

  /// Receives only the messages not reported before, so learning state never
  /// counts the same correction twice. Failures never affect saving.
  final Future<void> Function(Messages newMessages)? _onNewMessages;

  CallRecorder(this._store, {Future<void> Function(Messages)? onNewMessages})
      : _onNewMessages = onNewMessages;

  /// Describes the current call; read when it is first saved.
  Map<String, String> Function() meta = () => const {};

  _Recording _current = _Recording();
  Future<void> _chain = Future.value();

  /// Saves the call so far. Writes are chained, never concurrent. A failed
  /// write is not marked saved, so the next save retries it.
  Future<void> save(Messages messages) {
    // Lyra's greeting alone is not a conversation.
    if (!messages.any((m) => m['role'] == 'user')) return _chain;
    final rec = _current;
    final msgs = List.of(messages);
    final details = meta();
    return _chain = _chain.then((_) async {
      if (rec.deleted || msgs.length <= rec.savedCount) return;
      try {
        final id = rec.id;
        if (id == null) {
          final before = rec.previous?.id;
          final earlier = before == null ? null : await _store.find(before);
          rec.id = (await _store.save(msgs,
                  meta: {
                    ...details,
                    if (earlier != null) 'continues': earlier.id,
                  },
                  title: earlier == null
                      ? null
                      : ChatHistoryStore.nextTitle(earlier.title)))
              .id;
        } else if (!await _store.updateMessages(id, msgs)) {
          // The learner deleted this conversation mid-call: respect that.
          rec.deleted = true;
          return;
        }
      } catch (_) {
        return;
      }
      final fresh = msgs.sublist(rec.savedCount);
      rec.savedCount = msgs.length;
      try {
        await _onNewMessages?.call(fresh);
      } catch (_) {}
    });
  }

  /// Completes when everything handed over so far is written.
  Future<void> get settled => _chain;

  /// The next saves extend a saved conversation of [count] messages.
  void resume(String id, int count) => _current = _Recording()
    ..id = id
    ..savedCount = count;

  /// The next save starts a new conversation linked to [id].
  void startAfter(String id) =>
      _current = _Recording()..previous = (_Recording()..id = id);

  /// [messages] fill this conversation; what follows goes into a linked one.
  Future<void> rollOver(Messages messages) {
    final full = _current;
    final done = finish(messages);
    _current.previous = full;
    return done;
  }

  /// Final save. The next [save] starts a new conversation.
  Future<void> finish(Messages messages) {
    final done = save(messages);
    _current = _Recording();
    return done;
  }
}

class _Recording {
  String? id;

  /// The full conversation that this one carries on.
  _Recording? previous;
  int savedCount = 0;
  bool deleted = false;
}
