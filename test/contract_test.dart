/// What a painter, a highlighter or a marker can count on, over every corpus
/// piece.
library;

import 'dart:io';

import 'package:portee/portee.dart';
import 'package:test/test.dart';

import 'snapshot.dart';

final List<File> _corpus = [
  for (final file in Directory('tool/check/corpus').listSync(recursive: true))
    if (file is File && file.path.endsWith('.musicxml')) file,
]..sort((a, b) => a.path.compareTo(b.path));

/// The staves whose lines [drawable] crosses.
int _crossed(Drawable drawable, SystemLayout system) => system.staves
    .where(
      (staff) =>
          drawable.bounds.top < staff.top + staffHeight &&
          drawable.bounds.bottom > staff.top,
    )
    .length;

bool _spansStaves(Drawable drawable, SystemLayout system, Score score) =>
    switch (drawable.ink) {
      InkRole.brace => true,
      InkRole.partName => score.parts.any((part) => part.staves.length > 1),
      InkRole.barline => _crossed(drawable, system) > 1,
      _ => false,
    };

void main() {
  test('every drawable is on its staff, unless it spans staves', () {
    for (final file in _corpus) {
      final (:score, :layout) = oneLineOf(file.readAsStringSync());
      final system = layout.systemAt(0);
      for (final drawable in system.drawables) {
        final reason = '${file.path}: $drawable';
        if (drawable.staff case final staff?) {
          expect(system.staffOf(staff), isNotNull, reason: reason);
        } else {
          expect(_spansStaves(drawable, system, score), isTrue, reason: reason);
        }
        if (drawable.owner case ElementOwner(:final ref)) {
          expect(drawable.staff, ref.event.staff, reason: reason);
        }
      }
    }
  });
}
