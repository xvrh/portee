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
  test('a curve\'s outline is its centreline, midThickness wide at the '
      'middle', () {
    const curve = CurveDraw(
      start: SpPoint.zero,
      control1: SpPoint(1, -2),
      control2: SpPoint(3, -2),
      end: SpPoint(4, 0),
      endThickness: 0.1,
      midThickness: 0.3,
      ink: InkRole.slur,
    );
    final [a, b, c, d, e, f] = curve.outline;
    SpPoint middle(SpPoint p0, SpPoint p1, SpPoint p2, SpPoint p3) => SpPoint(
      (p0.x + 3 * p1.x + 3 * p2.x + p3.x) / 8,
      (p0.y + 3 * p1.y + 3 * p2.y + p3.y) / 8,
    );

    expect([a, d], [curve.start, curve.end]);
    expect(
      middle(d, e, f, a).y - middle(a, b, c, d).y,
      closeTo(curve.midThickness, 1e-12),
    );
  });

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

  test('reading a file twice gives the same notes, and every attack names a '
      'drawn head', () {
    for (final file in _corpus) {
      final xml = file.readAsStringSync();
      final (:score, :layout) = oneLineOf(xml);
      final heads = {
        for (final drawable in layout.systemAt(0).drawables)
          if (drawable case GlyphDraw(
            ink: InkRole.notehead,
            owner: ElementOwner(:final NoteRef ref),
          ))
            ref,
      };
      final struck = [for (final a in Timeline(score).attacks) a.note];
      final hidden = {
        for (final part in score.parts)
          if (part.hidden)
            for (final staff in part.staves) staff.id,
      };

      expect(
        [for (final a in Timeline(scoreFromMusicXml(xml)).attacks) a.note],
        struck,
        reason: file.path,
      );
      expect(
        struck.where(
          (note) => !hidden.contains(note.event.staff) && !heads.contains(note),
        ),
        isEmpty,
        reason: file.path,
      );
    }
  });
}
