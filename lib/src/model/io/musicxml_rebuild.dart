/// Copies of parts of a score that change only its chords. Internal to the
/// package.
library;

import '../events.dart';
import '../measure.dart';
import '../seq.dart';

/// [column] with every chord as [chord] gives it, inside tuplets too.
MeasureColumn withChords(
  MeasureColumn column,
  ChordEvent Function(ChordEvent) chord,
) {
  Content content(Content item) => switch (item) {
    ChordEvent() => chord(item),
    RestEvent() || MeasureRest() => item,
    Tuplet() => Tuplet(
      id: item.id,
      ratio: item.ratio,
      unit: item.unit,
      members: Seq(item.members.map(content)),
      bracket: item.bracket,
    ),
  };
  return column.copyWith(
    staves: Seq([
      for (final staff in column.staves)
        staff.copyWith(
          voices: Seq([
            for (final voice in staff.voices)
              Voice(
                slot: voice.slot,
                items: Seq([
                  for (final item in voice.items)
                    switch (item) {
                      Gap() => item,
                      Content() => content(item),
                    },
                ]),
              ),
          ]),
        ),
    ]),
  );
}

/// [chord] with every head, its graces' too, as [note] gives it.
ChordEvent withNotes(ChordEvent chord, Note Function(Note) note) =>
    chord.copyWith(
      notes: Seq(chord.notes.map(note)),
      graces: Seq([
        for (final grace in chord.graces)
          GraceChord(
            id: grace.id,
            kind: grace.kind,
            value: grace.value,
            notes: Seq(grace.notes.map(note)),
            slurred: grace.slurred,
          ),
      ]),
    );
