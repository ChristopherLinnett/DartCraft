// What holds the recordings the stand-ins answer with to the engine: the gate reads every recorded
// reply with the read that answers it and asks each parser which fields it reads, and the
// integration test (`example/integration_test/state_engine_test.dart`) holds a real engine's
// replies to what is found here. A field is never named in a test: the parsers name it.

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/facade_counts.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_value.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/engine_questions.dart';
import '../../example/integration_test/reply_shapes.dart';
import '../support/parser_keys.dart';
import '../support/read_fields.dart';
import '../support/read_table.dart';
import '../support/recorded_engine.dart';
import '../support/recording_transport.dart';
import '../support/reply_changes.dart';

void main() {
  final List<RecordedReply> replies = recordedReplies();
  // Asked for when a test needs it, so that a recording the parsers refuse is reported by the
  // test that reads each recording, which names the file, and not at the load of this file.
  late final Map<String, Map<String, ReadField>> reads = recordedReads();

  group('every recorded reply of a read the state layer makes', () {
    test('is read by that read, so a recording that an engine would write '
        'another way, or a parser that reads another field, fails here by '
        'the name of the field', () {
      expect(replies, isNotEmpty);
      for (final RecordedReply reply in replies) {
        expect(
          () => reply.read.parse(ReplyValue(reply.read.tool, reply.json)),
          returnsNormally,
          reason: '${readName(reply.read)}: ${reply.where}',
        );
      }
    });

    test('is held for each read of the table, one at least, so that no read '
        'goes unpinned', () {
      for (final DocumentRead<Object> read in sampleReads) {
        expect(
          replies.where(
            (RecordedReply r) => readName(r.read) == readName(read),
          ),
          isNotEmpty,
          reason: readName(read),
        );
        expect(reads[readName(read)], isNotEmpty, reason: readName(read));
      }
      expect(
        reads.keys.toSet(),
        sampleReads.map(readName).toSet(),
        reason: 'a read the recordings hold that the table does not',
      );
    });
  });

  group('every field a read reads', () {
    test('is refused by its name when a reply holds it under another name', () {
      final List<String> notNamed = <String>[];
      for (final MapEntry<String, Map<String, ReadField>> read
          in reads.entries) {
        for (final MapEntry<String, ReadField> field in read.value.entries) {
          if (!field.value.required) {
            continue;
          }
          final RecordedReply holder = replies.firstWhere(
            (RecordedReply r) =>
                readName(r.read) == read.key &&
                shapeOf(r.json).containsKey(field.key),
          );
          final String? named = namedByRefusal(
            holder.read,
            renamedAt(holder.json, field.key),
          );
          // A refusal names the renamed field, or another of the object it sat in when the read
          // takes the object as another kind of node without it: a group that lost its
          // `children` is read as a property, and then lacks its `type`.
          if (named == null ||
              parentOf(generalised(named)) != parentOf(field.key)) {
            notNamed.add('${read.key} ${field.key}: refused as $named');
          }
        }
      }
      expect(notNamed, isEmpty);
    });

    test('is read when a reply holds it, if the read takes it only then: the '
        'recorded reply is read another way without it', () {
      for (final MapEntry<String, Map<String, ReadField>> read
          in reads.entries) {
        for (final MapEntry<String, ReadField> field in read.value.entries) {
          if (field.value.required) {
            continue;
          }
          final RecordedReply holder = replies.firstWhere(
            (RecordedReply r) =>
                readName(r.read) == read.key &&
                shapeOf(r.json).containsKey(field.key),
          );
          expect(
            parsed(holder.read, renamedAt(holder.json, field.key)),
            isNot(equals(parsed(holder.read, holder.json))),
            reason: '${read.key} ${field.key}',
          );
        }
      }
    });
  });

  test('every key a read names in its code, in whatever branch, is a field '
      'the recordings hold for that read, so none goes unpinned', () async {
    final Map<String, Set<String>> named = await keysNamedByReads();
    for (final DocumentRead<Object> read in sampleReads) {
      final String kind = read.runtimeType.toString();
      expect(named[kind], isNotEmpty, reason: kind);
      final Set<String> held = <String>{
        for (final String path in reads[readName(read)]!.keys)
          path.substring(path.lastIndexOf('.') + 1).replaceAll('[]', ''),
      };
      expect(
        named[kind]!.difference(held),
        isEmpty,
        reason: '$kind names these keys, and no recording of it holds them',
      );
    }
  });

  test('every field a read reads is held by a recorded session, as the parser '
      'reads it there, so that a move of the pin to another engine, which '
      'records the sessions again and leaves the single replies as they were, '
      'fails here by the name of a field that engine renamed', () {
    final Map<String, Map<String, ReadField>> bySessions = recordedReads(
      only: (RecordedReply reply) => reply.inSession,
    );
    final List<String> unheld = <String>[];
    for (final MapEntry<String, Map<String, ReadField>> read in reads.entries) {
      for (final MapEntry<String, ReadField> field in read.value.entries) {
        final ReadField? held = bySessions[read.key]?[field.key];
        if (held == null || held.required != field.value.required) {
          unheld.add('${read.key} ${field.key}');
        }
      }
    }
    expect(
      unheld,
      isEmpty,
      reason:
          'only a single reply holds these as the parser reads them, and a '
          'move records the sessions again and not the single replies: a '
          "session's recipe must reach them",
    );
  });

  test('the sessions were recorded by the engine at the pin: a pin that '
      "brings another engine fails here until every session's recipe is run "
      'again', () {
    expect(
      (recordingsIndex()! as Map<String, Object?>)['engine'],
      FacadeCounts.pin,
      reason:
          'the pin brings another engine than the one the sessions of '
          'test/fixtures were recorded from: `dart run craft_gate:update` '
          'makes the sessions '
          'again when it moves the pin, and by hand it is `dart run '
          'tool/record_sessions.dart <built parent> test/fixtures`, which '
          'writes the engine commit under `engine`',
    );
  });

  group('the tick', () {
    test('is the same count of ticks to a second in every recording that holds '
        'a playhead and the time of the project it stands at', () {
      // The playhead's ticks and the project's seconds are one moment, written two ways.
      for (final (String state, String project) in <(String, String)>[
        ('facts.playhead.1.get_state', 'facts.playhead.2.get_project'),
        ('facts.time.go.5.get_state', 'facts.time.go.6.get_project'),
      ]) {
        final Object? ticks = at(jsonOf(recorded(state)), <Object>[
          'state',
          'times',
          '177',
        ]);
        final Object? seconds = jsonOf(recorded(project))['time'];
        expect(EngineTicks.perSecond, 254016000000);
        expect(EngineTicks.toSeconds(ticks! as int), seconds, reason: state);
        expect(
          ((seconds! as num) * EngineTicks.perSecond).round(),
          ticks,
          reason: state,
        );
      }
    });
  });

  group('the bridge\'s own reads, over a stand-in', () {
    Future<void> run({String? changing}) async {
      final RecordedEngine engine = RecordedEngine()
        ..state(recorded('facts.fields.0.get_state'))
        ..history(recorded('facts.fields.3.history'));
      final RecordingTransport transport = RecordingTransport(
        reply: <String, Object?>{},
        answerLine: engine.answer,
      );
      final EffectsEngine effects = EffectsEngine(transport);
      // What a read that wrongly changed the document would do: it makes a step.
      Future<void> read(String name, Future<Object?> Function() call) async {
        await call();
        if (changing == name) {
          engine.history(
            withStepOnTop(recorded('facts.fields.3.history'), id: 'sX'),
          );
        }
      }

      await expectReadsChangeNothing(
        reads: <String, Future<void> Function()>{
          'props': () =>
              read('props', () => effects.props(layer: ItemReference.id(1))),
          'get': () => read(
            'get',
            () => effects.get(
              path: 'transform/opacity',
              layer: ItemReference.id(1),
            ),
          ),
          'timings': () => read('timings', () => effects.timings()),
          'recovery': () => read('recovery', effects.recovery),
        },
        history: () => askTool(effects.mcp, EngineTools.history),
        state: () => askTool(effects.mcp, EngineTools.getState),
      );
    }

    test('leave the history and the state as they were', () => run());

    test('are compared as values: `2` and `2.0` are one number, and `2` and '
        '`2.5` are two, in any order of the keys', () async {
      Future<void> compare(Object? before, Object? after) async {
        final List<Object?> answers = <Object?>[before, after];
        int asked = 0;
        await expectReadsChangeNothing(
          reads: <String, Future<void> Function()>{'a read': () async {}},
          history: () async => answers[asked++ == 0 ? 0 : 1],
          state: () async => const <String, Object?>{},
        );
      }

      await compare(
        <String, Object?>{
          'a': 2,
          'b': <Object?>[1.5],
        },
        <String, Object?>{
          'b': <Object?>[1.5],
          'a': 2.0,
        },
      );
      await expectLater(
        compare(<String, Object?>{'a': 2}, <String, Object?>{'a': 2.5}),
        throwsA(
          isA<TestFailure>().having(
            (TestFailure e) => e.message,
            'message',
            contains('`a read` changed the history'),
          ),
        ),
      );
    });

    test('are shown by name to have changed the history when one does', () {
      for (final String name in <String>[
        'props',
        'get',
        'timings',
        'recovery',
      ]) {
        expect(
          () => run(changing: name),
          throwsA(
            isA<TestFailure>().having(
              (TestFailure e) => e.message,
              'message',
              contains('`$name` changed the history'),
            ),
          ),
          reason: name,
        );
      }
    });
  });
}
