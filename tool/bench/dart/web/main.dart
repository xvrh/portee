/// The web benchmark: the first ribbon of the large piece, then every step
/// warm on every piece. The page gives the pieces and takes the result.
library;

import 'dart:convert';
import 'dart:js_interop';

import 'package:bench/steps.dart';
import 'package:portee/portee.dart';

@JS('benchStarted')
external void _started();

@JS('benchPiece')
external String _piece(String name);

@JS('benchNames')
external String _names();

@JS('benchReport')
external void _report(String json);

void main() {
  _started();
  final large = _piece('large');
  late final Score score;
  final import = once(() => score = importPiece(large));
  final layout = once(() => layOut(score));
  _report(
    jsonEncode({
      'first': import + layout,
      'warm': {
        for (final name in _names().split(','))
          name: {
            for (final MapEntry(key: step, value: body) in stepsOf(
              _piece(name),
            ).entries)
              step: warm(body, budget: 300),
          },
      },
    }),
  );
}
