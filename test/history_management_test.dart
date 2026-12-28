import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/screens/chat_detail_screen.dart';
import 'package:lyra/screens/chat_history_screen.dart';
import 'package:lyra/services/chat_history_store.dart';

ChatConversation _convo(String id, String title, String userText) =>
    ChatConversation(
      id: id,
      title: title,
      createdAt: DateTime(2026, 10, 1),
      updatedAt: DateTime(2026, 10, 1),
      messages: [
        {'role': 'user', 'content': userText},
        {'role': 'assistant', 'content': 'Reply to $userText'},
      ],
    );

void main() {
  group('filterConversations', () {
    final convos = [
      _convo('1', 'Job interview practice', 'tell me about yourself'),
      _convo('2', 'Weekend travel plans', 'i love goa beaches'),
      _convo('3', 'Grammar lesson', 'past tense verbs'),
    ];

    test('empty query shows all conversations', () {
      expect(filterConversations(convos, ''), hasLength(3));
      expect(filterConversations(convos, '   '), hasLength(3));
    });

    test('title matching is case-insensitive and partial', () {
      expect(
          filterConversations(convos, 'interview').map((c) => c.id), ['1']);
      expect(
          filterConversations(convos, 'INTERVIEW').map((c) => c.id), ['1']);
      expect(filterConversations(convos, 'travel').map((c) => c.id), ['2']);
      expect(filterConversations(convos, '  grammar  ').map((c) => c.id), ['3']);
    });

    test('message content matches', () {
      expect(filterConversations(convos, 'goa').map((c) => c.id), ['2']);
      expect(
          filterConversations(convos, 'TELL ME ABOUT').map((c) => c.id), ['1']);
    });

    test('no match returns an empty list', () {
      expect(filterConversations(convos, 'quantum physics'), isEmpty);
    });

    test('searching never modifies the list', () {
      final before = convos.map((c) => c.id).toList();
      filterConversations(convos, 'interview');
      expect(convos.map((c) => c.id).toList(), before);
    });
  });

  group('rename persistence', () {
    late Directory root;
    late ChatHistoryStore store;

    setUp(() {
      root = Directory.systemTemp.createTempSync('lyra_hist_mgmt');
      store = ChatHistoryStore(root: root);
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('successful rename persists across reloads', () async {
      final saved = await store.save([
        {'role': 'user', 'content': 'hello'},
        {'role': 'assistant', 'content': 'Hi!'},
      ]);
      expect(await store.rename(saved.id, 'My trip'), isTrue);
      final reloaded =
          (await ChatHistoryStore(root: root).loadAll()).single;
      expect(reloaded.title, 'My trip');
      expect(reloaded.id, saved.id);
      expect(reloaded.messages, saved.messages);
      expect(
          reloaded.createdAt.toIso8601String(),
          saved.createdAt.toIso8601String());
    });

    test('rename trims whitespace', () async {
      final saved = await store.save([
        {'role': 'user', 'content': 'hello'},
      ]);
      expect(await store.rename(saved.id, '  spaced out  '), isTrue);
      expect((await store.loadAll()).single.title, 'spaced out');
    });

    test('rename rejects empty and whitespace-only titles', () async {
      final saved = await store.save([
        {'role': 'user', 'content': 'hello'},
      ]);
      expect(await store.rename(saved.id, ''), isFalse);
      expect(await store.rename(saved.id, '   '), isFalse);
      expect((await store.loadAll()).single.title, saved.title);
    });

    test('rename truncates to the maximum title length', () async {
      final saved = await store.save([
        {'role': 'user', 'content': 'hello'},
      ]);
      final long = 'x' * 200;
      expect(await store.rename(saved.id, long), isTrue);
      final title = (await store.loadAll()).single.title;
      expect(title, hasLength(ChatHistoryStore.maxTitleLength));
    });

    test('rename of a missing conversation fails gracefully', () async {
      expect(await store.rename('no-such-id', 'Whatever'), isFalse);
    });

    test('rename of a malformed file fails gracefully', () async {
      File('${root.path}/abc123.json').writeAsStringSync('{broken');
      expect(await store.rename('abc123', 'Whatever'), isFalse);
    });

    test('deleted conversations stay absent after reloading', () async {
      final a = await store.save([
        {'role': 'user', 'content': 'first'},
      ]);
      final b = await store.save([
        {'role': 'user', 'content': 'second'},
      ]);
      expect(await store.delete(a.id), isTrue);
      final loaded = await ChatHistoryStore(root: root).loadAll();
      expect(loaded.map((c) => c.id), [b.id]);
      expect(File('${root.path}/${a.id}.json').existsSync(), isFalse);
      expect(File('${root.path}/${b.id}.json').existsSync(), isTrue);
    });

    test('delete of a missing file succeeds idempotently', () async {
      final saved = await store.save([
        {'role': 'user', 'content': 'hello'},
      ]);
      expect(await store.delete(saved.id), isTrue);
      expect(await store.delete(saved.id), isTrue); // repeated attempt
      expect(await store.delete('never-existed'), isTrue);
      expect(await store.loadAll(), isEmpty);
    });

    test('delete rejects an unusable id without touching storage', () async {
      await store.save([
        {'role': 'user', 'content': 'hello'},
      ]);
      expect(await store.delete(''), isFalse);
      expect((await store.loadAll()), hasLength(1));
    });
  });

  group('history screen widgets', () {
    // NOTE: widget tests never touch the disk. Real file IO does not complete
    // inside testWidgets' fake-async zone, so the UI is driven with an
    // in-memory store that reuses the real title-validation rules. Durable
    // persistence itself is covered by the store tests above (plain test()).
    Future<void> pumpHistory(
        WidgetTester tester, FakeHistoryStore store) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ChatHistoryScreen(store: store)),
      ));
      await tester.pumpAndSettle();
    }

    Finder dialogField() => find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(TextField));

    Future<void> openMenu(WidgetTester tester, Finder menuIcon) async {
      await tester.tap(menuIcon);
      await tester.pumpAndSettle();
    }

    testWidgets('search filters as you type, clear restores all',
        (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'job interview tips please', 'job interview tips please'),
        _convo('2', 'plan my goa trip', 'plan my goa trip'),
      ]);
      await pumpHistory(tester, store);
      expect(find.text('job interview tips please'), findsOneWidget);
      expect(find.text('plan my goa trip'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'GOA');
      await tester.pumpAndSettle();
      expect(find.text('plan my goa trip'), findsOneWidget);
      expect(find.text('job interview tips please'), findsNothing);

      await tester.tap(find.byIcon(Icons.clear_rounded));
      await tester.pumpAndSettle();
      expect(find.text('job interview tips please'), findsOneWidget);
      expect(find.text('plan my goa trip'), findsOneWidget);
    });

    testWidgets('search with no matches shows the empty state',
        (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'job interview tips please', 'job interview tips please'),
        _convo('2', 'plan my goa trip', 'plan my goa trip'),
      ]);
      await pumpHistory(tester, store);
      await tester.enterText(find.byType(TextField).first, 'quantum physics');
      await tester.pumpAndSettle();
      expect(find.textContaining('No matches for'), findsOneWidget);
      // Nothing was deleted by searching.
      expect(store.items, hasLength(2));
    });

    testWidgets('rename via menu persists and updates the list',
        (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'job interview tips please', 'job interview tips please'),
        _convo('2', 'plan my goa trip', 'plan my goa trip'),
      ]);
      await pumpHistory(tester, store);
      await openMenu(
          tester, find.byIcon(Icons.more_vert_rounded).first);
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(dialogField(), '  My edited title  ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('My edited title'), findsOneWidget);
      expect(store.items.map((c) => c.title), contains('My edited title'));
    });

    testWidgets('rename cancel leaves the title unchanged', (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'job interview tips please', 'job interview tips please'),
      ]);
      await pumpHistory(tester, store);
      await openMenu(
          tester, find.byIcon(Icons.more_vert_rounded).first);
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(dialogField(), 'Changed mind');
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('job interview tips please'), findsOneWidget);
      expect(find.text('Changed mind'), findsNothing);
      expect(store.items.single.title, 'job interview tips please');
    });

    testWidgets('rename rejects an empty title and keeps the dialog open',
        (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'job interview tips please', 'job interview tips please'),
      ]);
      await pumpHistory(tester, store);
      await openMenu(
          tester, find.byIcon(Icons.more_vert_rounded).first);
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(dialogField(), '   ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a title.'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('delete cancel leaves history untouched', (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'job interview tips please', 'job interview tips please'),
        _convo('2', 'plan my goa trip', 'plan my goa trip'),
      ]);
      await pumpHistory(tester, store);
      await openMenu(
          tester, find.byIcon(Icons.more_vert_rounded).first);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      // The confirm dialog names the conversation.
      expect(
          find.text(
              'Delete "job interview tips please"? This cannot be undone.'),
          findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.items, hasLength(2));
    });

    testWidgets('delete confirm removes only that conversation',
        (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'job interview tips please', 'job interview tips please'),
        _convo('2', 'plan my goa trip', 'plan my goa trip'),
      ]);
      await pumpHistory(tester, store);
      await openMenu(
          tester, find.byIcon(Icons.more_vert_rounded).last);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(find.text('plan my goa trip'), findsNothing);
      expect(find.text('job interview tips please'), findsOneWidget);
      expect(store.items, hasLength(1));
      expect(store.items.single.title, 'job interview tips please');
    });
  });

  group('detail screen management', () {
    testWidgets('header shows the conversation title', (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'hello detail', 'hello detail'),
      ]);
      await tester.pumpWidget(MaterialApp(
        home: ChatDetailScreen(
            conversation: store.items.single, store: store),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('hello detail'), findsWidgets);
    });

    testWidgets('deleting the open conversation pops back safely',
        (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'delete me please', 'delete me please'),
      ]);
      Object? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await Navigator.push(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => ChatDetailScreen(
                        conversation: store.items.single, store: store),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('delete me please'), findsWidgets);

      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      // Back on the list: the detail is gone and reported 'deleted'.
      expect(result, 'deleted');
      expect(find.text('open'), findsOneWidget);
      expect(store.items, isEmpty);
    });

    testWidgets('renaming from detail updates storage', (tester) async {
      final store = FakeHistoryStore([
        _convo('1', 'rename me please', 'rename me please'),
      ]);
      Object? result;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await Navigator.push(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => ChatDetailScreen(
                        conversation: store.items.single, store: store),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField)),
          'Renamed from detail');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      // Popped back with the updated conversation.
      expect(find.text('open'), findsOneWidget);
      expect(result, isA<ChatConversation>());
      expect((result as ChatConversation).title, 'Renamed from detail');
      expect(store.items.single.title, 'Renamed from detail');
    });
  });
}

/// In-memory history store for widget tests: same observable behavior as the
/// real store (including the shared title-validation rules) without disk IO,
/// which cannot complete inside testWidgets' fake-async zone. Durable
/// persistence is covered separately by the store tests above.
class FakeHistoryStore extends ChatHistoryStore {
  FakeHistoryStore([List<ChatConversation>? seed])
      : items = List<ChatConversation>.of(seed ?? []);

  final List<ChatConversation> items;

  @override
  Future<List<ChatConversation>> loadAll() async {
    final out = List<ChatConversation>.of(items);
    out.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return out;
  }

  @override
  Future<bool> delete(String id) async {
    items.removeWhere((c) => c.id == id);
    return true;
  }

  @override
  Future<bool> rename(String id, String newTitle) async {
    final title = ChatHistoryStore.normalizeTitle(newTitle);
    if (title == null) return false;
    final i = items.indexWhere((c) => c.id == id);
    if (i < 0) return false;
    final c = items[i];
    items[i] = ChatConversation(
      id: c.id,
      title: title,
      createdAt: c.createdAt,
      updatedAt: DateTime.now(),
      messages: c.messages,
    );
    items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return true;
  }
}
