// What makes the recordings again when a move of the pin changes the engine: the sessions are sent
// to the engine's command line, replies are held to what a recording is, and the fixtures are
// written only once every session was answered whole.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../example/integration_test/reply_shapes.dart';
import '../tool/record_sessions.dart';

const String fixturesFolder = 'test/fixtures';

/// A stand-in for the engine's command line: it answers each line it is sent with a reply that
/// holds the line's id and, in a result, an address that differs in every run, and it ends when
/// its input does, or within 5 seconds of hearing nothing. It never starts the real command line.
const String standInEngine = r'''#!/bin/bash
count=0
while IFS= read -r -t 5 line; do
  count=$((count + 1))
  id=$(printf '%s' "$line" | sed -E 's/^\{"jsonrpc":"2.0","id":("[^"]*"|[0-9]+),.*/\1/')
  if [ "$line" = '{"fail":true}' ]; then
    printf '{"error":{"message":"refused"},"id":%s,"jsonrpc":"2.0"}\n' "$id"
  else
    printf '{"id":%s,"jsonrpc":"2.0","result":{"address":"s%s%s"}}\n' "$id" "$RANDOM" "$RANDOM"
  fi
done
''';

/// A copy of the fixtures' index and the session files of its first [sessions] sessions, in a
/// scratch folder, so what a recording writes is the scratch folder's alone.
Directory scratchFixtures({int sessions = 2}) {
  final Directory scratch = Directory.systemTemp.createTempSync(
    'record-fixtures-',
  );
  addTearDown(() => scratch.deleteSync(recursive: true));
  final Map<String, Object?> index =
      jsonDecode(File('$fixturesFolder/$indexFile').readAsStringSync())!
          as Map<String, Object?>;
  final List<Object?> kept = (index['sessions']! as List<Object?>)
      .take(sessions)
      .toList();
  index['sessions'] = kept;
  for (final Object? session in kept) {
    for (final String part in <String>['steps', 'replies']) {
      final String name =
          ((session! as Map<String, Object?>)[part]!
                  as Map<String, Object?>)['file']!
              as String;
      File('$fixturesFolder/$name').copySync(p.join(scratch.path, name));
    }
  }
  File(p.join(scratch.path, indexFile)).writeAsStringSync(indexText(index));
  return scratch;
}

/// The stand-in engine as a file, or the engine [script] says as one.
File engineFile([String script = standInEngine]) {
  final Directory scratch = Directory.systemTemp.createTempSync(
    'stand-in-engine-',
  );
  addTearDown(() => scratch.deleteSync(recursive: true));
  final File file = File(p.join(scratch.path, 'effectcraft-cli'))
    ..writeAsStringSync(script);
  Process.runSync('chmod', <String>['+x', file.path]);
  return file;
}

String call(int id) =>
    '{"jsonrpc":"2.0","id":$id,"method":"tools/call","params":{"name":"get_state","arguments":{}}}';

String mark(String name) => '{"jsonrpc":"2.0","id":"$name","method":"ping"}';

Map<String, Object?> readIndex(Directory folder) =>
    jsonDecode(File(p.join(folder.path, indexFile)).readAsStringSync())!
        as Map<String, Object?>;

String filesOf(Directory folder) => <String>[
  for (final FileSystemEntity file
      in folder.listSync()..sort(
        (FileSystemEntity a, FileSystemEntity b) => a.path.compareTo(b.path),
      ))
    if (file is File)
      '${p.basename(file.path)}: ${base64.encode(file.readAsBytesSync())}',
].join('\n');

