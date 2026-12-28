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

  _Recording _current = _Recording();
  Future<void> _chain = Future.value();

  /// Saves the call so far. Writes are chained, never concurrent. A failed
  /// write is not marked saved, so the next save retries it.
  Future<void> save(Messages messages) {
    final rec = _current;
    final msgs = List.of(messages);
    return _chain = _chain.then((_) async {
      if (rec.deleted || msgs.length <= rec.savedCount) return;
      try {
        final id = rec.id;
        if (id == null) {
          rec.id = (await _store.save(msgs)).id;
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

  /// Final save. The next [save] starts a new conversation.
  Future<void> finish(Messages messages) {
    final done = save(messages);
    _current = _Recording();
    return done;
  }
}

class _Recording {
  String? id;
  int savedCount = 0;
  bool deleted = false;
}
