import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/snapshot.dart';

const _corpus = '../tool/check/corpus';
const _snapshots = 'test/snapshots';
const _update =
    'UPDATE_SNAPSHOTS=1 fvm dart test test/snapshot_test.dart, then read '
    'the diff';

/// `set/piece` of every file under [root] with [extension].
Set<String> _namesUnder(String root, String extension) {
  final directory = Directory(root);
  return {
    if (directory.existsSync())
      for (final file in directory.listSync(recursive: true))
        if (file is File && file.path.endsWith(extension))
          file.path.substring(
            root.length + 1,
            file.path.length - extension.length,
          ),
  };
}

void main() {
  final update = Platform.environment['UPDATE_SNAPSHOTS'] == '1';
  final pieces = _namesUnder(_corpus, '.musicxml').toList()..sort();

  test('every snapshot belongs to a corpus piece', () {
    final orphans = _namesUnder(_snapshots, '.json').difference(pieces.toSet());
    if (update) {
      for (final orphan in orphans) {
        File('$_snapshots/$orphan.json').deleteSync();
      }
      return;
    }
    expect(orphans, isEmpty, reason: _update);
  });

  for (final piece in pieces) {
    test('$piece engraves and plays as its snapshot', () {
      final actual = snapshotOf(
        File('$_corpus/$piece.musicxml').readAsStringSync(),
      );
      final snapshot = File('$_snapshots/$piece.json');
      if (update) {
        snapshot
          ..createSync(recursive: true)
          ..writeAsStringSync(actual);
        return;
      }
      expect(snapshot.existsSync(), isTrue, reason: _update);
      _expectSameLines(actual, snapshot.readAsStringSync());
    });
  }
}

/// Fails with the first lines that moved rather than the whole of two long
/// strings.
void _expectSameLines(String actual, String expected) {
  if (actual == expected) {
    return;
  }
  const splitter = LineSplitter();
  final now = splitter.convert(actual);
  final before = splitter.convert(expected);
  final moved = [
    for (var i = 0; i < now.length || i < before.length; i++)
      if (i >= now.length || i >= before.length || now[i] != before[i]) i,
  ];
  String line(List<String> of, int i) => i < of.length ? of[i] : '(none)';
  fail(
    [
      '${moved.length} lines differ ($_update). The first:',
      for (final i in moved.take(5))
        'line ${i + 1}\n  was ${line(before, i)}\n  now ${line(now, i)}',
    ].join('\n'),
  );
}
