import 'dart:convert';
import 'dart:io';

/// Replaces [path] with [content] in one step. The old file is never deleted
/// first, so a kill at any moment leaves either the old or the new version.
Future<void> writeFileAtomically(String path, String content) async {
  final tmp = File('$path.tmp');
  await tmp.writeAsString(content, flush: true);
  await tmp.rename(path);
}

/// Reads and parses a JSON file, or returns null when it is missing. A file
/// that cannot be parsed is moved to `<path>.corrupt`, so the next save cannot
/// overwrite data that might still be recoverable.
Future<T?> readJsonFile<T>(String path, T Function(Object? json) parse) async {
  final file = File(path);
  if (!await file.exists()) return null;
  final bytes = await file.readAsBytes();
  try {
    return parse(jsonDecode(utf8.decode(bytes)));
  } catch (_) {
    try {
      await file.rename('$path.corrupt');
    } catch (_) {}
    return null;
  }
}

/// Deletes [path] and any leftover copies of it.
Future<void> deleteFileAndCopies(String path) async {
  for (final p in [path, '$path.tmp', '$path.corrupt']) {
    final f = File(p);
    if (await f.exists()) await f.delete();
  }
}
