import 'package:flutter_test/flutter_test.dart';

import '../../tool/generator/docs.dart';
import '../support/doc_checks.dart';

void main() {
  group('the escaping of the engine\'s words in a doc comment', () {
    test('puts a backslash before each bracket, angle bracket and backslash '
        'outside a code span', () {
      expect(
        escapeDoc('a [x, y] and <b> and c\\d'),
        r'a \[x, y\] and \<b> and c\\d',
      );
    });

    test('leaves a code span as written, whatever it holds', () {
      expect(
        escapeDoc('use `[x, y]` and `<b>` and `a\\b`'),
        'use `[x, y]` and `<b>` and `a\\b`',
      );
      expect(escapeDoc('``a ` [b]`` [c]'), r'``a ` [b]`` \[c\]');
    });

    test('treats a run of backticks with no closing run as plain text', () {
      expect(escapeDoc('a ` [b] and ``[c]'), r'a ` \[b\] and ``\[c\]');
      expect(escapeDoc('`a [b]` and ` [c]'), r'`a [b]` and ` \[c\]');
    });

    test('changes nothing else', () {
      const String plain =
          'Plain words, {braces}, a > b, 100%, \$x, "quotes", it\'s, → … – ▸';
      expect(escapeDoc(plain), plain);
    });

    test('is undone by Markdown reading: the engine\'s words are what a '
        'reader is shown', () {
      for (final String text in <String>[
        'time? (s) | frame? [x, y] <foo> \\ `[a]` and [b]',
        '{states: [{index, id}], current} → `x[0]`',
        'a\\[b\\] and \\\\',
        '```[x]``` [y] `` `z',
        'Extract & Copy "it" at #hex, 100% of a_b and 2*3',
      ]) {
        expect(wordsShown(escapeDoc(text)), wordsOf(text), reason: text);
      }
      // Unescaped, the same reading loses words, so the escaping is what keeps them.
      expect(wordsShown(r'a\[b] <c> d'), isNot(wordsOf(r'a\[b] <c> d')));
    });

    test('is the one that no reference survives: the analyzer finds none in '
        'what it writes', () {
      for (final String text in <String>[
        'Raw [x, y] and [1] and [a b] and [x] and [x.y] and [] and [Foo]',
        'A `[kept]` span and [Foo] and \\[Bar\\]',
        'Before [ and after ]',
      ]) {
        expect(referencesIn(docLines(text)), isEmpty, reason: text);
      }
      // The unescaped text is what makes references, so the escaping is what removes them.
      expect(referencesIn(<String>['/// Raw [Foo] and [x, y]']), isNotEmpty);
    });

    test('splits at line breaks, so a break never ends the comment, and keeps '
        'a blank line', () {
      expect(docLines('one\ntwo\r\nthree\r\n\nfour  '), <String>[
        '/// one',
        '/// two',
        '/// three',
        '///',
        '/// four',
      ]);
    });
  });
}
