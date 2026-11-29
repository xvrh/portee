import 'dart:io';
import 'dart:math';

import 'package:portee/src/model/io/xml.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart' as dom;

final List<File> _corpus = [
  for (final file in Directory('tool/check/corpus').listSync(recursive: true))
    if (file is File && file.path.endsWith('.musicxml')) file,
]..sort((a, b) => a.path.compareTo(b.path));

/// The tree under [element] as its names, attributes and leaf text.
Object _tree(XmlElement element, List<String> attributes) => [
  element.name,
  for (final name in attributes) element.getAttribute(name),
  if (element.childElements.isEmpty)
    element.innerText
  else
    for (final child in element.childElements) _tree(child, attributes),
];

Object _domTree(dom.XmlElement element, List<String> attributes) => [
  element.name.local,
  for (final name in attributes) element.getAttribute(name),
  if (element.childElements.isEmpty)
    element.innerText
  else
    for (final child in element.childElements) _domTree(child, attributes),
];

const _attributes = [
  'id',
  'number',
  'type',
  'default-x',
  'print-object',
  'xlink:href',
];

void main() {
  test('reads every corpus file as package:xml does', () {
    for (final file in _corpus) {
      final source = file.readAsStringSync();

      expect(
        _tree(readXml(source)!, _attributes),
        _domTree(dom.XmlDocument.parse(source).rootElement, _attributes),
        reason: file.path,
      );
    }
  });

  test('reads entities, CDATA and attributes in either quotes', () {
    final root = readXml(
      '<?xml version="1.0"?><!DOCTYPE a [<!ENTITY b ">">]><!-- <c> -->'
      '<a x="1 &lt; 2" y=\'&#233;&#x41;\'><b>&amp;&apos;&quot;&nbsp;</b>'
      '<c><![CDATA[<d>&amp;]]></c><e> </e><f/></a>',
    )!;

    expect(root.getAttribute('x'), '1 < 2');
    expect(root.getAttribute('y'), 'éA');
    expect(root.getElement('b')!.innerText, '&\'"&nbsp;');
    expect(root.getElement('c')!.innerText, '<d>&amp;');
    expect(root.getElement('e')!.innerText, ' ');
    expect(root.getElement('f')!.innerText, '');
    expect(root.childElements.map((child) => child.name), [
      'b',
      'c',
      'e',
      'f',
    ]);
  });

  test('takes indentation for nothing', () {
    final root = readXml('<a>\n  <b>c</b>\n  <d>\n  </d>\n</a>\n')!;

    expect(root.innerText, 'c\n  ');
  });

  test('gives a prefixed name its local part', () {
    final root = readXml('<p:a xmlns:p="u"><p:b/></p:a>')!;

    expect((root.name, root.childElements.single.name), ('a', 'b'));
  });

  test('has no root in a document without an element', () {
    expect(readXml('<?xml version="1.0"?>\n'), isNull);
  });

  for (final broken in [
    '<a>',
    '<a></b>',
    '<a></a></a>',
    '<a/><b/>',
    'a<a/>',
    '<a x=1/>',
    '<a x="1/>',
    '<a x="1"y="2"/>',
    '<a/ >',
    '< a/>',
    '<a><!-- </a>',
    '<a><![CDATA[</a>',
    '<!DOCTYPE a "<a/>',
  ]) {
    test('refuses $broken', () {
      expect(() => readXml(broken), throwsFormatException);
    });
  }

  test('reads a cut or damaged file, or refuses it', () {
    final source = File(
      'test/model/golden/showcase.musicxml',
    ).readAsStringSync();
    final random = Random(1);
    const marks = ['<', '>', '/', '"', "'", '&', '!', '[', '?', '=', ' ', 'a'];
    for (var i = 0; i < 3000; i++) {
      final at = random.nextInt(source.length);
      final damaged = switch (i % 3) {
        0 => source.substring(0, at),
        1 => source.replaceRange(at, at + 1, marks[random.nextInt(12)]),
        _ => source.replaceRange(at, at, marks[random.nextInt(12)]),
      };
      try {
        readXml(damaged);
      } on FormatException {
        continue;
      }
    }
  });
}
