/// Import never refuses a piece for one element, and never builds a score the
/// engine fails on: every damaged copy of the smaller corpus pieces imports,
/// lays out and plays, or is refused as unreadable.
library;

import 'dart:io';
import 'dart:math';

import 'package:portee/portee.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

import 'layout/support/fake_measurer.dart';

const _copies = 60;

const _strange = [
  '0',
  '-1',
  '3',
  '7',
  '99',
  '128',
  '1000000000',
  '1.5',
  '0.001',
  'x',
  '',
  'H',
  'TAB',
  'longa',
  'quarter',
];

/// The elements whose values decide timing, pitch and structure.
const _structural = {
  'actual-notes',
  'alter',
  'backup',
  'beat-type',
  'beats',
  'chord',
  'cue',
  'divisions',
  'dot',
  'duration',
  'fifths',
  'forward',
  'grace',
  'line',
  'normal-notes',
  'octave',
  'per-minute',
  'rest',
  'sign',
  'staff',
  'staves',
  'step',
  'tie',
  'time-modification',
  'tremolo',
  'tuplet',
  'type',
  'voice',
};

/// [xml] with up to four elements removed, emptied, given a strange value or
/// duplicated, most of them structural.
String _damaged(String xml, Random random) {
  final document = XmlDocument.parse(xml);
  for (var edit = random.nextInt(4); edit >= 0; edit--) {
    final all = document.rootElement.descendantElements.toList();
    final structural = [
      for (final element in all)
        if (_structural.contains(element.name.local)) element,
    ];
    final from = structural.isNotEmpty && random.nextInt(4) > 0
        ? structural
        : all;
    final target = from[random.nextInt(from.length)];
    final strange = _strange[random.nextInt(_strange.length)];
    switch (random.nextInt(5)) {
      case 0:
        target.remove();
      case 1:
        target.children.clear();
      case 2:
        target.children
          ..clear()
          ..add(XmlText(strange));
      case 3 when target.attributes.isNotEmpty:
        target.attributes[random.nextInt(target.attributes.length)].value =
            strange;
      case _:
        final siblings = target.parent!.children;
        siblings.insert(siblings.indexOf(target), target.copy());
    }
  }
  return document.toXmlString();
}

void _engrave(Score score, Random random) {
  final layout = SheetLayout(
    score,
    width: 30 + 90 * random.nextDouble(),
    text: const FakeMeasurer(),
  );
  for (var i = 0; i < layout.systemCount; i++) {
    layout.systemAt(i);
  }
  SheetLayout.oneLine(score, text: const FakeMeasurer()).systemAt(0);
  Timeline(score);
}

void main() {
  final files = [
    for (final file in Directory('tool/check/corpus').listSync(recursive: true))
      if (file is File &&
          file.path.endsWith('.musicxml') &&
          file.lengthSync() < 60000)
        file,
    File('test/model/golden/showcase.musicxml'),
  ]..sort((a, b) => a.path.compareTo(b.path));

  for (final file in files) {
    test('damaged copies of ${file.uri.pathSegments.last} engrave, or are '
        'refused as unreadable', () {
      final text = file.readAsStringSync();
      for (var seed = 0; seed < _copies; seed++) {
        final random = Random(seed);
        final xml = _damaged(text, random);
        final Score score;
        try {
          score = scoreFromMusicXml(xml);
        } on ScoreFormatException {
          continue;
        } on Object catch (error, trace) {
          fail('seed $seed threw $error\n$trace');
        }
        expect(
          () => _engrave(score, random),
          returnsNormally,
          reason: 'seed $seed',
        );
      }
    });
  }
}