void main() {
  group('the index', () {
    test('is written as the file holds it, so a recording changes only what it records', () {
      final String text = File('$fixturesFolder/$indexFile').readAsStringSync();
      expect(indexText(jsonDecode(text)! as Map<String, Object?>), text);
    });

    test('lists every session file by the numbers entryOf reads of it', () {
      final Map<String, Object?> index = readIndex(Directory(fixturesFolder));
      for (final Object? listed in index['sessions']! as List<Object?>) {
        for (final String part in <String>['steps', 'replies']) {
          final Map<String, Object?> entry =
              (listed! as Map<String, Object?>)[part]! as Map<String, Object?>;
          expect(
            entryOf(File('$fixturesFolder/${entry['file']}')),
            entry,
            reason: '${entry['file']}',
          );
        }
      }
    });

    test('names the checksum of the bytes a file holds, whatever the gzip trailer would say', () {
      expect(crc32Of(utf8.encode('123456789')), 0xcbf43926);
    });
  });

  test('the recipes\' picture is a PNG the engine can import: 64 by 48 pixels of one colour', () async {
    final ui.Codec codec = await ui.instantiateImageCodec(onePicture());
    final ui.Image image = (await codec.getNextFrame()).image;
    expect(<int>[image.width, image.height], <int>[64, 48]);
    final ByteData pixels = (await image.toByteData())!;
    final Set<int> colours = <int>{
      for (int at = 0; at < pixels.lengthInBytes; at += 4) pixels.getUint32(at),
    };
    expect(colours, hasLength(1));
  });

  group('replaying a recipe', () {
    test('sends each line once the one before was answered, and answers the lines as the engine '
        'wrote them, in order', () async {
      final List<String> steps = <String>[mark('case: a'), call(2), call(3)];
      final List<String> replies = await replay(
        engineFile(),
        steps,
        pause: Duration.zero,
      );
      checkReplies('stand-in', steps, replies);
      expect(replies, hasLength(3));
      expect(jsonDecode(replies[0]), containsPair('id', 'case: a'));
      expect(jsonDecode(replies[2]), containsPair('id', 3));
    });

    test('waits after the answer to a mark, and after no other', () async {
      final Stopwatch calls = Stopwatch()..start();
      await replay(engineFile(), <String>[
        call(1),
        call(2),
        call(3),
        call(4),
      ], pause: const Duration(milliseconds: 600));
      expect(calls.elapsedMilliseconds, lessThan(600));
      final Stopwatch marks = Stopwatch()..start();
      await replay(engineFile(), <String>[
        mark('case: a'),
        call(2),
      ], pause: const Duration(milliseconds: 600));
      expect(marks.elapsedMilliseconds, greaterThanOrEqualTo(600));
    });

    test('fails, naming how far it got, when the engine ends before it was sent every line', () async {
      // The stand-in's loop, but for an exit once it has answered one line.
      final File engine = engineFile(
        standInEngine.replaceFirst(
          '  count=\$((count + 1))\n',
          '  count=\$((count + 1))\n  if [ "\$count" -gt 1 ]; then exit 0; fi\n',
        ),
      );
      await expectLater(
        () => replay(engine, <String>[
          call(1),
          call(2),
          call(3),
        ], pause: Duration.zero),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            'the engine ended after 1 of 3 lines',
          ),
        ),
      );
    });

    test('fails, naming the line, when the engine says nothing in the time it is given, and ends '
        'it through its own handle', () async {
      final File silent = File(p.join(engineFile().parent.path, 'silent'))
        ..writeAsStringSync('#!/bin/bash\nread -r line\nread -r -t 4 line\n');
      Process.runSync('chmod', <String>['+x', silent.path]);
      await expectLater(
        () => replay(silent, <String>[
          call(1),
        ], wait: const Duration(milliseconds: 700)),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            'the engine gave no answer in 0 s to line 1: ${call(1)}',
          ),
        ),
      );
    });

    test('fails, naming the line, before the engine is started, when a line of the recipe is no JSON', () async {
      await expectLater(
        () => replay(File('/nowhere/effectcraft-cli'), <String>[
          call(1),
          'not json',
        ]),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            'line 2 of the recipe is no JSON',
          ),
        ),
      );
    });

    test(
      'fails, naming the file, when the engine is not there to start',
      () async {
        await expectLater(
          () => replay(File('/nowhere/effectcraft-cli'), <String>[call(1)]),
          throwsA(
            isA<RecordingFailure>().having(
              (RecordingFailure failure) => failure.message,
              'message',
              startsWith('/nowhere/effectcraft-cli could not start: '),
            ),
          ),
        );
      },
    );
  });

  group('holding replies to what a recording is', () {
    test(
      'accepts one reply for each line, with the line\'s id and no error',
      () {
        checkReplies(
          's',
          <String>[mark('case: a'), call(2)],
          <String>[
            '{"id":"case: a","jsonrpc":"2.0","result":{}}',
            '{"id":2,"jsonrpc":"2.0","result":{}}',
          ],
        );
      },
    );

    for (final (String name, List<String> replies, String message)
        in <(String, List<String>, String)>[
          (
            'too few replies',
            <String>['{"id":1,"result":{}}'],
            's: 1 replies to 2 lines',
          ),
          (
            'a reply for another line',
            <String>['{"id":1,"result":{}}', '{"id":9,"result":{}}'],
            's, line 2: the reply does not answer the line',
          ),
          (
            'a line that is no JSON',
            <String>['{"id":1,"result":{}}', 'not json'],
            's, line 2: the engine answered no JSON',
          ),
          (
            'an error',
            <String>['{"id":1,"result":{}}', '{"error":{},"id":2}'],
            's, line 2: the engine refused the line: {"error":{},"id":2}',
          ),
        ]) {
      test('refuses $name', () {
        expect(
          () => checkReplies('s', <String>[call(1), call(2)], replies),
          throwsA(
            isA<RecordingFailure>().having(
              (RecordingFailure failure) => failure.message,
              'message',
              message,
            ),
          ),
        );
      });
    }
  });

  group('recording', () {
    test('writes each session\'s replies, the numbers of them and the engine commit into the '
        'index, and changes no other file', () async {
      final Directory fixtures = scratchFixtures();
      final String before = filesOf(fixtures);
      final Map<String, Object?> indexBefore = readIndex(fixtures);
      final Map<String, String> stepsBefore = <String, String>{
        for (final FileSystemEntity file in fixtures.listSync())
          if (file.path.endsWith('.steps.jsonl'))
            file.path: (file as File).readAsStringSync(),
      };
      await record(engineFile(), fixtures, 'abc123', pause: Duration.zero);
      final Map<String, Object?> index = readIndex(fixtures);
      expect(index['engine'], 'abc123');
      // The single replies, every note and every recipe stay as they were: only the engine and
      // the numbers of each session's replies are the recording's to write.
      expect(<String>{...index.keys}, <String>{...indexBefore.keys});
      for (final String key in index.keys) {
        if (key == 'engine' || key == 'sessions') {
          continue;
        }
        expect(index[key], indexBefore[key], reason: key);
      }
      final List<Object?> sessionsBefore =
          indexBefore['sessions']! as List<Object?>;
      final List<Object?> sessionsAfter = index['sessions']! as List<Object?>;
      expect(sessionsAfter, hasLength(sessionsBefore.length));
      for (int place = 0; place < sessionsAfter.length; place++) {
        final Map<String, Object?> after =
            sessionsAfter[place]! as Map<String, Object?>;
        final Map<String, Object?> earlier =
            sessionsBefore[place]! as Map<String, Object?>;
        expect(<String>{...after.keys}, <String>{...earlier.keys});
        for (final String key in after.keys) {
          if (key != 'replies') {
            expect(after[key], earlier[key], reason: '${after['name']} $key');
          }
        }
      }
      stepsBefore.forEach((String path, String text) {
        expect(File(path).readAsStringSync(), text, reason: path);
      });
      for (final Object? listed in index['sessions']! as List<Object?>) {
        final Map<String, Object?> session = listed! as Map<String, Object?>;
        final Map<String, Object?> steps =
            session['steps']! as Map<String, Object?>;
        final Map<String, Object?> replies =
            session['replies']! as Map<String, Object?>;
        final List<String> recorded = File(
          p.join(fixtures.path, '${replies['file']}'),
        ).readAsLinesSync();
        expect(
          recorded,
          hasLength(
            File(p.join(fixtures.path, '${steps['file']}'))
                .readAsLinesSync()
                .length,
          ),
        );
        expect(
          replies,
          entryOf(File(p.join(fixtures.path, '${replies['file']}'))),
        );
        expect(steps, entryOf(File(p.join(fixtures.path, '${steps['file']}'))));
      }
      expect(filesOf(fixtures), isNot(before));
    });

    test('leaves the fixtures as they were when a session fails, though an earlier one was '
        'answered whole', () async {
      final Directory fixtures = scratchFixtures();
      // The second session's recipe holds a line the stand-in refuses.
      final Map<String, Object?> index = readIndex(fixtures);
      final String second =
          (((index['sessions']! as List<Object?>)[1]!
                      as Map<String, Object?>)['steps']!
                  as Map<String, Object?>)['file']!
              as String;
      final File recipe = File(p.join(fixtures.path, second));
      final List<String> lines = recipe.readAsLinesSync();
      recipe.writeAsStringSync(
        '${<String>[...lines.take(2), '{"fail":true}', ...lines.skip(3)].join('\n')}\n',
      );
      final String before = filesOf(fixtures);
      await expectLater(
        () => record(engineFile(), fixtures, 'abc123', pause: Duration.zero),
        throwsA(isA<RecordingFailure>()),
      );
      expect(filesOf(fixtures), before);
    });

    test('fails, naming the file, when the index or a recipe it lists is not there or is no JSON', () async {
      final Directory fixtures = scratchFixtures();
      final Map<String, Object?> first =
          (readIndex(fixtures)['sessions']! as List<Object?>).first!
              as Map<String, Object?>;
      final String recipe =
          (first['steps']! as Map<String, Object?>)['file']! as String;
      File(p.join(fixtures.path, recipe)).deleteSync();
      await expectLater(
        () => record(engineFile(), fixtures, 'abc123', pause: Duration.zero),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            '${p.join(fixtures.path, recipe)}, the recipe of ct.timeline, is not there',
          ),
        ),
      );
      File(p.join(fixtures.path, indexFile)).writeAsStringSync('{');
      await expectLater(
        () => record(engineFile(), fixtures, 'abc123', pause: Duration.zero),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            '${p.join(fixtures.path, indexFile)} is no JSON',
          ),
        ),
      );
      File(p.join(fixtures.path, indexFile)).deleteSync();
      await expectLater(
        () => record(engineFile(), fixtures, 'abc123', pause: Duration.zero),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            startsWith('${p.join(fixtures.path, indexFile)} cannot be read: '),
          ),
        ),
      );
    });

    test(
      'records replies as the engine wrote them, values that differ in every run included, '
      'and what holds two recordings to each other is the shape of a reply',
      () async {
        final Directory first = scratchFixtures(sessions: 1);
        final Directory second = scratchFixtures(sessions: 1);
        await record(engineFile(), first, 'abc123', pause: Duration.zero);
        await record(engineFile(), second, 'abc123', pause: Duration.zero);
        final String repliesFile =
            (((readIndex(first)['sessions']! as List<Object?>).single!
                        as Map<String, Object?>)['replies']!
                    as Map<String, Object?>)['file']!
                as String;
        final List<String> one = File(p.join(first.path, repliesFile))
            .readAsLinesSync();
        final List<String> other = File(p.join(second.path, repliesFile))
            .readAsLinesSync();
        expect(
          one,
          isNot(other),
          reason: 'the addresses differ between runs, and are not normalised',
        );
        for (int line = 0; line < one.length; line++) {
          expect(
            shapeOf(jsonDecode(one[line])),
            shapeOf(jsonDecode(other[line])),
          );
        }
      },
    );
  });

  group('the command', () {
    test('refuses a parent built before it held the engine\'s command line, naming it, and '
        'records nothing', () async {
      final Directory fixtures = scratchFixtures();
      final String before = filesOf(fixtures);
      final Directory built = Directory.systemTemp.createTempSync(
        'built-parent-',
      );
      addTearDown(() => built.deleteSync(recursive: true));
      Directory(p.join(built.path, builtParentModels)).createSync();
      File(p.join(built.path, builtParentModels, 'api-surface.json'))
          .writeAsStringSync('{"pin": "feedface"}');
      final ProcessResult result = await Process.run('dart', <String>[
        'run',
        'tool/record_sessions.dart',
        built.path,
        fixtures.path,
      ]);
      expect(result.exitCode, 1);
      expect(
        result.stderr,
        startsWith(
          "tool/record_sessions.dart: the built parent in ${built.path} holds no engine's command line "
          '($builtParentCommandLine): it was built before the command made one, and the command adds it '
          'to a parent built before: $parentBuildCommand ',
        ),
      );
      expect(filesOf(fixtures), before);
    });

    test('takes the built parent and the folder, and nothing else', () async {
      final ProcessResult result = await Process.run('dart', <String>[
        'run',
        'tool/record_sessions.dart',
      ]);
      expect(result.exitCode, 64);
      expect(
        result.stderr,
        'usage: dart run tool/record_sessions.dart <built parent> <folder of the fixtures>\n',
      );
    });
  });
}
