import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/generator/dart_words.dart';

/// Whether the analyzer's parser takes [source] with no error.
bool parses(String source) =>
    parseString(content: source, throwIfDiagnostics: false).errors.isEmpty;

void main() {
  group('the words Dart reserves', () {
    test('are the language\'s: the data holds every word the parser reserves '
        'or sets apart, and no reserved word it does not', () {
      final Set<String> reserved = <String>{
        for (final Keyword keyword in Keyword.values)
          if (keyword.isReservedWord) keyword.lexeme,
      };
      final Set<String> builtIn = <String>{
        for (final Keyword keyword in Keyword.values)
          if (keyword.isBuiltIn) keyword.lexeme,
      };
      expect(dartReservedWords.toSet(), reserved);
      expect(dartBuiltInIdentifiers.toSet().containsAll(builtIn), isTrue);
      expect(dartReservedWords.toSet().intersection(builtIn), isEmpty);
    });

    test('are each spelled with a trailing underscore by the one rule', () {
      for (final String word in <String>[
        ...dartReservedWords,
        ...dartBuiltInIdentifiers,
      ]) {
        expect(escapeName(word), '$word$escapeSuffix', reason: word);
      }
    });

    test('include `type`, which the language lists as a built-in identifier '
        'and the parser does not set apart', () {
      expect(dartBuiltInIdentifiers, contains('type'));
      expect(escapeName('type'), 'type_');
    });

    test('leave every other name as it is', () {
      for (final String name in <String>[
        'position',
        'on',
        'hide',
        'async',
        'inValue',
        'in_',
        'Default',
        'ofType',
      ]) {
        expect(escapeName(name), name);
      }
    });

    test('are each a name Dart takes once spelled so, as a method, a getter, '
        'a parameter and a constant', () {
      for (final String word in <String>[
        ...dartReservedWords,
        ...dartBuiltInIdentifiers,
      ]) {
        final String name = escapeName(word);
        expect(
          parses(
            'class C { Object? $name() => null; '
            'Object? get ${name}2 => null; '
            'Object? m({Object? $name, required Object? ${name}3}) => $name; '
            'static const String $name = ""; }',
          ),
          isTrue,
          reason: name,
        );
      }
    });

    test('are refused by the parser where the rule does not spell them, so the '
        'rule is needed for every reserved word', () {
      for (final String word in dartReservedWords) {
        expect(
          parses('class C { Object? m({Object? $word}) => null; }'),
          isFalse,
          reason: word,
        );
      }
    });
  });
}
