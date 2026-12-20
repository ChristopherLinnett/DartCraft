// The stand-in engine's replies are the recorded ones: each fixture is the file its index entry
// describes, single replies and whole sessions alike, and what the stand-in and the named changes
// write is what the engine wrote. A single reply is one line of the answers to a recipe, the lines
// of a session that keeps only those.

import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart' show recordingIndex;
import 'package:crypto/crypto.dart';
import 'package:effects_dart/src/generated/engine_tools.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/conformance/corpus_files.dart'
    show containerMarker;
import '../../example/integration_test/recorded_commands.dart' show Refusal;
import '../../tool/record_sessions.dart'
    show crc32Of, picturesKey, refusalsKey, refusedKey, tinyPicture;
import '../support/recorded_engine.dart';

void main() {
  final Map<String, Object?> index = recordingsIndex();
  final List<Map<String, Object?>> entries = <Map<String, Object?>>[
    if (index case {'replies': final List<Object?> replies})
      for (final Object? entry in replies) entry! as Map<String, Object?>,
  ];
  // A session is two files: the lines one run of the engine's command line was sent, and the lines
  // it answered.
  final List<Map<String, Object?>> sessions = <Map<String, Object?>>[
    if (index case {'sessions': final List<Object?> sessions})
      for (final Object? session in sessions) session! as Map<String, Object?>,
  ];
  // A recipe is the lines of a session and no file of its answers: only its single replies are kept.
  final List<Map<String, Object?>> recipes = <Map<String, Object?>>[
    if (index case {'recipes': final List<Object?> recipes})
      for (final Object? recipe in recipes) recipe! as Map<String, Object?>,
  ];
  Map<String, Object?> fileOf(Map<String, Object?> session, String part) =>
      session[part]! as Map<String, Object?>;
  List<String> linesOf(Map<String, Object?> session, String part) =>
      File('$fixtures/${fileOf(session, part)['file']}').readAsLinesSync();

  // What every file of the lines a recipe or a session was sent holds: a mark, which only asks the
  // engine to wait, or a call of a tool, whose id is its line's number (a batch's messages carry
  // the numbers from it on), and no mark twice.
  void expectSentLines(String name, List<String> steps) {
    final Set<String> marks = <String>{};
    for (int index = 0; index < steps.length; index++) {
      final String where = '$name, line ${index + 1}';
      final Object? sent = jsonDecode(steps[index]);
      final List<Object?> messages = sent is List<Object?>
          ? sent
          : <Object?>[sent];
      for (int message = 0; message < messages.length; message++) {
        final Map<String, Object?> step =
            messages[message]! as Map<String, Object?>;
        if (step['id'] case final String mark) {
          expect(sent, isA<Map<String, Object?>>(), reason: where);
          expect(step['method'], 'ping', reason: where);
          expect(
            mark.startsWith('case: ') || mark.startsWith('setup: '),
            isTrue,
            reason: where,
          );
          expect(marks.add(mark), isTrue, reason: '$where: $mark twice');
        } else {
          expect(step['id'], index + 1 + message, reason: where);
          expect(step['method'], 'tools/call', reason: where);
        }
      }
    }
    expect(marks, isNotEmpty, reason: name);
  }

  test('the index lists every fixture, and each only once', () {
    final List<String> listed = <String>[
      for (final Map<String, Object?> entry in entries)
        entry['file']! as String,
      for (final Map<String, Object?> session in sessions)
        for (final String part in <String>['steps', 'replies'])
          fileOf(session, part)['file']! as String,
      for (final Map<String, Object?> recipe in recipes)
        fileOf(recipe, 'steps')['file']! as String,
    ]..sort();
    final List<String> present = <String>[
      for (final FileSystemEntity file in Directory(fixtures).listSync())
        if (!file.path.endsWith('/$recordingIndex')) file.uri.pathSegments.last,
    ]..sort();
    expect(listed, isNotEmpty);
    expect(listed, present);
    expect(listed.toSet(), hasLength(listed.length));
  });

  test(
    'every fixture is the recorded reply its index entry describes: the same '
    'number of bytes and the same checksum',
    () {
      for (final Map<String, Object?> entry in entries) {
        final String name = entry['file']! as String;
        final List<int> bytes = File('$fixtures/$name').readAsBytesSync();
        expect(bytes, hasLength(entry['bytes']! as int), reason: name);
        expect(crc32Of(bytes), entry['crc32'], reason: name);
        expect(sha256.convert(bytes).toString(), entry['sha256'], reason: name);
      }
    },
  );

  group('a single reply', () {
    test('is the answer to one line of a recipe the index lists, and its file '
        'is named by that line: the recipe, the case, the place among the '
        "case's lines and the call", () {
      const String caseMark = 'case: ';
      for (final Map<String, Object?> entry in entries) {
        final String name = entry['file']! as String;
        final Map<String, Object?> recipe = recipes.singleWhere(
          (Map<String, Object?> listed) => listed['name'] == entry['recipe'],
        );
        final List<String> lines = linesOf(recipe, 'steps');
        final int line = entry['line']! as int;
        expect(line, inInclusiveRange(1, lines.length), reason: name);
        final List<Object?> sent = lines.map(jsonDecode).toList();
        final int opened = sent.lastIndexWhere(
          (Object? step) =>
              step is Map<String, Object?> &&
              '${step['id']}'.startsWith(caseMark),
          line - 1,
        );
        expect(
          opened,
          inInclusiveRange(0, line - 2),
          reason: '$name, its case',
        );
        final String opens =
            (sent[opened]! as Map<String, Object?>)['id']! as String;
        final String call = switch (sent[line - 1]) {
          List<Object?>() => 'batch',
          {
            'params': {
              'name': EngineTools.commandRun,
              'arguments': {'id': final String command},
            },
          } =>
            'exec-$command',
          {'params': {'name': final String tool}} => tool,
          _ => fail('$name answers no call'),
        };
        expect(
          name,
          '${recipe['name']}.${opens.substring(caseMark.length)}.'
          '${line - opened - 2}.$call.json',
        );
        final Object? reply = jsonDecode(
          File('$fixtures/$name').readAsStringSync(),
        );
        expect(
          reply is List<Object?>,
          sent[line - 1] is List<Object?>,
          reason: '$name answers a line that is a batch if it is one',
        );
        List<Object?> idsOf(Object? message) => <Object?>[
          for (final Object? one
              in message is List<Object?> ? message : <Object?>[message])
            (one! as Map<String, Object?>)['id'],
        ];
        expect(idsOf(reply), idsOf(sent[line - 1]), reason: name);
        expect(
          switch (reply) {
            {'result': {'isError': true}} => true,
            _ => false,
          },
          (recipe[refusedKey] as List<Object?>? ?? <Object?>[]).contains(line),
          reason: '$name is a refusal if the index lists its line as one',
        );
      }
    });
  });

  test('no fixture holds the path of a home folder', () {
    for (final String name in <String>[
      for (final Map<String, Object?> entry in entries)
        entry['file']! as String,
      for (final Map<String, Object?> session in sessions)
        for (final String part in <String>['steps', 'replies'])
          fileOf(session, part)['file']! as String,
      for (final Map<String, Object?> recipe in recipes)
        fileOf(recipe, 'steps')['file']! as String,
    ]) {
      final String text = File('$fixtures/$name').readAsStringSync();
      expect(text, isNot(contains('/Users/')), reason: name);
      expect(text, isNot(contains('/home/')), reason: name);
    }
  });

  group('a recorded session', () {
    test('is listed: the controllers\' two, the one of none, the three of the '
        'history, of a layer\'s time and of the jobs, the scene that reaches '
        'every field, the inspector\'s scene of its every call, and the '
        'refusals the example\'s stand-ins of the engine make', () {
      expect(
        sessions.map((Map<String, Object?> session) => session['name']),
        <String>[
          'ct.timeline',
          'ct.inspector',
          'gen3.inspector',
          'st35.history',
          'st35.time',
          'st35.jobs',
          'st4.scene',
          'ed.inspector',
          'ed.refusals',
        ],
      );
    });

    test('is the two files its index entry describes: the same number of '
        'bytes, the same checksum and the same number of lines', () {
      for (final Map<String, Object?> session in sessions) {
        for (final String part in <String>['steps', 'replies']) {
          final Map<String, Object?> entry = fileOf(session, part);
          final String name = entry['file']! as String;
          expect(name, '${session['name']}.$part.jsonl');
          final List<int> bytes = File('$fixtures/$name').readAsBytesSync();
          expect(bytes, hasLength(entry['bytes']! as int), reason: name);
          expect(crc32Of(bytes), entry['crc32'], reason: name);
          expect(
            linesOf(session, part),
            hasLength(entry['lines']! as int),
            reason: name,
          );
        }
      }
    });

    test('holds a reply for each line it sent, with the line\'s own id: its '
        'number for a call, and its name for a mark', () {
      for (final Map<String, Object?> session in sessions) {
        final String name = session['name']! as String;
        final List<String> steps = linesOf(session, 'steps');
        final List<String> replies = linesOf(session, 'replies');
        expect(replies, hasLength(steps.length), reason: name);
        expectSentLines(name, steps);
        final List<int> refused = <int>[];
        for (int index = 0; index < steps.length; index++) {
          final Map<String, Object?> step =
              jsonDecode(steps[index]) as Map<String, Object?>;
          final Map<String, Object?> reply =
              jsonDecode(replies[index]) as Map<String, Object?>;
          expect(reply['id'], step['id'], reason: '$name, line ${index + 1}');
          if (reply case {'result': {'isError': true}}) {
            refused.add(index + 1);
          }
          expect(
            reply.containsKey('error'),
            isFalse,
            reason: '$name, line ${index + 1}',
          );
        }
        expect(session[refusedKey] ?? <int>[], refused, reason: name);
      }
    });

    test(
      'holds, for each line it lists as refused and for no other, the kind '
      'and the sentence the SDKs refuse it with, in the order of the lines',
      () {
        int listed = 0;
        for (final Map<String, Object?> session in sessions) {
          final String name = session['name']! as String;
          final List<Object?> refusals =
              session[refusalsKey] as List<Object?>? ?? const <Object?>[];
          expect(
            <Object?>[
              for (final Object? refusal in refusals)
                (refusal! as Map<String, Object?>)['line'],
            ],
            session[refusedKey] ?? <int>[],
            reason: name,
          );
          for (final Object? refusal in refusals) {
            expect(
              refusal,
              isA<Map<String, Object?>>()
                  .having(
                    (Map<String, Object?> entry) => entry.keys,
                    'its keys',
                    <String>['line', Refusal.answerKey],
                  )
                  .having(
                    (Map<String, Object?> entry) =>
                        Refusal.fromJson(entry[Refusal.answerKey]),
                    'its refusal',
                    isNotNull,
                  ),
              reason: name,
            );
            listed++;
          }
        }
        expect(listed, greaterThan(0), reason: 'the sessions record refusals');
      },
    );

    test('holds replies that are the same line when read and written again, so '
        'a named change writes a reply as the engine does', () {
      for (final Map<String, Object?> session in sessions) {
        final List<String> replies = linesOf(session, 'replies');
        for (int index = 0; index < replies.length; index++) {
          expect(
            jsonEncode(jsonDecode(replies[index])),
            replies[index],
            reason: '${session['name']}, line ${index + 1}',
          );
        }
      }
    });
  });

  group('a recipe', () {
    test('is listed: the scenes the single replies are read in, and no scene '
        'that none is', () {
      expect(
        recipes.map((Map<String, Object?> recipe) => recipe['name']),
        <String>['facts', 'facts2', 'b2facts', 'jobline', 'progress'],
      );
      expect(
        <Object?>{
          for (final Map<String, Object?> entry in entries) entry['recipe'],
        },
        <Object?>{
          for (final Map<String, Object?> recipe in recipes) recipe['name'],
        },
      );
    });

    test('is the file its index entry describes: the same number of bytes, the '
        'same checksum and the same number of lines', () {
      for (final Map<String, Object?> recipe in recipes) {
        final Map<String, Object?> entry = fileOf(recipe, 'steps');
        final String name = entry['file']! as String;
        expect(name, '${recipe['name']}.steps.jsonl');
        final List<int> bytes = File('$fixtures/$name').readAsBytesSync();
        expect(bytes, hasLength(entry['bytes']! as int), reason: name);
        expect(crc32Of(bytes), entry['crc32'], reason: name);
        expect(sha256.convert(bytes).toString(), entry['sha256'], reason: name);
        expect(linesOf(recipe, 'steps'), hasLength(entry['lines']! as int));
      }
    });

    test('sends a mark or a call of a tool in each line, the calls numbered by '
        'their lines', () {
      for (final Map<String, Object?> recipe in recipes) {
        expectSentLines(recipe['name']! as String, linesOf(recipe, 'steps'));
      }
    });

    test('lists as refused only calls of its own lines, each once and in the '
        'order they are sent', () {
      for (final Map<String, Object?> recipe in recipes) {
        final List<String> steps = linesOf(recipe, 'steps');
        final List<Object?> refused =
            recipe[refusedKey] as List<Object?>? ?? <Object?>[];
        expect(refused, <Object?>[
          for (int line = 1; line <= steps.length; line++)
            if (refused.contains(line))
              if (jsonDecode(steps[line - 1]) case {'id': String _})
                'line $line, a mark'
              else
                line,
        ], reason: '${recipe['name']}');
      }
    });

    test('lists the pictures its lines import, by their paths in the folder the engine runs '
        'in, and no other', () {
      // Every file a line of the recipe imports: the engine's commands name them under `paths`.
      Iterable<String> imported(Object? sent) sync* {
        switch (sent) {
          case final Map<String, Object?> object:
            if (object['paths'] case final List<Object?> paths) {
              yield* paths.cast<String>();
            }
            yield* object.values.expand(imported);
          case final List<Object?> list:
            yield* list.expand(imported);
          default:
        }
      }

      // The engine reads a file only by its absolute path, so a line names a picture by its path in
      // the folder, which the sender writes where the marker stands.
      String inFolder(Object? picture) => '$containerMarker/$picture';
      for (final Map<String, Object?> recipe in recipes) {
        expect(
          <Object?>{
            for (final String line in linesOf(recipe, 'steps'))
              ...imported(jsonDecode(line)),
          }..remove(inFolder(tinyPicture)),
          <Object?>{
            for (final Object? picture
                in recipe[picturesKey] as List<Object?>? ?? <Object?>[])
              inFolder(picture),
          },
          reason: '${recipe['name']}',
        );
      }
    });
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
      ..asBridge = false
      ..state(recorded('facts.fields.0.get_state'))
      ..history(recorded('b2facts.e_after.0.history'))
      ..answers('get_comp', <String, Object?>{
        'comp': 'C0',
      }, recorded('facts.fields.2.get_comp'));
    const String batch = 'b2facts.rpc_batch.0.batch';
    expect(engine.answer(sentTo(batch)), recorded(batch));
    expect(engine.unanswered, isEmpty);
  });
}
