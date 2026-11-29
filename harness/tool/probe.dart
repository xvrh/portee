import 'dart:io';

import 'package:portee/portee.dart';

void main(List<String> args) {
  final score = scoreFromMusicXml(File(args[0]).readAsStringSync());
  for (final (i, column) in score.measures.indexed) {
    for (final staff in column.staves) {
      for (final voice in staff.voices) {
        for (final item in voice.items) {
          if (item case ChordEvent(:final articulations)
              when articulations.isNotEmpty) {
            print('bar ${i + 1}: $articulations');
          }
        }
      }
    }
  }
}
