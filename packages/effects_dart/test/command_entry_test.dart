import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/command_entry.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/recording_transport.dart';

void main() {
  group('the generated command entry', () {
    test('sends the id and the typed parameters as an exec', () async {
      final RecordingTransport transport = RecordingTransport(reply: 7);
      final Object? reply = await GeneratedCommandEntry.command(
        EffectsEngine(transport),
        'a.command',
        <String, Object?>{'layer': const ItemReference.number(2), 'count': 3},
      );
      expect(reply, 7);
      expectSent(transport, (
        'exec',
        <String, Object?>{
          'command': 'a.command',
          'params': <String, Object?>{'layer': 2, 'count': 3},
        },
      ));
    });

    test('leaves engine.command to the command namespace', () {
      expect(
        EffectsEngine(RecordingTransport()).command,
        isA<CommandCommands>(),
      );
    });

    test('leaves out a typed parameter that is null', () async {
      final RecordingTransport transport = RecordingTransport();
      await GeneratedCommandEntry.command(
        EffectsEngine(transport),
        'a.command',
        <String, Object?>{'kept': 1, 'absent': null},
      );
      expectSent(transport, (
        'exec',
        <String, Object?>{
          'command': 'a.command',
          'params': <String, Object?>{'kept': 1},
        },
      ));
    });

    test('passes the extra keys through', () async {
      final RecordingTransport transport = RecordingTransport();
      await GeneratedCommandEntry.command(
        EffectsEngine(transport),
        'a.command',
        <String, Object?>{},
        extra: <String, Object?>{'stray': 'x', 'nested': null},
      );
      expectSent(transport, (
        'exec',
        <String, Object?>{
          'command': 'a.command',
          'params': <String, Object?>{'stray': 'x', 'nested': null},
        },
      ));
    });

    test(
      'a typed key replaces an extra one, and a null one does not',
      () async {
        final RecordingTransport transport = RecordingTransport();
        await GeneratedCommandEntry.command(
          EffectsEngine(transport),
          'a.command',
          <String, Object?>{'typed': 2, 'left': null},
          extra: <String, Object?>{'typed': 1, 'left': 'kept'},
        );
        expectSent(transport, (
          'exec',
          <String, Object?>{
            'command': 'a.command',
            'params': <String, Object?>{'typed': 2, 'left': 'kept'},
          },
        ));
      },
    );

    test('makes a step of the keys a call sends for the same arguments, '
        'typed keys over extra ones, a null one left out and jsonNull kept, '
        'and sends nothing', () async {
      for (final (Map<String, Object?> params, Map<String, Object?> extra)
          in <(Map<String, Object?>, Map<String, Object?>)>[
            (
              <String, Object?>{'layer': const ItemReference.number(2)},
              const {},
            ),
            (
              <String, Object?>{'typed': 2, 'left': null, 'none': jsonNull},
              <String, Object?>{'typed': 1, 'left': 'kept', 'more': null},
            ),
            (const <String, Object?>{}, const <String, Object?>{}),
          ]) {
        final RecordingTransport transport = RecordingTransport();
        await GeneratedCommandEntry.command(
          EffectsEngine(transport),
          'a.command',
          params,
          extra: extra,
        );
        final RunStep step = GeneratedCommandEntry.step(
          'a.command',
          params,
          extra: extra,
        );
        expect(step.command, 'a.command');
        expect(
          jsonEncode(step),
          transport.requests.single.json,
          reason: '$params over $extra',
        );
      }
    });

    test('refuses a value that is not JSON before the transport', () async {
      final RecordingTransport transport = RecordingTransport();
      await expectLater(
        GeneratedCommandEntry.command(
          EffectsEngine(transport),
          'a.command',
          <String, Object?>{'when': DateTime(2026)},
        ),
        throwsA(
          isA<InvalidParamsException>().having(
            (InvalidParamsException e) => e.detail,
            'detail',
            'params.when is not JSON: DateTime',
          ),
        ),
      );
      expect(transport.requests, isEmpty);
    });
  });
}
