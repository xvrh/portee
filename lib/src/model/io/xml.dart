/// Just enough XML for MusicXML: elements, attributes and text, read in one
/// pass into a light tree. Internal to the package.
library;

/// An element or an attribute, which a warning or a refusal names.
sealed class XmlNode {
  /// The local name, without a namespace prefix.
  String get name;

  /// The element holding it, null for the root.
  XmlElement? get parent;
}

/// An attribute of [parent].
final class XmlAttribute extends XmlNode {
  /// The attribute [name] of [parent].
  XmlAttribute(this.name, this.value, this.parent);

  @override
  final String name;

  /// Its value, entities decoded.
  final String value;

  @override
  final XmlElement parent;
}

/// One element, with its attributes, child elements and text.
///
/// MusicXML has no mixed content, so the text of an element with children is
/// only what is not whitespace, and keeps no place among them.
final class XmlElement extends XmlNode {
  /// An element called [name] under [parent].
  XmlElement(this.name, [this.parent]);

  @override
  final String name;

  @override
  final XmlElement? parent;

  /// The prefix of the name, empty for none.
  String _prefix = '';

  /// Names and values, alternating.
  List<String>? _attributes;
  List<XmlElement>? _children;
  String? _text;

  /// The child elements, in document order.
  List<XmlElement> get childElements => _children ?? const [];

  /// The first child element called [name].
  XmlElement? getElement(String name) {
    for (final child in childElements) {
      if (child.name == name) {
        return child;
      }
    }
    return null;
  }

  /// The child elements called [name].
  Iterable<XmlElement> findElements(String name) =>
      childElements.where((child) => child.name == name);

  /// Every element below this one, in document order.
  Iterable<XmlElement> get descendantElements sync* {
    for (final child in childElements) {
      yield child;
      yield* child.descendantElements;
    }
  }

  /// Every element below this one called [name].
  Iterable<XmlElement> findAllElements(String name) =>
      descendantElements.where((element) => element.name == name);

  /// The value of the attribute [name], null without one.
  String? getAttribute(String name) {
    final attributes = _attributes;
    if (attributes != null) {
      for (var i = 0; i < attributes.length; i += 2) {
        if (attributes[i] == name) {
          return attributes[i + 1];
        }
      }
    }
    return null;
  }

  /// The attribute [name] itself, to name it in a warning.
  XmlAttribute? getAttributeNode(String name) => switch (getAttribute(name)) {
    final value? => XmlAttribute(name, value, this),
    null => null,
  };

  /// Its text and that of every element below it.
  String get innerText {
    final children = _children;
    if (children == null) {
      return _text ?? '';
    }
    final buffer = StringBuffer(_text ?? '');
    for (final child in children) {
      buffer.write(child.innerText);
    }
    return buffer.toString();
  }

  String get _qualified => _prefix.isEmpty ? name : '$_prefix:$name';

  void _write(String text) {
    _text = _text == null ? text : '$_text$text';
  }
}

/// The root element of the document [source], null when it has none.
///
/// Throws [FormatException] when the document is not well-formed.
XmlElement? readXml(String source) => _Scanner(source).read();

final class _Scanner {
  _Scanner(this.source);

  final String source;
  var _at = 0;
  XmlElement? _root;
  XmlElement? _open;

  /// Each name once, however often it is written.
  final _names = <String, String>{};

  XmlElement? read() {
    while (_at < source.length) {
      final tag = source.indexOf('<', _at);
      final end = tag < 0 ? source.length : tag;
      if (end > _at) {
        _content(_at, end);
      }
      _at = end;
      if (tag >= 0) {
        _markup();
      }
    }
    if (_open case final open?) {
      _fail('<${open._qualified}> is not closed');
    }
    return _root;
  }

  Never _fail(String message) => throw FormatException(message, source, _at);

  /// The text from [from] to [to]. Blank text is indentation unless it is
  /// all an element holds.
  void _content(int from, int to) {
    var blank = true;
    for (var i = from; blank && i < to; i++) {
      blank = _isSpace(source.codeUnitAt(i));
    }
    final open = _open;
    if (open == null) {
      if (!blank) {
        _fail('text outside the root element');
      }
    } else if (!blank ||
        open._children == null && source.startsWith('</', to)) {
      open._write(_decoded(source.substring(from, to)));
    }
  }

  void _markup() {
    switch (_at + 1 < source.length ? source.codeUnitAt(_at + 1) : 0) {
      case 0x2F:
        _endTag();
      case 0x3F:
        _skipPast('?>', from: _at + 2);
      case 0x21 when source.startsWith('<!--', _at):
        _skipPast('-->', from: _at + 4);
      case 0x21 when source.startsWith('<![CDATA[', _at):
        _cdata();
      case 0x21:
        _declaration();
      default:
        _startTag();
    }
  }

