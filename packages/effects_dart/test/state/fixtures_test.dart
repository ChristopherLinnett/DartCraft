// The stand-in engine's replies are the recorded ones: each fixture is the file its index entry
// describes, and what the stand-in and the named changes write is what the engine wrote.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/recorded_engine.dart';

/// The CRC-32 of [bytes], as the gzip format's own trailer holds it.
int crc32(List<int> bytes) {
  final List<int> zipped = gzip.encode(bytes);
  final int end = zipped.length;
  return zipped[end - 8] |
      zipped[end - 7] << 8 |
      zipped[end - 6] << 16 |
      zipped[end - 5] << 24;
}

void main() {
  final Object? index = jsonDecode(
    File('$fixtures/index.json').readAsStringSync(),
  );
  final List<Map<String, Object?>> entries = <Map<String, Object?>>[
    if (index case {'replies': final List<Object?> replies})
      for (final Object? entry in replies) entry! as Map<String, Object?>,
  ];

  test('the index lists every fixture, and each only once', () {
    final List<String> listed = <String>[
      for (final Map<String, Object?> entry in entries)
        entry['file']! as String,
    ]..sort();
    final List<String> present = <String>[
      for (final FileSystemEntity file in Directory(fixtures).listSync())
        if (!file.path.endsWith('/index.json')) file.uri.pathSegments.last,
    ]..sort();
    expect(listed, isNotEmpty);
    expect(listed, present);
    expect(listed.toSet(), hasLength(listed.length));
  });

  test('every fixture is the recorded row its index entry describes: the same '
      'number of bytes and the same checksum', () {
    for (final Map<String, Object?> entry in entries) {
      final String name = entry['file']! as String;
      final List<int> bytes = File('$fixtures/$name').readAsBytesSync();
      expect(bytes, hasLength(entry['bytes']! as int), reason: name);
      expect(crc32(bytes), entry['crc32'], reason: name);
      expect(entry['recording'], isA<String>(), reason: name);
      expect(entry['line'], isA<int>(), reason: name);
      expect(entry['call'], isA<Map<String, Object?>>(), reason: name);
    }
  });

  test('no fixture holds the path of a home folder', () {
    for (final Map<String, Object?> entry in entries) {
      final String name = entry['file']! as String;
      final String text = File('$fixtures/$name').readAsStringSync();
      expect(text, isNot(contains('/Users/')), reason: name);
      expect(text, isNot(contains('/home/')), reason: name);
    }
  });

  test('a recorded line that is read and written again is the same line, so a '
      'named change writes a reply as the engine does', () {
    for (final Map<String, Object?> entry in entries) {
      final String name = entry['file']! as String;
      if (entry['call'] case {'mcp': Object()}) {
        final String line = File('$fixtures/$name').readAsStringSync();
        expect(jsonEncode(jsonDecode(line)), line, reason: name);
      }
    }
  });

  test(
    'a tool\'s text written as a reply line is the line the engine wrote',
    () {
      for (final String name in <String>[
        'facts.fields.0.get_state',
        'facts.fields.1.get_project',
        'facts.fields.2.get_comp',
        'facts.fields.3.history',
        'facts.same.0.get_layer',
        'facts.same.2.get_property',
      ]) {
        final String line = recorded(name);
        expect(
          reIdentified(asToolResult(textOf(line)), 7),
          reIdentified(line, 7),
          reason: name,
        );
        // A named change writes the keys of an object in order, as the engine does.
        expect(
          reIdentified(changed(line, (Map<String, Object?> json) {}), 7),
          reIdentified(line, 7),
          reason: '$name, with nothing changed',
        );
      }
      final String refused = recorded('facts.reopen.9.get_comp');
      expect(
        reIdentified(asToolResult(textOf(refused), isError: true), 7),
        reIdentified(refused, 7),
      );
    },
  );

  test('the stand-in answers a batch with the line the engine answered it with, '
      'byte for byte', () {
    // The engine's recorded answer to one line of three calls, and its recorded answers to the
    // same three calls made one by one, in the same state of the same document.
    final RecordedEngine engine = RecordedEngine()
      ..state(recorded('facts.fields.0.get_state'))
      ..history(recorded('b2facts.e_after.0.history'))
      ..answers('get_comp', <String, Object?>{
        'comp': 'C0',
      }, recorded('facts.fields.2.get_comp'));
    const String sent =
        '[{"jsonrpc":"2.0","id":41,"method":"tools/call","params":{"name":"get_state","arguments":{}}},'
        '{"jsonrpc":"2.0","id":42,"method":"tools/call","params":{"name":"history","arguments":{}}},'
        '{"jsonrpc":"2.0","id":43,"method":"tools/call","params":{"name":"get_comp","arguments":{"comp":"C0"}}}]';
    expect(engine.answer(sent), recorded('b2facts.rpc_batch.0.batch'));
    expect(engine.unanswered, isEmpty);
  });
}
