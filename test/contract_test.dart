/// What a painter, a highlighter or a marker can count on, over every corpus
/// piece.
library;

import 'dart:io';

import 'package:portee/portee.dart';
import 'package:test/test.dart';

import 'layout/support/fake_measurer.dart';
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

  test('the line\'s track goes right but at a repeat or jump, and stands '
      'where the playhead does at every knot and back', () {
    var leaps = 0;
    for (final file in _corpus) {
      final (:score, :layout) = oneLineOf(file.readAsStringSync());
      final timeline = Timeline(score);
      final track = LineTrack(layout, timeline);
      final knots = track.knots;
      final drawn = layout.systemAt(0).bars;
      final drawnAfter = {
        for (var i = 1; i < drawn.length; i++)
          drawn[i - 1].measure: drawn[i].measure,
      };
      final played = timeline.bars;

      expect(knots.first.seconds, 0, reason: file.path);
      expect(knots.last.seconds, timeline.totalSeconds, reason: file.path);
      for (final (i, knot) in knots.indexed) {
        final reason = '${file.path}: knot $i';
        final point = PlaybackPoint(
          bar: knot.bar,
          offset: knot.offset.wholeNotes.toDouble(),
          next: played.elementAtOrNull(knot.bar.index + 1),
        );
        final back = track.secondsAt(knot.x, near: knot.seconds);

        expect(layout.playheadIn(0, point), closeTo(knot.x, 1e-9));
        expect(back, closeTo(knot.seconds, 1e-9), reason: reason);
        expect(track.xAt(back), closeTo(knot.x, 1e-9), reason: reason);
        if (i == 0) {
          continue;
        }
        final before = knots[i - 1];
        if (knot.seconds > before.seconds) {
          expect(knot.x, greaterThanOrEqualTo(before.x), reason: reason);
          final mid = (before.seconds + knot.seconds) / 2;
          expect(
            track.xAt(mid),
            layout.playheadIn(0, timeline.pointAt(mid)!),
            reason: reason,
          );
          expect(
            track.secondsAt(track.xAt(mid), near: mid),
            closeTo(mid, 1e-9),
            reason: reason,
          );
          continue;
        }
        leaps++;
        expect(knot.seconds, before.seconds, reason: reason);
        expect(knot.bar.index, before.bar.index + 1, reason: reason);
        expect(
          before.offset.wholeNotes * Fraction(4),
          before.bar.length,
          reason: reason,
        );
        expect(knot.offset, Moment.zero, reason: reason);
        expect(
          drawnAfter[before.bar.measure],
          isNot(knot.bar.measure),
          reason: reason,
        );
      }
    }
    expect(leaps, greaterThan(0));
  });

  test('the line in play order draws each played bar once, in order, an '
      'event\'s ink shared out among the copies of its bar, one per pass, '
      'and its track only goes right; a piece with nothing to unroll draws '
      'as the page line', () {
    var compared = 0;
    for (final file in _corpus) {
      final (:score, layout: page) = oneLineOf(file.readAsStringSync());
      final timeline = Timeline(score);
      final layout = SheetLayout.unrolled(
        score,
        timeline,
        text: const FakeMeasurer(),
      );
      final system = layout.systemAt(0);
      final played = timeline.bars;
      final reason = file.path;

      expect(
        [for (final bar in system.bars) (bar.measure, bar.pass)],
        [for (final bar in played) (bar.measure, bar.pass)],
        reason: reason,
      );
      final copies = <MeasureId, List<PlacedBar>>{};
      for (final bar in system.bars) {
        (copies[bar.measure] ??= []).add(bar);
      }
      final owners = {
        for (final drawable in system.drawables)
          if (drawable.owner case ElementOwner(:final ref)) ref,
      };
      for (final ref in owners) {
        final drawn = copies[score.lookup(ref.event)!.ref.measure]!;
        if (drawn.length < 2) {
          continue;
        }
        Box? all;
        final passes = <Drawable>[];
        for (final copy in drawn) {
          final box = layout.boundsOf(ref, pass: copy.pass!)!;
          final drawables = layout.drawablesOf(ref, pass: copy.pass!).toList();
          final middle = (box.left + box.right) / 2;
          expect(
            copy.left <= middle && middle <= copy.right,
            isTrue,
            reason: '$reason: $ref on pass ${copy.pass}',
          );
          expect(
            drawables.map((d) => d.bounds).reduce((a, b) => a.union(b)),
            box,
            reason: '$reason: $ref on pass ${copy.pass}',
          );
          all = all?.union(box) ?? box;
          passes.addAll(drawables);
        }
        expect(all, system.boundsOf(ElementOwner(ref)), reason: reason);
        expect(
          passes,
          unorderedEquals(system.drawablesOf(ElementOwner(ref))),
          reason: reason,
        );
      }
      final knots = LineTrack(layout, timeline).knots;
      expect(knots.last.seconds, timeline.totalSeconds, reason: reason);
      for (var i = 1; i < knots.length; i++) {
        expect(knots[i].x, greaterThan(knots[i - 1].x), reason: '$reason $i');
        expect(
          knots[i].seconds,
          greaterThan(knots[i - 1].seconds),
          reason: '$reason $i',
        );
      }
      if (played.length == score.measures.length &&
          score.measures.every(
            (column) =>
                !column.repeatStart &&
                column.repeatEnd == null &&
                column.volta == null &&
                column.navigation.isEmpty &&
                (column.barline != Barline.finalBar ||
                    identical(column, score.measures.last)),
          )) {
        compared++;
        expect(
          system.drawables.length,
          page.systemAt(0).drawables.length,
          reason: reason,
        );
        expect(
          [for (final drawable in system.drawables) drawable.bounds],
          [for (final drawable in page.systemAt(0).drawables) drawable.bounds],
          reason: reason,
        );
      }
    }
    expect(compared, greaterThan(_corpus.length ~/ 2));
  });

  test('the pinned heads tile the line from 0 to its width, each on visible '
      'staves, and the first draws the line\'s own head from x 0', () {
    const signs = {InkRole.clef, InkRole.keySignature, InkRole.timeSignature};
    String place(GlyphDraw draw, double dx) =>
        '${draw.glyph.name} ${draw.staff} '
        '${(draw.origin.x + dx).toStringAsFixed(6)} '
        '${draw.origin.y.toStringAsFixed(6)}';
    for (final file in _corpus) {
      final (score: _, :layout) = oneLineOf(file.readAsStringSync());
      final system = layout.systemAt(0);
      final first = layout.pinnedHeadIn(0, 0);
      final reason = file.path;
      var head = first;
      while (head.to < system.width) {
        final next = layout.pinnedHeadIn(0, head.to);
        expect(next.from, head.to, reason: reason);
        expect(next.to, greaterThan(next.from), reason: reason);
        head = next;
      }
      for (var x = 0.0; x < system.width; x += 7) {
        final at = layout.pinnedHeadIn(0, x);
        expect(at.from <= x && x < at.to, isTrue, reason: '$reason at $x');
        for (final drawable in at.drawables) {
          expect(signs, contains(drawable.ink), reason: reason);
          expect(system.staffOf(drawable.staff!), isNotNull, reason: reason);
        }
      }
      final bar = system.bars.first;
      expect(
        [
          for (final draw in first.drawables.cast<GlyphDraw>())
            place(draw, bar.left),
        ]..sort(),
        [
          for (final draw in system.drawables.whereType<GlyphDraw>())
            if (signs.contains(draw.ink) &&
                draw.bounds.left < bar.time.xAt(Moment.zero))
              place(draw, 0),
        ]..sort(),
        reason: reason,
      );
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
