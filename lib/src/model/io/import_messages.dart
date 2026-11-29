/// What reading a file reports.
library;

/// A file that cannot be read, with where and why: not MusicXML, or an
/// archive without a score. A single element never refuses a file; it is
/// approximated and reported as an [ImportWarning].
final class ScoreFormatException implements Exception {
  /// An error at [path] that [message] explains.
  const ScoreFormatException(this.path, this.message);

  /// The MusicXML element path, such as
  /// `/score-partwise/part/measure[3]/note[2]`, or an archive entry.
  final String path;

  /// Why the file is refused.
  final String message;

  @override
  String toString() => 'ScoreFormatException at $path: $message';
}

/// What MusicXML import approximated or left out so that the rest of the
/// file could be read: an element the model has no exact place for.
final class ImportWarning {
  /// A warning at [path] that [message] explains.
  const ImportWarning(this.path, this.message);

  /// The MusicXML element path, as in [ScoreFormatException.path].
  final String path;

  /// What was done instead, such as `drawn with 3 dots`.
  final String message;

  @override
  String toString() => '$path: $message';
}
