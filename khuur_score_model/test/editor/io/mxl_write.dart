import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:khuur_score_model/src/score.dart';

import 'musicxml.dart';

/// [score] as the bytes of a MusicXML 4.0 compressed `.mxl` file.
///
/// The archive holds a stored `mimetype`, `META-INF/container.xml`, and
/// the document of [scoreToMusicXml] deflated as `score.musicxml`. Every
/// entry carries a fixed time, so writing a score again on the same machine
/// gives the same bytes. The zip time fields follow the local time zone, so
/// two machines can differ.
Uint8List scoreToMxl(Score score) {
  final archive = Archive()
    ..add(
      ArchiveFile.string('mimetype', 'application/vnd.recordare.musicxml')
        ..compression = CompressionType.none,
    )
    ..add(
      ArchiveFile.string(
        'META-INF/container.xml',
        '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<container>\n'
            '  <rootfiles>\n'
            '    <rootfile full-path="score.musicxml"'
            ' media-type="application/vnd.recordare.musicxml+xml"/>\n'
            '  </rootfiles>\n'
            '</container>\n',
      ),
    )
    ..add(ArchiveFile.string('score.musicxml', scoreToMusicXml(score)));
  return ZipEncoder().encodeBytes(
    archive,
    level: DeflateLevel.bestCompression,
    modified: DateTime.utc(1980),
  );
}
