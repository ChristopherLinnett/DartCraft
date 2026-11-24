import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_craft/src/craft_exception.dart';
import 'package:dart_craft/src/json_decoding.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/line_parses.dart';

/// UTF-8 JSON of exactly [length] bytes: one string in a list.
Uint8List _json(int length) {
  final padding = length - utf8.encode('["x"]').length + 1;
  final bytes = Uint8List.fromList(utf8.encode('["${'x' * padding}"]'));
  expect(bytes.length, length);
  return bytes;
}

void main() {
  late List<bool> offIsolate;

  Future<R> watching<R>(R Function() computation) async {
    offIsolate.add(true);
    return computation();
  }

  setUp(() => offIsolate = []);

  for (final (kind, limit) in [
    (JsonKind.reply, 100000),
    (JsonKind.mcpLine, 22000),
  ]) {
    group('a $kind', () {
      test('is held to $limit bytes', () => expect(kind.inlineLimit, limit));

      test('just under the limit stays on the UI isolate', () async {
        final tree = await decodeJson(
          _json(limit - 1),
          kind: kind,
          runOffIsolate: watching,
        );
        expect(offIsolate, isEmpty);
        expect((tree! as List<Object?>).single, isA<String>());
      });

      test('at the limit stays on the UI isolate', () async {
        await decodeJson(_json(limit), kind: kind, runOffIsolate: watching);
        expect(offIsolate, isEmpty);
      });

      test('just over the limit goes through one isolate run', () async {
        final tree = await decodeJson(
          _json(limit + 1),
          kind: kind,
          runOffIsolate: watching,
        );
        expect(offIsolate, [true]);
        expect(((tree! as List<Object?>).single! as String).length, limit - 3);
      });
    });
  }

  test('the real isolate answers the tree of a large reply', () async {
    final tree = await decodeJson(_json(200000));
    expect(((tree! as List<Object?>).single! as String).length, 200000 - 4);
  });

  test(
    'the second parse of a line runs in the same place as the first',
    () async {
      final line = Uint8List.fromList(utf8.encode('{"text":"[1,2]"}'));
      expect(
        await decodeJson(line, kind: JsonKind.mcpLine, thenParse: textOf),
        '[1,2]',
      );
      final padded = Uint8List.fromList(
        utf8.encode('{"text":"${'y' * 30000}"}'),
      );
      final result = await decodeJson(
        padded,
        kind: JsonKind.mcpLine,
        thenParse: textOf,
        runOffIsolate: watching,
      );
      expect(offIsolate, [true], reason: 'one hop for both parses');
      expect(result, 'y' * 30000);
    },
  );

  test(
    'text that is not JSON is an internal failure in the decoder\'s words',
    () {
      final reply = Uint8List.fromList(utf8.encode('{nope'));
      final said = _decoderSays(() => json.fuse(utf8).decode(reply));
      expect(
        decodeJson(reply),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'the engine answered with text that is not JSON: $said',
          ),
        ),
      );
    },
  );

  // The two parses of a line fail in words of their own, in place and from the real isolate alike, so whoever
  // reads the failure knows whether the engine's line or the text it holds was not JSON.
  for (final (where, padding) in [
    ('in place', 0),
    ('off the isolate', 30000),
  ]) {
    Uint8List line(String start) =>
        Uint8List.fromList(utf8.encode('$start${' ' * padding}'));

    test('a line that is not JSON says so, in the decoder\'s words, '
        '$where', () {
      final said = _decoderSays(() => json.fuse(utf8).decode(line('{nope')));
      expect(
        decodeJson(
          line('{nope'),
          kind: JsonKind.mcpLine,
          thenParse: innerJsonOf,
        ),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'the engine answered with text that is not JSON: $said',
          ),
        ),
      );
    });

    test('a line whose inner text is not JSON says so, in the decoder\'s '
        'words, $where', () {
      final said = _decoderSays(() => jsonDecode('{nope'));
      expect(
        decodeJson(
          line('{"text":"{nope"}'),
          kind: JsonKind.mcpLine,
          thenParse: innerJsonOf,
        ),
        throwsA(
          isA<InternalErrorException>().having(
            (error) => error.message,
            'message',
            'the engine answered a line whose inner text is not JSON: $said',
          ),
        ),
      );
    });

    test('what the second parse throws of its own is thrown as it is, '
        '$where', () {
      expect(
        decodeJson(
          line('{"text":"[1]"}'),
          kind: JsonKind.mcpLine,
          thenParse: _refuses,
        ),
        throwsA(
          isA<NotFoundException>().having(
            (error) => error.message,
            'message',
            'the tool is not there',
          ),
        ),
      );
    });
  }
}

/// What the decoder itself says when [parse] meets text that is not JSON: the words a failure of the decode ends
/// in, asked of the decoder, so no test here writes them down.
String _decoderSays(Object? Function() parse) {
  try {
    parse();
  } on FormatException catch (error) {
    expect(error.message, isNotEmpty);
    return error.message;
  }
  throw StateError('the text was JSON');
}

/// A second parse that refuses the line with a typed error of its own.
Object? _refuses(Object? tree) =>
    throw const NotFoundException('tool', message: 'the tool is not there');
