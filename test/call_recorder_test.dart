import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/call_recorder.dart';
import 'package:lyra/services/chat_history_store.dart';

Map<String, String> user(String s) => {'role': 'user', 'content': s};
Map<String, String> lyra(String s) => {'role': 'assistant', 'content': s};

class FlakyStore extends ChatHistoryStore {
  FlakyStore({super.root});
  bool fail = true;
  @override
  Future<ChatConversation> save(List<Map<String, String>> messages,
          {Map<String, String> meta = const {}, String? title}) =>
      fail
          ? Future.error(const FileSystemException('full'))
          : super.save(messages);
}

void main() {
  late Directory root;
  late ChatHistoryStore store;
  setUp(() {
    root = Directory.systemTemp.createTempSync('lyra_recorder');
    store = ChatHistoryStore(root: root);
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('messages after an autosave extend the same conversation', () async {
    final learned = <List<Map<String, String>>>[];
    final rec = CallRecorder(store, onNewMessages: (m) async => learned.add(m));
    final history = [user('one'), lyra('1')];
    await rec.save(history);
    await rec.save(history); // nothing new
    history.addAll([user('two'), lyra('2')]);
    await rec.finish(history);

    final all = await store.loadAll();
    expect(all.single.messages, history);
    expect(learned.map((m) => m.first['content']), ['one', 'two'],
        reason: 'each message is learned from once');
  });

  test('a finished call is not extended by the next one', () async {
    final rec = CallRecorder(store);
    rec.finish([user('first')]); // deliberately not awaited
    await rec.save([user('second')]);
    expect((await store.loadAll()).map((c) => c.title),
        unorderedEquals(['first', 'second']));
  });

  test('a continued chat grows, and learns only from what is new', () async {
    final first =
        await store.save([user('one'), lyra('1')], meta: {'tone': 'x'});
    final learned = <String?>[];
    final rec = CallRecorder(store,
        onNewMessages: (m) async => learned.addAll(m.map((x) => x['content'])));
    rec.resume(first.id, 2);
    await rec.finish([user('one'), lyra('1'), user('two'), lyra('2')]);
    final c = (await store.loadAll()).single;
    expect((c.id, c.messages.length, c.meta['tone']), (first.id, 4, 'x'));
    expect(learned, ['two', '2']);
  });

  test('a full chat goes on in linked ones', () async {
    final rec = CallRecorder(store);
    rec.rollOver([user('Travel'), lyra('1')]); // deliberately not awaited
    rec.rollOver([user('more'), lyra('2')]);
    await rec.finish([user('end'), lyra('3')]);
    final all = {for (final c in await store.loadAll()) c.title: c};
    expect(all.keys, unorderedEquals(['Travel', 'Travel (2)', 'Travel (3)']));
    expect(all['Travel (2)']!.meta['continues'], all['Travel']!.id);
    expect(all['Travel (3)']!.meta['continues'], all['Travel (2)']!.id);
  });

  test('a rename during the call survives the next save', () async {
    final rec = CallRecorder(store);
    await rec.save([user('one')]);
    await store.rename((await store.loadAll()).single.id, 'My title');
    await rec.finish([user('one'), lyra('1')]);
    final c = (await store.loadAll()).single;
    expect(c.title, 'My title');
    expect(c.messages, hasLength(2));
  });

  test('a conversation deleted during the call stays deleted', () async {
    final rec = CallRecorder(store);
    await rec.save([user('one')]);
    await store.delete((await store.loadAll()).single.id);
    await rec.finish([user('one'), lyra('1')]);
    expect(await store.loadAll(), isEmpty);
  });

  test('a failed write is retried in full by the next save', () async {
    final flaky = FlakyStore(root: root);
    final rec = CallRecorder(flaky);
    await rec.save([user('one')]);
    flaky.fail = false;
    await rec.finish([user('one'), lyra('1')]);
    expect((await store.loadAll()).single.messages, hasLength(2));
  });

  test('a learning failure does not break later saves', () async {
    final rec = CallRecorder(store,
        onNewMessages: (_) async => throw StateError('learning broke'));
    await rec.save([user('one')]);
    await rec.finish([user('one'), lyra('1')]);
    expect((await store.loadAll()).single.messages, hasLength(2));
  });
}
