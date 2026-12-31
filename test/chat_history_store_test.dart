import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/chat_history_store.dart';

void main() {
  late Directory root;
  late ChatHistoryStore store;
  late List<Map<String, String>> existing;

  setUp(() {
    root = Directory.systemTemp.createTempSync('lyra_history');
    store = ChatHistoryStore(root: root);
    existing = [
      {'role': 'user', 'content': 'hello'},
      {'role': 'assistant', 'content': 'Hi there!'},
    ];
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('loads conversations that a previous build wrote', () async {
    await store.save(existing);
    final loaded = await ChatHistoryStore(root: root).loadAll();
    expect(loaded, hasLength(1));
    expect(loaded.first.title, 'hello');
    expect(loaded.first.messages, existing);
  });

  test('save appends a new conversation, newest first', () async {
    await store.save(existing);
    await store.save([
      {'role': 'user', 'content': 'second call'},
    ]);
    final loaded = await store.loadAll();
    expect(loaded, hasLength(2));
    expect(loaded.first.title, 'second call');
    expect(loaded.first.messages, hasLength(1));
  });

  test('titles and timestamps survive a reload', () async {
    final saved = await store.save(existing);
    final loaded = (await ChatHistoryStore(root: root).loadAll()).single;
    expect(loaded.id, saved.id);
    expect(loaded.title, saved.title);
    expect(
        loaded.createdAt.toIso8601String(), saved.createdAt.toIso8601String());
  });

  test('a malformed file is quarantined, the rest still loads', () async {
    await store.save(existing);
    File('${root.path}/broken.json').writeAsString('{not json');

    final loaded = await ChatHistoryStore(root: root).loadAll();
    expect(loaded, hasLength(1));
    expect(File('${root.path}/broken.json.corrupt').existsSync(), isTrue);
  });

  test('writes are atomic: no .tmp file survives a completed save', () async {
    await store.save(existing);
    expect(root.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
    expect(
        root.listSync().where((f) => f.path.endsWith('.json')), hasLength(1));
  });

  test('stored files never contain a key', () async {
    await store.save(existing);
    for (final f in root.listSync().whereType<File>()) {
      final body = await f.readAsString();
      expect(body, isNot(contains('sk-or-v1')));
      expect(body, isNot(contains('Bearer')));
      expect(jsonDecode(body), isA<Map<String, dynamic>>());
    }
  });

  test('delete removes the file and the entry', () async {
    final convo = await store.save(existing);
    await store.delete(convo.id);
    expect(await store.loadAll(), isEmpty);
    expect(File('${root.path}/${convo.id}.json').existsSync(), isFalse);
  });

  test('a path-like id cannot escape the chat directory', () async {
    await store.delete('../../lyra_configs');
    expect(root.listSync(), isEmpty);
  });

  test('save never blocks the caller synchronously', () async {
    var done = false;
    final fut = store.save(existing).then((_) => done = true);
    // Persistence must be handed back as pending work, not run inline on the
    // isolate that pressed the button.
    expect(done, isFalse);
    await fut;
    expect(done, isTrue);
  });

  test('concurrent saves each land exactly once', () async {
    await Future.wait([
      store.save([
        {'role': 'user', 'content': 'a'}
      ]),
      store.save([
        {'role': 'user', 'content': 'b'}
      ]),
      store.save([
        {'role': 'user', 'content': 'c'}
      ]),
    ]);
    expect((await store.loadAll()).length, 3);
    expect(root.listSync().whereType<File>(), hasLength(3));
  });

  test('conversation limit is enforced on save', () async {
    for (var i = 0; i < ChatHistoryStore.maxConversations; i++) {
      await store.save([
        {'role': 'user', 'content': 'call $i'},
      ]);
    }
    expect((await store.loadAll()).length, ChatHistoryStore.maxConversations);

    await store.save([
      {'role': 'user', 'content': 'one too many'},
    ]);
    final ids = root
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .toList();
    expect(ids, hasLength(ChatHistoryStore.maxConversations));
  });
}
