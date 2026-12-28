import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/learning_profile.dart';
import 'package:lyra/services/safe_file.dart';
import 'package:lyra/services/settings_store.dart';
import 'package:lyra/services/vocabulary_store.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('lyra_storage'));
  tearDown(() => root.deleteSync(recursive: true));

  test('atomic write replaces the old content and leaves no temp file',
      () async {
    final path = '${root.path}/a.json';
    await writeFileAtomically(path, 'old');
    await writeFileAtomically(path, 'new');
    expect(File(path).readAsStringSync(), 'new');
    expect(root.listSync(), hasLength(1));
  });

  test('a damaged profile is set aside, not overwritten by the next save',
      () async {
    final f = File('${root.path}/profile.json')..writeAsStringSync('{"goa');
    final store = LearnerProfileStore(root: root);
    final p = await store.load();
    await store.save(p.copyWith(goals: ['travel']));
    expect(File('${f.path}.corrupt').readAsStringSync(), '{"goa');
    expect((await store.load()).goals, ['travel']);
  });

  test('damaged vocabulary is set aside, not overwritten', () async {
    final f = File('${root.path}/vocab.json')..writeAsStringSync('[{"te');
    final store = VocabularyStore(root: root);
    expect(await store.load(), isEmpty);
    await store.add(const VocabEntry(term: 'market', display: 'market'));
    expect(File('${f.path}.corrupt').readAsStringSync(), '[{"te');
    expect(await store.load(), hasLength(1));
  });

  test('deleting learning data also deletes the set-aside copies', () async {
    File('${root.path}/vocab.json').writeAsStringSync('broken');
    File('${root.path}/profile.json').writeAsStringSync('broken');
    final vocab = VocabularyStore(root: root);
    final profile = LearnerProfileStore(root: root);
    await vocab.load();
    await profile.load();
    await vocab.clear();
    await profile.clear();
    expect(root.listSync(), isEmpty);
  });

  test('damaged settings load as empty instead of breaking startup', () async {
    for (final raw in ['{not json', '42']) {
      FlutterSecureStorage.setMockInitialValues({'lyra_configs': raw});
      expect(await SettingsStore().loadAll(), isEmpty);
    }
  });

  test('one damaged profile does not lose the others', () async {
    FlutterSecureStorage.setMockInitialValues({
      'lyra_configs': jsonEncode([
        'junk',
        {'apiKey': 'good', 'speechRate': 0.6, 'model': null},
      ]),
    });
    final all = await SettingsStore().loadAll();
    expect(all.single.apiKey, 'good');
    expect(all.single.speechRate, 0.6);
  });
}
