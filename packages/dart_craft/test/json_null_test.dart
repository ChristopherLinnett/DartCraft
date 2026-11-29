import 'dart:convert';
import 'dart:typed_data';

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/json_doubles.dart';

/// [value] as the one writer writes it, read back as the text it is.
String written(Object? value, {String path = 'params'}) =>
    utf8.decode(encodeJson(value, path: path));

/// Fails unless the writer refuses [value] with exactly [detail], as the check does.
void expectNotJson(Object? value, String detail) {
  for (final void Function() write in [
    () => encodeJson(value),
    () => checkJson(value),
  ]) {
    expect(
      write,
      throwsA(
        isA<InvalidParamsException>().having(
          (InvalidParamsException refusal) => refusal.detail,
          'detail',
          detail,
        ),
      ),
    );
  }
}

void main() {
  group('a value that writes itself as null is JSON null in its place', () {
    test('a map value at the top is written as null under its key', () {
      expect(
        written(<String, Object?>{'a': const NullWriting()}),
        '{"a":null}',
      );
      expect(
        written(<String, Object?>{
          'first': 1,
          'gone': const NullWriting(),
          'last': 'x',
        }),
        '{"first":1,"gone":null,"last":"x"}',
        reason: 'the key keeps its place among the others',
      );
    });

    test('a list element is written as null at its index', () {
      expect(written(<Object?>[1, const NullWriting(), 3]), '[1,null,3]');
      expect(written(<Object?>[const NullWriting()]), '[null]');
    });

    test('a value in a nested map is written as null under its key', () {
      expect(
        written(<String, Object?>{
          'outer': <String, Object?>{'inner': const NullWriting()},
        }),
        '{"outer":{"inner":null}}',
      );
      expect(
        written(<String, Object?>{
          'list': <Object?>[
            <String, Object?>{'deep': const NullWriting(), 'kept': 2},
          ],
        }),
        '{"list":[{"deep":null,"kept":2}]}',
      );
    });

    test('the whole message is written as null', () {
      expect(written(const NullWriting()), 'null');
      expect(written(const NullWriting(), path: 'message'), 'null');
    });

    test('the check accepts it wherever it stands', () {
      checkJson(const NullWriting());
      checkJson(<String, Object?>{'a': const NullWriting()});
      checkJson(<Object?>[const NullWriting()]);
    });

    test('a plain null is written the same way', () {
      expect(
        written(<String, Object?>{'a': null, 'b': const NullWriting()}),
        '{"a":null,"b":null}',
      );
    });
  });

  group('a typed value that answers another typed value', () {
    test('is written as what the last of them says', () {
      expect(written(const Wrapping(Vec2(1.5, 2))), '[1.5,2]');
      expect(
        written(const Wrapping(Wrapping(Wrapping(HexColor('#fff'))))),
        '"#fff"',
      );
    });

    test('is written as null when the last of them writes itself as null', () {
      expect(written(const Wrapping(NullWriting())), 'null');
      expect(
        written(<String, Object?>{
          'a': const Wrapping(Wrapping(NullWriting())),
        }),
        '{"a":null}',
      );
    });

    test('is written through the list or map it answers', () {
      expect(
        written(<String, Object?>{
          'at': const Wrapping(<Object?>[Vec2(1, 2), NullWriting()]),
        }),
        '{"at":[[1,2],null]}',
      );
    });

    test('is refused, naming its place, where the last of them is no JSON', () {
      expectNotJson(<String, Object?>{
        'at': Wrapping(LatePoint(DateTime(2026, 11, 24))),
      }, 'params.at is not JSON: DateTime');
    });
  });

  group('a typed value that would never end is refused, not looped on', () {
    test('one that answers itself is refused where it sits', () {
      expectNotJson(SelfWriting(), 'params is not JSON: it holds itself');
      expectNotJson(<String, Object?>{
        'at': <Object?>[SelfWriting()],
      }, 'params.at[0] is not JSON: it holds itself');
    });

    test('two that answer each other are refused where they sit', () {
      final one = WritingTheOther();
      final two = WritingTheOther()..other = one;
      one.other = two;
      expectNotJson(one, 'params is not JSON: it holds itself');
      expectNotJson(<String, Object?>{
        'pair': <Object?>[two],
      }, 'params.pair[0] is not JSON: it holds itself');
    });

    test(
      'one inside a typed value that answers a list holding it is refused',
      () {
        final list = <Object?>[];
        final wrapping = Wrapping(list);
        list.add(wrapping);
        expectNotJson(wrapping, 'params[0] is not JSON: it holds itself');
      },
    );

    test('one that answers a new one each time is refused by its depth', () {
      expectNotJson(
        const FreshEachTime(),
        'params is not JSON: it is nested more than 512 levels deep',
      );
    });

    test('a value of 512 levels is written, and one of 513 refused', () {
      Object? nested(int levels) {
        Object? value = 1;
        for (var level = 0; level < levels; level++) {
          value = <Object?>[value];
        }
        return value;
      }

      expect(written(nested(512)), '${'[' * 512}1${']' * 512}');
      expectNotJson(
        nested(513),
        'params${'[0]' * 512} is not JSON: it is nested more than 512 levels '
        'deep',
      );
    });

    test('the same typed value in two places is no cycle', () {
      const shared = Wrapping(NullWriting());
      expect(
        written(<String, Object?>{'a': shared, 'b': shared}),
        '{"a":null,"b":null}',
      );
      expect(written(<Object?>[shared, shared]), '[null,null]');
    });
  });

  group('what crosses to an engine holds the null under its key', () {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    late StandInHost host;
    late CraftBridge bridge;

    setUp(() {
      host = StandInHost()
        ..install(binding.defaultBinaryMessenger.setMockMessageHandler);
      bridge = CraftBridge(binaryMessenger: binding.defaultBinaryMessenger);
      host.handlers['startEngine'] = (arguments) => [7];
      host.handlers['request'] = (arguments) => [
        Uint8List.fromList(utf8.encode('{}')),
      ];
      host.handlers['mcp'] = (arguments) => [
        Uint8List.fromList(utf8.encode('{}')),
      ];
    });

    String crossed(String method) =>
        utf8.decode(host.callsOf(method).single.last! as Uint8List);

    test('a request carries the null where the app put it', () async {
      final engine = await bridge.startEngine('stand-in');
      await engine.request('m', <String, Object?>{
        'a': const NullWriting(),
        'list': <Object?>[1, const NullWriting()],
        'nested': <String, Object?>{'b': const NullWriting()},
      });
      expect(
        crossed('request'),
        '{"a":null,"list":[1,null],"nested":{"b":null}}',
      );
    });

    test('an mcp message that is the null writes null', () async {
      final engine = await bridge.startEngine('stand-in');
      await engine.mcpJson(const NullWriting());
      expect(crossed('mcp'), 'null');
    });
  });
}
