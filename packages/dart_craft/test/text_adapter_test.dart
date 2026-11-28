import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Swift adapter of the parent's engine. It carries a call's JSON as the text it is, so that a reply reaches Dart
/// exactly as the engine wrote it, as Kotlin's adapter does.
const _adapter = 'ios/dart_craft/Sources/dart_craft/ParentEngine.swift';

/// The words of [source] that make the adapter read or write JSON itself, or carry it as the parent's tree of values,
/// whose numbers are all `Double`s and whose objects are unordered.
List<String> jsonReadersIn(String source) => <String>[
  for (final Match match in RegExp(
    r'\b(JSONDecoder|JSONEncoder|JSONSerialization|JSONValue)\b',
  ).allMatches(source))
    match[0]!,
];

void main() {
  test('the Swift adapter reads and writes no JSON and holds no tree of '
      'values', () {
    expect(
      jsonReadersIn(File(_adapter).readAsStringSync()),
      isEmpty,
      reason:
          '$_adapter hands JSON on as text: a reader or a writer of its own '
          'would change what the engine wrote',
    );
  });

  test('the words that read or write JSON are found where they stand', () {
    expect(
      jsonReadersIn(
        'try JSONDecoder().decode(JSONValue.self, from: data)\n'
        'let encoder = JSONEncoder() // JSONSerialization\n'
        'let JSONValueless = 1',
      ),
      <String>['JSONDecoder', 'JSONValue', 'JSONEncoder', 'JSONSerialization'],
    );
  });
}
