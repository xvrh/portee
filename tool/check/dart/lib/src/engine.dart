import 'out.dart';

/// One engraver under test. An adapter imports MusicXML, lays the piece out
/// as one system, and reports what it laid out in the shared vocabulary of
/// [EngineResult]: the notes (written order and played order), every drawn
/// thing with its box and role, and an SVG of the ribbon. Pointing the
/// checks at a modified copy of an engine means changing its dependency
/// (see `tool/engines.sh`), and this adapter only where its API changed.
abstract interface class Engine {
  String get name;
  String get version;
  EngineResult run(String xml);
}
