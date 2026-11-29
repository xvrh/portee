/// Every step once: what the engine adds over `empty.dart`.
library;

import 'dart:io';

import 'package:bench/steps.dart';

void main(List<String> args) {
  final score = importPiece(File(args.first).readAsStringSync());
  stdout.writeln(layOut(score).drawables.length);
  stdout.writeln(timelineOf(score).attacks.length);
}
