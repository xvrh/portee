// Runs every engine on every corpus piece, each piece in its own isolate
// with a timeout, and writes out/check/data/<set>/<piece>/<engine>.{json,svg}.
//
//   fvm dart run bin/run.dart [--engines=portee] [--only=substring] [--jobs=4]
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:check/engines/portee.dart';
import 'package:check/src/engine.dart';
import 'package:check/src/ttf.dart';

final golden = File(Platform.script.toFilePath()).parent.parent.parent.path;
const fonts = '/System/Library/Fonts/Supplemental';
const timeout = Duration(seconds: 90);

Engine engineNamed(String name, String bravura) {
  final faces = TextFaces(fonts);
  return switch (name) {
    'portee' => PorteeEngine(bravura, faces),
    _ => throw ArgumentError('unknown engine $name'),
  };
}

void _job((SendPort, String, String, String) args) {
  final (port, engineName, bravura, path) = args;
  final engine = engineNamed(engineName, bravura);
  final xml = File(path).readAsStringSync();
  final sw = Stopwatch()..start();
  final result = engine.run(xml);
  final total = sw.elapsedMicroseconds / 1000;
  final json = result.toJson()..['totalMs'] = total;
  port.send([jsonEncode(json), result.svg]);
}

Future<List<Object?>?> runIsolated(
  String engine,
  String bravura,
  String path,
) async {
  final port = ReceivePort();
  final errors = ReceivePort();
  final isolate = await Isolate.spawn(
    _job,
    (port.sendPort, engine, bravura, path),
    onError: errors.sendPort,
    paused: false,
  );
  final done = Completer<List<Object?>?>();
  port.listen((m) {
    if (!done.isCompleted) done.complete(m as List<Object?>);
  });
  errors.listen((e) {
    if (!done.isCompleted) done.complete(['error', '$e']);
  });
  try {
    return await done.future.timeout(timeout);
  } on TimeoutException {
    return null;
  } finally {
    isolate.kill(priority: Isolate.immediate);
    port.close();
    errors.close();
  }
}

Future<void> main(List<String> args) async {
  String? opt(String name) {
    for (final a in args) {
      if (a.startsWith('--$name=')) return a.substring(name.length + 3);
    }
    return null;
  }

  final engines = (opt('engines') ?? 'portee').split(',');
  final only = opt('only');
  final jobs = int.parse(opt('jobs') ?? '4');
  final bravura = '${Directory(golden).parent.parent.path}/fonts/Bravura.otf';
  final outRoot =
      '${Platform.environment['CHECK_OUT'] ?? '$golden/../../out/check'}/data';
  final pieces = <(String, String, String)>[];
  for (final set in Directory(
    '$golden/corpus',
  ).listSync().whereType<Directory>()) {
    final setName = set.uri.pathSegments.where((s) => s.isNotEmpty).last;
    for (final f in set.listSync().whereType<File>()) {
      if (!f.path.endsWith('.musicxml')) continue;
      final name = f.uri.pathSegments.last.replaceAll('.musicxml', '');
      if (only != null && !'$setName/$name'.contains(only)) continue;
      pieces.add((setName, name, f.path));
    }
  }
  pieces.sort((a, b) => '${a.$1}/${a.$2}'.compareTo('${b.$1}/${b.$2}'));
  final tasks = [
    for (final p in pieces)
      for (final e in engines) (p, e),
  ];
  stdout.writeln(
    '${pieces.length} pieces x ${engines.length} engines, $jobs at a time',
  );
  final sw = Stopwatch()..start();
  var next = 0;
  Future<void> worker() async {
    while (next < tasks.length) {
      final ((set, name, path), engine) = tasks[next++];
      final dir = Directory('$outRoot/$set/$name')..createSync(recursive: true);
      final t0 = sw.elapsedMilliseconds;
      final r = await runIsolated(engine, bravura, path);
      final jsonFile = File('${dir.path}/$engine.json');
      final svgFile = File('${dir.path}/$engine.svg');
      if (svgFile.existsSync()) svgFile.deleteSync();
      String status;
      if (r == null) {
        jsonFile.writeAsStringSync(
          jsonEncode({
            'engine': engine,
            'import': {
              'ok': false,
              'error': 'timeout after ${timeout.inSeconds} s',
            },
            'layout': {'ok': false},
          }),
        );
        status = 'TIMEOUT';
      } else if (r[0] == 'error') {
        jsonFile.writeAsStringSync(
          jsonEncode({
            'engine': engine,
            'import': {'ok': false, 'error': 'isolate crashed: ${r[1]}'},
            'layout': {'ok': false},
          }),
        );
        status = 'CRASH ${r[1]}';
      } else {
        jsonFile.writeAsStringSync(r[0] as String);
        if (r[1] case final String svg) svgFile.writeAsStringSync(svg);
        final j = jsonDecode(r[0] as String) as Map<String, Object?>;
        final imp = j['import'] as Map;
        final lay = j['layout'] as Map;
        status = imp['ok'] != true
            ? 'import failed: ${imp['error']}'.split('\n').first
            : lay['ok'] != true
            ? 'layout failed: ${lay['error']}'.split('\n').first
            : 'ok';
      }
      stdout.writeln(
        '$set/$name $engine ${sw.elapsedMilliseconds - t0} ms $status',
      );
    }
  }

  await Future.wait([for (var i = 0; i < jobs; i++) worker()]);
  stdout.writeln(
    'done in ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s',
  );
  exit(0);
}
