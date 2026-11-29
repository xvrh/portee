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
  var dropped = false;
  for (var bar = 0; bar < columns.length; bar++) {
    // A tie left out may free the head another one is then given.
    while (startsTies(columns[bar])) {
      final lost = {
        for (final link in tieLinks(
          chordsOf(columns[bar]),
          columns[bar].length,
          next: bar + 1 < columns.length
              ? chordsOf(columns[bar + 1])
              : const [],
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
      dropped = true;
      for (final note in lost) {
        warnings.add(
          starts.remove(note)!.warning('a tie ends on no note; left out'),
        );
      }
      Note untied(Note note) =>
          lost.contains(note.id) ? note.copyWith(tie: false) : note;
      columns[bar] = withChords(
        columns[bar],
        (chord) => withNotes(chord, untied),
      );
    }
  }
  return dropped ? score.copyWith(measures: Seq(columns)) : score;
}
