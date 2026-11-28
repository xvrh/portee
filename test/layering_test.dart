import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('the model imports nothing of the layout', () {
    final crossing = [
      for (final file in Directory('lib/src/model').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          for (final line in file.readAsLinesSync())
            if ((line.startsWith('import ') || line.startsWith('export ')) &&
                (line.contains('layout') || line.contains('portee.dart')))
              '${file.path}: $line',
    ];

    expect(crossing, isEmpty);
  });
}
