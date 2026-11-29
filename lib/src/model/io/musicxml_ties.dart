/// Checks the ties a MusicXML file starts against where the model ends them.
/// Internal to the package.
library;

import '../events.dart';
import '../refs.dart';
import '../score.dart';
import '../seq.dart';
import '../ties.dart';
import 'import_messages.dart';
import 'musicxml_rebuild.dart';
import 'musicxml_records.dart';

/// [score] without the ties its file starts that do not end where the file
/// says, each named in [warnings]. [starts] places each tie the file starts.
///
/// A tie stands when a head spelled alike starts where its note ends, on its
/// staff. Anywhere else the rule ([tieLinks]) takes it, it stands only on a
/// head the file stops a tie on ([stops]).
Score withSoundTies(
  Score score, {
  required Map<NoteId, Source> starts,
  required Set<NoteId> stops,
  required List<ImportWarning> warnings,
}) {
  if (starts.isEmpty) {
    return score;
  }
  final columns = [...score.measures];
  bool samePart(StaffId a, StaffId b) => score.partOf(a) == score.partOf(b);
  final left = <Source>[];
  // From the last bar on, as a bar's ties take heads from the bar before's.
  for (var bar = columns.length - 1; bar >= 0; bar--) {
    final next = bar + 1 < columns.length ? columns[bar + 1] : null;
    final here = <Source>[];
    // A tie left out may free the head another one is then given.
    while (startsTies(columns[bar])) {
      final lost = {
        for (final link in tieLinks(
          chordsOf(columns[bar]),
          columns[bar].length,
          next: next == null ? const [] : chordsOf(next),
          samePart: samePart,
        ))
          if (starts.containsKey(link.from.note) &&
              !link.plain &&
              !stops.contains(link.to?.note))
            link.from.note,
      };
      if (lost.isEmpty) {
        break;
      }
      here.addAll([for (final note in lost) starts.remove(note)!]);
      Note untied(Note note) =>
          lost.contains(note.id) ? note.copyWith(tie: false) : note;
      columns[bar] = withChords(
        columns[bar],
        (chord) => withNotes(chord, untied),
      );
    }
    left.insertAll(0, here);
  }
  warnings.addAll([
    for (final source in left)
      source.warning('a tie ends on no note; left out'),
  ]);
  return left.isEmpty ? score : score.copyWith(measures: Seq(columns));
}
