import 'dart:convert';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/recording_transport.dart';
import 'support/sent_params.dart';

/// The one command [transport] was sent: its parameters, as the JSON an encoder wrote.
SentParams sentParams(RecordingTransport transport) =>
    commandParams(transport).single;

void main() {
  group('jsonNull', () {
    test('is the one value of its type, and writes itself as null', () {
      expect(jsonNull, isA<JsonNull>());
      expect(jsonNull.toJson(), isNull);
      expect(jsonEncode(<String, Object?>{'k': jsonNull}), '{"k":null}');
      expect(jsonNull.toString(), 'jsonNull');
    });

    test('is a JSON value that checkJson accepts', () {
      checkJson(<String, Object?>{'k': jsonNull});
    });
  });

  group('a typed call', () {
    late RecordingTransport transport;
    late EffectsEngine engine;

    setUp(() {
      transport = RecordingTransport();
      engine = EffectsEngine(transport);
    });

    test('writes jsonNull as null for a required key', () async {
      await engine.prop.set_(
        layer: ItemReference.number(4),
        path: 'a/b',
        value: jsonNull,
      );
      expect(sentParams(transport), <String, Object?>{
        PropSetKeys.layer: 4,
        PropSetKeys.path: 'a/b',
        PropSetKeys.value: null,
      });
    });

    test('writes jsonNull as null for an optional key', () async {
      await engine.prop.addKey(layer: ItemReference.number(4), value: jsonNull);
      expect(sentParams(transport), <String, Object?>{
        PropAddKeyKeys.layer: 4,
        PropAddKeyKeys.value: null,
      });
    });

    test('leaves out an optional key that is Dart null', () async {
      await engine.prop.addKey(layer: ItemReference.number(4), value: null);
      expect(sentParams(transport), <String, Object?>{PropAddKeyKeys.layer: 4});
    });

    test('writes every other value as it was, a falsy one too', () async {
      for (final Object value in <Object>[
        0,
        0.5,
        false,
        '',
        <Object?>[],
        <String, Object?>{},
        const Vec2(1, 2),
      ]) {
        transport.requests.clear();
        await engine.prop.set_(
          layer: ItemReference.number(4),
          path: 'a/b',
          value: value,
        );
        expect(
          sentParams(transport)[PropSetKeys.value],
          jsonDecode(jsonEncode(value)),
          reason: '$value',
        );
        expect(sentParams(transport), contains(PropSetKeys.value));
      }
    });

    test('takes null from extra as null, and jsonNull the same', () async {
      await engine.prop.addKey(
        extra: <String, Object?>{'a': null, 'b': jsonNull},
      );
      expect(sentParams(transport), <String, Object?>{'a': null, 'b': null});
    });

    test('lets a typed jsonNull replace an extra key', () async {
      await engine.prop.addKey(
        value: jsonNull,
        extra: <String, Object?>{PropAddKeyKeys.value: 3},
      );
      expect(sentParams(transport), <String, Object?>{
        PropAddKeyKeys.value: null,
      });
    });

    test('keeps an extra key a typed Dart null leaves out', () async {
      await engine.prop.addKey(
        value: null,
        extra: <String, Object?>{PropAddKeyKeys.value: 3},
      );
      expect(sentParams(transport), <String, Object?>{PropAddKeyKeys.value: 3});
    });
  });

  group('jsonNull handed to the engine directly', () {
    late RecordingTransport transport;
    late EffectsEngine engine;

    setUp(() {
      transport = RecordingTransport();
      engine = EffectsEngine(transport);
    });

    test('in exec is written as null, nested too', () async {
      await engine.exec(
        'a.command',
        params: <String, Object?>{
          'top': jsonNull,
          'list': <Object?>[1, jsonNull, null],
          'map': <String, Object?>{'inner': jsonNull},
        },
      );
      expect(sentParams(transport), <String, Object?>{
        'top': null,
        'list': <Object?>[1, null, null],
        'map': <String, Object?>{'inner': null},
      });
    });

    test('in a step of run is written as null', () async {
      transport.reply = <Object?>[null];
      await engine.run(<RunStep>[
        const RunStep('a.command', params: <String, Object?>{'v': jsonNull}),
      ]);
      final Object? sent = jsonDecode(transport.requests.single.json);
      expect(sent, <String, Object?>{
        'steps': <Object?>[
          <String, Object?>{
            'command': 'a.command',
            'params': <String, Object?>{'v': null},
          },
        ],
      });
    });

    test('in a typed call of the engine itself is written as null', () async {
      transport.reply = <String, Object?>{};
      await engine.set(
        path: 'a/b',
        layer: const ItemReference.number(4),
        value: jsonNull,
      );
      expect(jsonDecode(transport.requests.single.json), <String, Object?>{
        'layer': 4,
        'path': 'a/b',
        'value': null,
      });
    });

    test('is never refused as not JSON', () async {
      await expectLater(
        engine.exec('a.command', params: <String, Object?>{'v': jsonNull}),
        completes,
      );
    });
  });
}