  void _cdata() {
    final from = _at + 9;
    _skipPast(']]>', from: from);
    (_open ?? _fail('CDATA outside the root element'))._write(
      source.substring(from, _at - 3),
    );
  }

  void _skipPast(String end, {required int from}) {
    final found = source.indexOf(end, from);
    if (found < 0) {
      _fail('"$end" is missing');
    }
    _at = found + end.length;
  }

  /// Skips a `<!DOCTYPE`, whose internal subset holds `>` of its own.
  void _declaration() {
    var depth = 0;
    for (var i = _at + 2; i < source.length; i++) {
      switch (source.codeUnitAt(i)) {
        case 0x22 || 0x27:
          final quote = source.indexOf(source[i], i + 1);
          i = quote < 0 ? source.length : quote;
        case 0x5B:
          depth++;
        case 0x5D:
          depth--;
        case 0x3E when depth <= 0:
          _at = i + 1;
          return;
      }
    }
    _fail('a declaration is not closed');
  }

  void _endTag() {
    final open = _open;
    final name = open?._qualified;
    if (name == null || !source.startsWith(name, _at + 2)) {
      _fail('an end tag closes no element open here');
    }
    _at += 2 + name.length;
    _space();
    _expect(0x3E, '">" after </$name');
    _open = open!.parent;
  }

  void _startTag() {
    _at++;
    final qualified = _name('an element name after "<"');
    final colon = qualified.indexOf(':');
    final element = XmlElement(
      colon < 0 ? qualified : _interned(qualified.substring(colon + 1)),
      _open,
    );
    if (colon >= 0) {
      element._prefix = _interned(qualified.substring(0, colon));
    }
    if (_open case final open?) {
      (open._children ??= []).add(element);
    } else if (_root == null) {
      _root = element;
    } else {
      _fail('a second root element');
    }
    while (true) {
      final spaced = _space();
      if (_skip(0x3E)) {
        _open = element;
        return;
      }
      if (_skip(0x2F)) {
        _expect(0x3E, '">" after "/"');
        return;
      }
      if (!spaced) {
        _fail('a space before an attribute');
      }
      _attribute(element);
    }
  }

  void _attribute(XmlElement element) {
    final name = _name('an attribute name');
    _space();
    _expect(0x3D, '"=" after $name');
    _space();
    final quote = _at < source.length ? source.codeUnitAt(_at) : 0;
    if (quote != 0x22 && quote != 0x27) {
      _fail('a quoted value for $name');
    }
    final from = ++_at;
    _skipPast(quote == 0x22 ? '"' : "'", from: from);
    (element._attributes ??= [])
      ..add(name)
      ..add(_decoded(source.substring(from, _at - 1)));
  }

  String _name(String expected) {
    final from = _at;
    while (_at < source.length && !_endsName(source.codeUnitAt(_at))) {
      _at++;
    }
    if (_at == from) {
      _fail('expected $expected');
    }
    return _interned(source.substring(from, _at));
  }

  String _interned(String name) => _names[name] ??= name;

  static bool _endsName(int unit) =>
      _isSpace(unit) ||
      unit == 0x2F ||
      unit == 0x3E ||
      unit == 0x3D ||
      unit == 0x3C;

  static bool _isSpace(int unit) =>
      unit == 0x20 || unit == 0x0A || unit == 0x0D || unit == 0x09;

  /// Whether there was any space to skip.
  bool _space() {
    final from = _at;
    while (_at < source.length && _isSpace(source.codeUnitAt(_at))) {
      _at++;
    }
    return _at > from;
  }

  bool _skip(int unit) {
    if (_at < source.length && source.codeUnitAt(_at) == unit) {
      _at++;
      return true;
    }
    return false;
  }

  void _expect(int unit, String expected) {
    if (!_skip(unit)) {
      _fail('expected $expected');
    }
  }
}

final _entity = RegExp('&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);');

/// [text] with the predefined and numbered entities decoded, any other kept
/// as written.
String _decoded(String text) => !text.contains('&')
    ? text
    : text.replaceAllMapped(_entity, (match) {
        final name = match[1]!;
        final code = switch (name) {
          'amp' => 0x26,
          'lt' => 0x3C,
          'gt' => 0x3E,
          'quot' => 0x22,
          'apos' => 0x27,
          _ when name.startsWith('#x') => int.tryParse(
            name.substring(2),
            radix: 16,
          ),
          _ => int.tryParse(name.substring(1)),
        };
        return code == null || code > 0x10FFFF
            ? match[0]!
            : String.fromCharCode(code);
      });
