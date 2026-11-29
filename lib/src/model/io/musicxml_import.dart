/// MusicXML import.
library;

import 'package:xml/xml.dart';

import '../score.dart';
import 'import_messages.dart';
import 'musicxml_assemble.dart';
import 'musicxml_overrides.dart';
import 'musicxml_read.dart';

/// A score read from MusicXML, and what reading it approximated.
typedef MusicXmlImport = ({Score score, List<ImportWarning> warnings});

/// Reads a `score-partwise` MusicXML document into a [Score]. It is
/// [importMusicXml] without the warnings.
Score scoreFromMusicXml(String xml) => importMusicXml(xml).score;

/// Reads a `score-partwise` MusicXML document into a [Score].
///
/// Music the model has no exact place for is approximated where it stands
/// (a fourth dot dropped, a voice moved to a free slot) and named in the
/// warnings, so one odd element does not refuse the piece.
///
/// Throws [ScoreFormatException] when [xml] is not well-formed or is not a
/// `score-partwise` document with at least one part.
MusicXmlImport importMusicXml(String xml) {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(
      xml.startsWith('﻿') ? xml.substring(1) : xml,
    );
  } on XmlException catch (e) {
    throw ScoreFormatException('/', 'not well-formed XML: ${e.message}');
  }
  final root = document.childElements.firstOrNull;
  final name = root?.name.local;
  if (root == null || name != 'score-partwise') {
    throw ScoreFormatException(
      root == null ? '/' : '/$name',
      name == 'score-timewise'
          ? 'only score-partwise documents are read, not score-timewise'
          : 'expected a score-partwise document',
    );
  }
  final read = readDocument(root);
  return (score: withOverrides(assemble(read), read), warnings: read.warnings);
}
