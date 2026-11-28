import 'package:khuur_score_layout/src/drawable.dart';
import 'package:khuur_score_layout/src/geometry.dart';
import 'package:khuur_score_layout/src/sheet_layout.dart';
import 'package:khuur_score_model/khuur_score_model.dart';
import 'package:test/test.dart';

import '../../khuur_score_model/test/editor/editor.dart';
import '../../khuur_score_model/test/support.dart' show hidePart;
import 'support/bars.dart';
import 'support/fake_measurer.dart';

SheetLayout sheetOf(Score score, {double width = 120}) =>
    SheetLayout(score, width: width, text: const FakeMeasurer());

/// Six bars on a treble and a bass staff, in three systems of two bars.
Score threeSystems() => after(beatsScore(6, clefs: [Clef.treble, Clef.bass]), [
  const SetBreak(MeasureId(3002), LayoutBreak.system),
  const SetBreak(MeasureId(3004), LayoutBreak.system),
]);

/// The box [index]'s system draws [ref] in, in sheet space.
Box headBox(SheetLayout layout, int index, EventRef ref) => layout
    .systemAt(index)
    .boundsOf(ElementOwner(ref))!
    .shift(
      0,
      layout.tops[index],
    );

double xOf(SheetLayout layout, int index, ScorePoint point) =>
    layout.systemAt(index).barOf(point.measure)!.time.xAt(point.offset);

