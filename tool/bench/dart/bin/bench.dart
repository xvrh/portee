/// The native benchmark: one mode on one piece, printing JSON.
///
///   bench warm PIECE [budget-ms]   each step warm
///   bench cold PIECE               the first call of each step
///   bench rss PIECE                peak memory after each step once
///   bench read PIECE               peak memory of only reading the file
library;

import 'dart:convert';
import 'dart:io';

import 'package:bench/steps.dart';
import 'package:portee/portee.dart';

void main(List<String> args) {
  final [mode, path, ...rest] = args;
  final xml = File(path).readAsStringSync();
  final Object result = switch (mode) {
    'warm' => {
      for (final MapEntry(key: step, value: body) in stepsOf(xml).entries)
        step: warm(
          body,
          budget: rest.isEmpty ? 1000 : double.parse(rest.first),
        ),
    },
    'cold' => _cold(xml),
    'rss' => _once(xml),
    'read' => {'rss': ProcessInfo.maxRss, 'length': xml.length},
    _ => throw ArgumentError.value(mode, 'mode'),
  };
  stdout.writeln(jsonEncode(result));
}

Map<String, double> _cold(String xml) {
  late final Score score;
  final import = once(() => score = importPiece(xml));
  final layout = once(() => layOut(score));
  final timeline = once(() => timelineOf(score));
  return {
    'import': import,
    'layout': layout,
    'first': import + layout,
    'timeline': timeline,
  };
}

Map<String, Object> _once(String xml) {
  final score = importPiece(xml);
  final system = layOut(score);
  final timeline = timelineOf(score);
  return {
    'rss': ProcessInfo.maxRss,
    'drawables': system.drawables.length,
    'attacks': timeline.attacks.length,
  };
}