void main() {
  group('overlays need no layout', () {
    late Score score;
    late SheetLayout layout;

    setUp(() {
      score = threeSystems();
      layout = sheetOf(score);
      expect(layout.systemCount, 3);
      expect(layout.firstBarOf(1), barId(2));
      expect(layout.firstBarOf(2), barId(4));
    });

    test('a ref made before SetMeter moved its event to another bar, on '
        'another system, still gives the event\'s box', () {
      final old = eventRef(204, bar: 1);
      final rebarred = after(beatsScore(4), [
        const SetMeter(from: MeasureId(3000), meter: Meter.threeFour),
      ]);
      final layout = sheetOf(rebarred, width: 40);
      final found = rebarred.lookup(old)!;
      expect(found.ref.measure, isNot(old.measure));
      final index = layout.systemOfRef(old)!;
      expect(index, layout.systemOf(found.ref.measure));
      expect(index, isNot(layout.systemOf(old.measure)));
      expect(layout.boundsOf(old), headBox(layout, index, found.ref));
      expect(layout.boundsOf(found.ref), layout.boundsOf(old));
    });

    test(
      'an event or a playhead on a bar not in the score gives '
      'no box, and an event still in the score is found from a stale bar',
      () {
        const gone = MeasureId(3999);
        expect(
          layout.boundsOf(
            const EventRef(
              measure: gone,
              staff: StaffId(2000),
              id: EventId(999),
            ),
          ),
          isNull,
        );
        expect(
          layout.boundsOf(
            const EventRef(measure: gone, staff: StaffId(2000), id: EventId(1)),
          ),
          layout.boundsOf(eventRef(1)),
        );
        expect(
          layout.playheadAt(
            const PlaybackPoint(
              bar: PlayedBar(measure: gone, pass: 1, start: 0, end: 1),
              offset: 0,
            ),
          ),
          isNull,
        );
      },
    );
  });

  group('the playing column', () {
    EventRef bassRef(int id) =>
        EventRef(measure: barId(0), staff: staffId(1), id: EventId(id));

    test('reaches across a note and a rest that start together, on both '
        'staves, and down the whole system', () {
      final layout = sheetOf(
        scoreOf([
          [
            staffOf([chordOf(1, 'C6'), chordOf(2, 'B4')]),
            staffOf([
              restOf(21, NoteValue.quarter),
              chordOf(22, 'G3'),
            ], clef: Clef.bass),
          ],
        ]),
      );
      final system = layout.systemAt(0);
      final high = system.boundsOf(
        ElementOwner(NoteRef(eventRef(1), const NoteId(10))),
      )!;
      final rest = system.boundsOf(ElementOwner(bassRef(21)))!;
      final across = high.union(rest);

      expect(
        layout.playingIn(0, [eventRef(1), bassRef(21)]),
        Box(across.left, 0, across.right, layout.heightOf(0)),
      );
      expect(
        layout.playingIn(0, [eventRef(2)])!.height,
        layout.heightOf(0),
        reason: 'a note in the staff is as tall as one above it',
      );
    });

    test('keeps to the events that started last, not one held from '
        'earlier', () {
      final layout = sheetOf(
        scoreOf([
          [
            staffOf([chordOf(1, 'C5'), chordOf(2, 'D5')]),
            staffOf([
              chordOf(21, 'C3', value: NoteValue.whole),
            ], clef: Clef.bass),
          ],
        ]),
      );
      final moving = layout.systemAt(0).boundsOf(ElementOwner(eventRef(2)))!;

      final column = layout.playingIn(0, [eventRef(2), bassRef(21)])!;

      expect([column.left, column.right], [moving.left, moving.right]);
    });

    test('keeps to the note on the downbeat, not a bar rest centred on '
        'another staff', () {
      final layout = sheetOf(
        scoreOf([
          [
            staffOf([chordOf(1, 'D4'), chordOf(2, 'D4')]),
            staffOf([
              MeasureRest(id: const EventId(21), span: whole.length),
            ], clef: Clef.bass),
          ],
        ]),
      );
      final note = layout.systemAt(0).boundsOf(ElementOwner(eventRef(1)))!;

      final column = layout.playingIn(0, [eventRef(1), bassRef(21)])!;

      expect([column.left, column.right], [note.left, note.right]);
    });

    test('reaches across the bar rests when only they are playing', () {
      final layout = sheetOf(
        scoreOf([
          [
            staffOf([MeasureRest(id: const EventId(1), span: whole.length)]),
            staffOf([
              MeasureRest(id: const EventId(21), span: whole.length),
            ], clef: Clef.bass),
          ],
        ]),
      );
      final system = layout.systemAt(0);
      final rests = system
          .boundsOf(ElementOwner(eventRef(1)))!
          .union(system.boundsOf(ElementOwner(bassRef(21)))!);

      final column = layout.playingIn(0, [eventRef(1), bassRef(21)])!;

      expect([column.left, column.right], [rests.left, rests.right]);
    });

    test('covers the chord on the beat with its accidental, not its grace '
        'note or the tie it sends over the barline', () {
      final layout = sheetOf(
        scoreOf([
          [
            staffOf([
              ChordEvent(
                id: const EventId(1),
                value: NoteValue.whole,
                graces: Seq([graceOf(5, 'D5')]),
                notes: Seq([
                  PitchedNote(
                    id: const NoteId(10),
                    pitch: Pitch.parse('F#5'),
                    tie: true,
                  ),
                ]),
              ),
            ]),
          ],
          [
            staffOf([chordOf(2, 'F#5', value: NoteValue.whole)]),
          ],
        ]),
      );
      final drawables = layout.systemAt(0).drawables;
      Box only(bool Function(Drawable) test) =>
          drawables.where(test).single.bounds;
      final head = only(
        (d) =>
            d.ink == InkRole.notehead &&
            d.owner == ElementOwner(NoteRef(eventRef(1), const NoteId(10))),
      );
      final grace = only(
        (d) =>
            d.ink == InkRole.notehead && d.owner == ElementOwner(eventRef(1)),
      );
      final tie = only((d) => d.ink == InkRole.tie);

      final column = layout.playingIn(0, [eventRef(1)])!;

      expect(column.left, lessThan(head.left), reason: 'the sharp is in');
      expect(column.left, greaterThan(grace.right));
      expect(column.right, head.right);
      expect(column.right, lessThan(tie.right));
    });

    test('is on its own system only, and not on a hidden staff', () {
      final score = threeSystems();
      final layout = sheetOf(score);
      final treble = eventRef(201, bar: 1);
      final bass = EventRef(
        measure: barId(1),
        staff: staffId(1),
        id: const EventId(221),
      );

      expect(layout.playingIn(0, [treble, bass]), isNotNull);
      expect(layout.playingIn(1, [treble, bass]), isNull);
      expect(sheetOf(hidePart(score, 1)).playingIn(0, [bass]), isNull);
    });
  });

  group('the playhead', () {
    test('glides into the next bar\'s downbeat when that bar plays next on '
        'the same system, and stops at the barline before a jump or a new '
        'system', () {
      final score = after(beatsScore(6), [
        const SetRepeatStart(MeasureId(3000), start: true),
        const SetRepeatEnd(MeasureId(3002), RepeatEnd()),
        const SetBreak(MeasureId(3003), LayoutBreak.system),
      ]);
      final layout = sheetOf(score);
      final script = PlaybackCompiler().compile(score);

      var glides = 0;
      var stops = 0;
      for (final bar in script.bars) {
        final point = script.pointAt(bar.end - 1e-9)!;
        expect(point.bar.measure, bar.measure);
        final index = layout.systemOf(bar.measure)!;
        final bars = layout.systemAt(index).bars;
        final at = bars.indexWhere((placed) => placed.measure == bar.measure);
        final following = at + 1 < bars.length ? bars[at + 1] : null;
        final x = layout.playheadAt(point)!.left;
        if (following != null && following.measure == point.next?.measure) {
          glides++;
          expect(
            x,
            closeTo(
              xOf(layout, index, ScorePoint(following.measure, Moment.zero)),
              1e-6,
            ),
          );
        } else {
          stops++;
          expect(x, closeTo(bars[at].right, 1e-6));
        }
      }
      expect(glides, greaterThan(0));
      expect(stops, 3);
    });

    test('moves right within a system except at the repeat\'s jump, and '
        'lands on each note\'s x at that note\'s second', () {
      final score = after(beatsScore(6), [
        const SetRepeatStart(MeasureId(3000), start: true),
        const SetRepeatEnd(MeasureId(3002), RepeatEnd()),
        const SetBreak(MeasureId(3003), LayoutBreak.system),
      ]);
      final layout = sheetOf(score);
      expect(layout.systemCount, 2);
      final script = PlaybackCompiler().compile(score);

      var leftward = 0;
      final visited = <int>{};
      (int, double)? previous;
      for (var ms = 0; ms < script.totalSeconds * 1000; ms += 10) {
        final point = script.pointAt(ms / 1000)!;
        final box = layout.playheadAt(point)!;
        final index = layout.systemOf(point.bar.measure)!;
        visited.add(index);
        expect(box.left, box.right);
        expect(box.top, layout.tops[index]);
        expect(box.bottom, layout.tops[index] + layout.heightOf(index));
        if (previous case (final lastIndex, final lastX)
            when lastIndex == index) {
          if (box.left < lastX) {
            leftward++;
            expect(point.bar.pass, 2);
            expect(point.bar.measure, barId(0));
          }
        }
        previous = (index, box.left);
      }
      expect(visited, {0, 1});
      expect(leftward, 1);

      final notes = script.notesBetween(0, script.totalSeconds).toList();
      expect(notes, hasLength(36));
      for (final note in notes) {
        final timed = score.lookup(note.source)!;
        final index = layout.systemOf(timed.ref.measure)!;
        final box = layout.playheadAt(script.pointAt(note.start)!)!;
        expect(
          box.left,
          closeTo(
            xOf(layout, index, ScorePoint(timed.ref.measure, timed.onset)),
            1e-6,
          ),
        );
      }
    });
  });
}
