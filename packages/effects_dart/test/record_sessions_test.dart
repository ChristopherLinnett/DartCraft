// What makes the recordings again when a move of the pin changes the engine: the sessions and the
// recipes of the single replies are sent to the engine's command line, replies are held to what a
// recording is, and the fixtures are written only once every session and recipe was answered whole.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../example/integration_test/conformance/corpus_files.dart'
    show containerMarker;
import '../example/integration_test/reply_shapes.dart';
import '../tool/record_sessions.dart';
import 'support/recorded_engine.dart' show fixtures;

/// A stand-in for the engine's command line: it answers each line it is sent with a reply that
/// holds the line's id and, in a result, an address that differs in every run, and it ends when
/// its input does, or within 5 seconds of hearing nothing. A line of the method `refuse`, and a
/// call of a command whose id begins `refuse.`, is refused. A line of the method `where` is answered
/// with the arguments the stand-in was started with, whether the line named [tinyPicture] by its
/// path in the folder the stand-in runs in and held no marker, and that folder's path twice: in a
/// string of the reply, and in a string of the JSON text one of its strings holds. A line of the
/// method `name` is answered with the folder's own name alone. It never starts the real command
/// line.
const String standInEngine = r'''#!/bin/bash
count=0
while IFS= read -r -t 5 line; do
  count=$((count + 1))
  id=$(printf '%s' "$line" | sed -E 's/^\{"jsonrpc":"2.0","id":("[^"]*"|[0-9]+),.*/\1/')
  if [[ "$line" == *'"method":"fail"'* ]]; then
    printf '{"error":{"message":"refused"},"id":%s,"jsonrpc":"2.0"}\n' "$id"
  elif [[ "$line" == *'"method":"refuse"'* || "$line" == *'"id":"refuse.'* ]]; then
    printf '{"id":%s,"jsonrpc":"2.0","result":{"isError":true}}\n' "$id"
  elif [ "${line:0:1}" = '[' ]; then
    answers=''
    for each in $(printf '%s' "$line" | grep -o '"id":[0-9]*' | sed 's/"id"://'); do
      answers="$answers${answers:+,}{\"id\":$each,\"jsonrpc\":\"2.0\",\"result\":{\"address\":\"s$RANDOM$RANDOM\"}}"
    done
    printf '[%s]\n' "$answers"
  elif [[ "$line" == *'"method":"folder"'* ]]; then
    printf '{"id":%s,"jsonrpc":"2.0","result":{"folder":"%s"}}\n' "$id" "$(ls -ln *.png | awk '{printf "%s %s, ", $9, $5}')"
  elif [[ "$line" == *'"method":"where"'* ]]; then
    here=$(pwd -P)
    [[ "$line" == *"\"$here/tiny.png\""* && "$line" != *'<container>'* ]] && named=true || named=false
    printf '{"id":%s,"jsonrpc":"2.0","result":{"arguments":"%s","named":%s,"here":"%s","text":"{\\"path\\":\\"%s/tiny.png\\"}"}}\n' "$id" "$*" "$named" "$here" "$here"
  elif [[ "$line" == *'"method":"name"'* ]]; then
    printf '{"id":%s,"jsonrpc":"2.0","result":{"name":"%s"}}\n' "$id" "$(basename "$(pwd -P)")"
  else
    printf '{"id":%s,"jsonrpc":"2.0","result":{"address":"s%s%s"}}\n' "$id" "$RANDOM" "$RANDOM"
  fi
done
''';

/// The recipe the scratch fixtures hold: a mark, a call, a batch of two, a mark and a look at the
/// folder the engine runs in.
final List<String> scratchRecipe = <String>[
  mark('setup: a'),
  call(2),
  '[${call(3)},${call(4)}]',
  mark('case: b'),
  '{"jsonrpc":"2.0","id":6,"method":"folder"}',
];

/// The lines of [scratchRecipe] whose answers the scratch fixtures keep, with the file of each.
const Map<int, String> scratchSingles = <int, String>{
  2: 'scene.call.json',
  3: 'scene.batch.json',
  5: 'scene.folder.json',
};

/// A copy of the fixtures' index and the session files of its first [sessions] sessions, in a
/// scratch folder, so what a recording writes is the scratch folder's alone. The index lists one
/// recipe of its own, [scratchRecipe], with the single replies [scratchSingles] keeps of it.
Directory scratchFixtures({int sessions = 2}) {
  final Directory scratch = Directory.systemTemp.createTempSync(
    'record-fixtures-',
  );
  addTearDown(() => scratch.deleteSync(recursive: true));
  final Map<String, Object?> index =
      jsonDecode(File('$fixtures/$recordingIndex').readAsStringSync())!
          as Map<String, Object?>;
  final List<Object?> kept = (index['sessions']! as List<Object?>)
      .take(sessions)
      .toList();
  index['sessions'] = kept;
  // The stand-in refuses no line of a session, which the index lists refusals of.
  for (final Object? session in kept) {
    (session! as Map<String, Object?>)
      ..remove(refusedKey)
      ..remove(refusalsKey);
  }
  for (final Object? session in kept) {
    for (final String part in <String>['steps', 'replies']) {
      final String name =
          ((session! as Map<String, Object?>)[part]!
                  as Map<String, Object?>)['file']!
              as String;
      File('$fixtures/$name').copySync(p.join(scratch.path, name));
    }
  }
  final File steps = File(p.join(scratch.path, 'scene.steps.jsonl'))
    ..writeAsStringSync('${scratchRecipe.join('\n')}\n');
  index['recipes'] = <Object?>[
    <String, Object?>{
      'name': 'scene',
      'about': 'a scene',
      'steps': entryOf(steps),
      'pictures': <String>['photo.png'],
    },
  ];
  // A single reply no run has written yet stands in the folder empty, and its entry gives the
  // numbers of the empty file: a file and its entry disagree in this folder alone when something
  // changed one of them, which is the state a named run refuses a folder for.
  final List<Object?> singles = <Object?>[];
  for (final MapEntry<int, String> single in scratchSingles.entries) {
    final File reply = File(p.join(scratch.path, single.value))..createSync();
    final List<Object?> numbers = numbersOf(reply);
    singles.add(<String, Object?>{
      'file': single.value,
      'recipe': 'scene',
      'line': single.key,
      'bytes': numbers[0],
      'crc32': numbers[1],
      'sha256': numbers[2],
    });
  }
  index['replies'] = singles;
  File(p.join(scratch.path, recordingIndex))
      .writeAsStringSync(indexText(index));
  return scratch;
}

/// A session of its own the scratch [fixtures] list last, named `own`, whose lines are [steps] and
/// whose index entry lists [refused] as refused, its replies not recorded yet.
void addSession(
  Directory fixtures,
  List<String> steps, {
  List<int> refused = const <int>[],
}) {
  final File sent = File(p.join(fixtures.path, 'own.steps.jsonl'))
    ..writeAsStringSync('${steps.join('\n')}\n');
  final File answered = File(p.join(fixtures.path, 'own.replies.jsonl'))
    ..createSync();
  final Map<String, Object?> index = readIndex(fixtures);
  (index['sessions']! as List<Object?>).add(<String, Object?>{
    'name': 'own',
    'steps': entryOf(sent),
    'replies': entryOf(answered),
    refusedKey: refused,
  });
  File(p.join(fixtures.path, recordingIndex))
      .writeAsStringSync(indexText(index));
}

/// A line of a session that runs [command] with [params], numbered [id].
String commandLine(int id, String command, [String params = '{}']) =>
    '{"jsonrpc":"2.0","id":$id,"method":"tools/call","params":{"name":"command_run",'
    '"arguments":{"id":"$command","params":$params}}}';

/// The lines of the session [addSession] makes in the tests of its refusals: a mark, a read, a
/// command that names a file of the folder it runs in, a command the engine refuses, a mark, the
/// jobs' read and another command it refuses.
final List<String> ownSession = <String>[
  mark('setup: own'),
  call(2),
  commandLine(3, 'comp.new', '{"name":"A","path":"<container>/tiny.png"}'),
  commandLine(4, 'refuse.NotFound', '{"layer":9}'),
  mark('case: own'),
  commandLine(6, 'jobs.list'),
  commandLine(7, 'refuse.CommandFailed'),
];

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

/// A stand-in for the parent's host command line of the SDKs' answers: started with [answersFlag]
/// in a folder that holds [tinyPicture], or it says what it lacks and ends, it answers each call it
/// is sent on a line of its own, and it ends when its input does, or within 5 seconds of hearing
/// nothing. A call of a command whose id begins `refuse.` is refused, in the kind the id names after
/// it and a sentence that names the folder it runs in; every other call is answered with a reply.
/// It never starts the real program.
const String standInAnswers = r'''#!/bin/bash
[ "$*" = "--answers" ] || { echo "not asked for answers: $*" >&2; exit 3; }
[ -f tiny.png ] || { echo "no tiny.png in $(pwd -P)" >&2; exit 4; }
while IFS= read -r -t 5 line; do
  if [[ "$line" =~ \"command\":\"refuse\.([A-Za-z]+)\" ]]; then
    printf '{"refused":{"kind":"%s","message":"cannot read %s/gone.png"}}\n' "${BASH_REMATCH[1]}" "$(pwd -P)"
  else
    printf '{"comp":1}\n'
  fi
done
''';

/// The stand-in of the parent's host command line as a file, or the one [script] says as one.
File answersFile([String script = standInAnswers]) {
  final Directory scratch = Directory.systemTemp.createTempSync(
    'stand-in-answers-',
  );
  addTearDown(() => scratch.deleteSync(recursive: true));
  final File file = File(
    p.join(scratch.path, 'craftbridge-effects-conformance'),
  )..writeAsStringSync(script);
  Process.runSync('chmod', <String>['+x', file.path]);
  return file;
}

/// An engine that has its first line and never answers it. It says so, and then runs on until the
/// test lets go of it, or for some 20 seconds where nobody does, so what the recorder hears of it
/// is decided neither by how late the machine starts it nor by an end of its own.
final class UnansweringEngine {
  /// An engine that ends its answers once it has the line, where [endsAnswers], and leaves them
  /// open where not.
  UnansweringEngine({required bool endsAnswers})
    : program = engineFile(
        '#!/bin/bash\n'
        'trap \'echo $asked > "\$0.ended"; exit 3\' TERM\n'
        'read -r line\n'
        '${endsAnswers ? 'exec 1>&-\n' : ''}'
        'echo "\$line" > "\$0.held"\n'
        'n=0\n'
        'while [ -e "\$0.held" ] && [ "\$n" -lt 200 ]; do\n'
        '  n=\$((n + 1))\n'
        '  sleep 0.1\n'
        'done\n'
        'echo by itself > "\$0.ended"\n',
      ) {
    addTearDown(_letGo);
  }

  /// What [end] answers of an engine that was asked to end while it ran.
  static const String asked = 'asked to end';

  /// The engine, as the recorder is handed it.
  final File program;

  /// The file it writes once it has its line, and runs on for as long as it is there.
  File get _held => File('${program.path}.held');

  /// Completes once it runs and has its line.
  late final Future<void> hasItsLine = said(_held);

  /// Lets go of it and answers how it ended: [asked], or by itself.
  Future<String> end() {
    _letGo();
    return said(File('${program.path}.ended'));
  }

  void _letGo() {
    if (_held.existsSync()) {
      _held.deleteSync();
    }
  }
}

/// The line a stand-in writes into [file], once it has written it. It is waited for as long as the
/// stand-in takes: only the end of the test, which removes the folder the file lies in, cuts the
/// wait short.
Future<String> said(File file) async {
  while (file.parent.existsSync()) {
    final String text = file.existsSync() ? file.readAsStringSync() : '';
    if (text.endsWith('\n')) {
      return text.trimRight();
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  return 'nothing before the test ended';
}

/// Runs [body] with its time in the test's hands: every limit it sets on a wait is up once [passed]
/// completes, and not before, however long or short the limit is. A timer of no time is no limit but
/// a later turn, as the start of a program takes one, and is left as it is.
Future<T> timeIsUpOnce<T>(Future<void> passed, Future<T> Function() body) =>
    runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        createTimer:
            (
              Zone _,
              ZoneDelegate parent,
              Zone zone,
              Duration time,
              void Function() due,
            ) => time == Duration.zero
            ? parent.createTimer(zone, time, due)
            : _TimerOnce(passed, due),
      ),
    );

/// A timer that is due once a future completes, and never by the clock.
final class _TimerOnce implements Timer {
  _TimerOnce(Future<void> passed, void Function() due) {
    unawaited(
      passed.then((_) {
        if (isActive) {
          isActive = false;
          due();
        }
      }),
    );
  }

  @override
  bool isActive = true;

  @override
  int get tick => isActive ? 0 : 1;

  @override
  void cancel() => isActive = false;
}

/// The command [record_sessions.dart] is handed a move of the pin: the folder of a built parent
/// that holds [script] as the engine's command line, the stand-in of the host command line of the
/// SDKs' answers unless [answers] is false, and names [engine] as its engine, which is what the
/// command reads the commit it records at from.
Directory builtParent(String script, String engine, {bool answers = true}) {
  final Directory built = Directory.systemTemp.createTempSync('built-parent-');
  addTearDown(() => built.deleteSync(recursive: true));
  final File command = File(p.join(built.path, builtParentCommandLine))
    ..createSync(recursive: true)
    ..writeAsStringSync(script);
  Process.runSync('chmod', <String>['+x', command.path]);
  if (answers) {
    final File host = File(p.join(built.path, builtParentAnswers))
      ..createSync(recursive: true)
      ..writeAsStringSync(standInAnswers);
    Process.runSync('chmod', <String>['+x', host.path]);
  }
  File(p.join(built.path, builtParentModels, 'api-surface.json'))
    ..createSync(recursive: true)
    ..writeAsStringSync('{"pin": "$engine"}');
  return built;
}

/// The stand-in engine as a script that says, in the file [ran], that it was started at all.
String engineThatSaysItRan(File ran) =>
    '#!/bin/bash\nprintf ran >> "${ran.path}"\n$standInEngine';

/// A wait that waits for nothing, for a replay that is not about waiting.
Future<void> noPause() async {}

/// A wait the test hands in: it waits for nothing and counts how often it was asked to wait.
final class CountedPause {
  /// How many waits were asked for.
  int count = 0;

  /// A wait that returns at once.
  Future<void> call() async => count++;
}

/// A line the stand-in refuses, as the engine refuses a message it cannot take.
const String refusedLine = '{"jsonrpc":"2.0","id":4,"method":"fail"}';

/// The failure of a recording whose line [where] is [refusedLine].
Matcher refusedIn(String where) => isA<RecordingFailure>().having(
  (RecordingFailure failure) => failure.message,
  'message',
  '$where: the engine refused the line: '
      '{"error":{"message":"refused"},"id":4,"jsonrpc":"2.0"}',
);

/// The first entry [index] lists under [list].
Map<String, Object?> entryIn(Map<String, Object?> index, String list) =>
    (index[list]! as List<Object?>).first! as Map<String, Object?>;

String call(int id) =>
    '{"jsonrpc":"2.0","id":$id,"method":"tools/call","params":{"name":"get_state","arguments":{}}}';

String mark(String name) => '{"jsonrpc":"2.0","id":"$name","method":"ping"}';

Map<String, Object?> readIndex(Directory folder) =>
    jsonDecode(File(p.join(folder.path, recordingIndex)).readAsStringSync())!
        as Map<String, Object?>;

/// Every file of [folder] by its name, each as the bytes it holds: a run that was to leave a file
/// out is told by the file, and not by the count of the bytes all together.
Map<String, String> filesIn(Directory folder) => <String, String>{
  for (final FileSystemEntity file
      in folder.listSync()..sort(
        (FileSystemEntity a, FileSystemEntity b) => a.path.compareTo(b.path),
      ))
    if (file is File)
      p.basename(file.path): base64.encode(file.readAsBytesSync()),
};

/// Every file of [folder] as one string, for a test that holds the whole folder to what it was.
String filesOf(Directory folder) =>
    filesIn(folder).entries
        .map((MapEntry<String, String> file) => '${file.key}: ${file.value}')
        .join('\n');

/// The name of the file the entry of a session keeps its replies in, as the index writes it.
String repliesFileOf(Map<String, Object?> entry) =>
    (entry['replies']! as Map<String, Object?>)['file']! as String;

/// The name of the file the entry of a session or of a recipe keeps its lines in, as the index
/// writes it.
String stepsFileOf(Map<String, Object?> entry) =>
    (entry['steps']! as Map<String, Object?>)['file']! as String;

/// The entry [index] lists under [list] of the [kind] it is named [name].
Map<String, Object?> entryNamed(
  Map<String, Object?> index,
  String list,
  String name,
) => (index[list]! as List<Object?>).cast<Map<String, Object?>>().firstWhere(
  (Map<String, Object?> entry) => entry['name'] == name,
);

/// [file]'s numbers, as the recorder reads them, without the name of the file beside them: what an
/// entry of the index holds of a single reply is these three and nothing else.
List<Object?> numbersOf(File file) {
  final Map<String, Object?> numbers = entryOf(file);
  return <Object?>[numbers['bytes'], numbers['crc32'], numbers['sha256']];
}

void main() {
  group('the index', () {
    test('is written as the file holds it, so a recording changes only what it records', () {
      final String text = File('$fixtures/$recordingIndex').readAsStringSync();
      expect(indexText(jsonDecode(text)! as Map<String, Object?>), text);
    });

    test('lists every session and recipe file, and every single reply, by the numbers entryOf reads of it', () {
      final Map<String, Object?> index = readIndex(Directory(fixtures));
      for (final (String list, List<String> parts) in <(String, List<String>)>[
        ('sessions', <String>['steps', 'replies']),
        ('recipes', <String>['steps']),
      ]) {
        for (final Object? listed in index[list]! as List<Object?>) {
          for (final String part in parts) {
            final Map<String, Object?> entry =
                (listed! as Map<String, Object?>)[part]!
                    as Map<String, Object?>;
            expect(
              entryOf(File('$fixtures/${entry['file']}')),
              entry,
              reason: '${entry['file']}',
            );
          }
        }
      }
      for (final Object? listed in index['replies']! as List<Object?>) {
        final Map<String, Object?> entry = listed! as Map<String, Object?>;
        final Map<String, Object?> numbers = entryOf(
          File('$fixtures/${entry['file']}'),
        );
        for (final String key in <String>['bytes', 'crc32', 'sha256']) {
          expect(entry[key], numbers[key], reason: '${entry['file']} $key');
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
        pause: noPause,
      );
      checkReplies('stand-in', steps, replies);
      expect(replies, hasLength(3));
      expect(jsonDecode(replies[0]), containsPair('id', 'case: a'));
      expect(jsonDecode(replies[2]), containsPair('id', 3));
    });

    test('runs the engine with the folder it runs in as the one folder it reads and writes, '
        'sends a line with that folder\'s path where the line names the folder, and writes the '
        'folder back as the marker where a reply names it', () async {
      final List<String> replies = await replay(engineFile(), <String>[
        '{"jsonrpc":"2.0","id":1,"method":"where","params":{"path":"$containerMarker/$tinyPicture",'
            '"paths":["$containerMarker/a.png","$containerMarker/b.png"]}}',
      ], pause: noPause);
      expect(jsonDecode(replies.single), <String, Object?>{
        'id': 1,
        'jsonrpc': '2.0',
        'result': <String, Object?>{
          'arguments':
              'mcp --empty --automation-read-root . --automation-write-root .',
          'named': true,
          'here': containerMarker,
          'text': '{"path":"$containerMarker/$tinyPicture"}',
        },
      });
    });

    test('fails by the line where a reply names the folder in a way it does not write '
        'back', () async {
      await expectLater(
        replay(engineFile(), <String>[
          '{"jsonrpc":"2.0","id":1,"method":"name"}',
        ], pause: noPause),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            allOf(
              startsWith('line 1: the engine named the folder it ran in, '),
              contains(
                'in a way the recorder does not write back as $containerMarker: ',
              ),
            ),
          ),
        ),
      );
    });

    test('writes the folder back at every level of JSON a reply names it in, whatever its path '
        'holds, and leaves the rest of the reply as it was', () {
      // A space, a quote and a backslash: each level of JSON escapes the last two once more.
      const String folder = '/scratch/a "b" \\c/record-x';
      String reply(String named) => jsonEncode(<String, Object?>{
        'id': 1,
        'result': <String, Object?>{
          'path': '$named/one.png',
          'text': jsonEncode(<String, Object?>{
            'path': '$named/two.png',
            'inner': jsonEncode(<String, Object?>{'folder': named}),
            'seconds': 0.25,
          }),
        },
      });
      expect(markedFolder(reply(folder), folder), reply(containerMarker));
    });

    test('waits once after the answer to a mark, and after no other, whatever '
        'the machine\'s load', () async {
      for (final (List<String> steps, int waits) in <(List<String>, int)>[
        (<String>[call(1), call(2), call(3), call(4)], 0),
        (<String>[call(1), '[${call(2)},${call(3)}]', call(4)], 0),
        (<String>[mark('case: a'), call(2), call(3)], 1),
        (<String>[call(1), mark('case: a'), call(3), mark('case: b')], 2),
        (<String>[mark('case: a'), mark('case: b'), call(3), call(4)], 2),
      ]) {
        final CountedPause pause = CountedPause();
        await replay(engineFile(), steps, pause: pause.call);
        expect(pause.count, waits, reason: steps.join(' '));
      }
    });

    test(
      'waits between the answer to a mark and the next line it sends',
      () async {
        // The engine's loop with a look at the folder, so that a wait that the replay makes after the
        // next line is sent is told from one it makes before.
        final Directory seen = Directory.systemTemp.createTempSync('seen-');
        addTearDown(() => seen.deleteSync(recursive: true));
        final File engine = engineFile(
          standInEngine.replaceFirst(
            '  count=\$((count + 1))\n',
            '  count=\$((count + 1))\n  touch "${seen.path}/\$count"\n',
          ),
        );
        final List<int> sentWhenWaiting = <int>[];
        await replay(
          engine,
          <String>[mark('case: a'), call(2)],
          pause: () async {
            sentWhenWaiting.add(seen.listSync().length);
          },
        );
        expect(sentWhenWaiting, <int>[1]);
      },
    );

    test('fails, naming how far it got, when the engine ends before it was sent every line', () async {
      // The stand-in's loop, but for an exit once it has answered one line.
      final File engine = engineFile(
        standInEngine.replaceFirst(
          '  count=\$((count + 1))\n',
          '  count=\$((count + 1))\n  if [ "\$count" -gt 1 ]; then exit 0; fi\n',
        ),
      );
      await expectLater(
        () =>
            replay(engine, <String>[call(1), call(2), call(3)], pause: noPause),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            'the engine ended after 1 of 3 lines',
          ),
        ),
      );
    });

    test('says what the engine complained of when it ends early, though a program it started says it after the engine\'s end', () async {
      final File engine = engineFile(
        '#!/bin/sh\nread -r line\nexec 1>&-\n(sleep 0.3; echo "no room" >&2) &\n',
      );
      await expectLater(
        () => replay(engine, <String>[call(1), call(2)], pause: noPause),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            'the engine ended after 0 of 2 lines: no room',
          ),
        ),
      );
    });

    test('ends, through its own handle, an engine whose answers ended and that did not', () async {
      final UnansweringEngine engine = UnansweringEngine(endsAnswers: true);
      // The recorder waits for the end of the answers as long as it does for an answer, however
      // late the engine starts, and has no patience left with one that runs on after it.
      await expectLater(
        () => replay(
          engine.program,
          <String>[call(1), call(2)],
          pause: noPause,
          endWait: Duration.zero,
        ),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            'the engine ended after 0 of 2 lines',
          ),
        ),
      );
      expect(await engine.end(), UnansweringEngine.asked);
    });

    test('fails, naming the line, when the engine says nothing in the time it is given, and ends '
        'it through its own handle', () async {
      final UnansweringEngine engine = UnansweringEngine(endsAnswers: false);
      await expectLater(
        () => timeIsUpOnce(
          engine.hasItsLine,
          () => replay(engine.program, <String>[call(1)]),
        ),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            'the engine gave no answer in ${engineWait.inSeconds} s to line 1: ${call(1)}',
          ),
        ),
      );
      expect(await engine.end(), UnansweringEngine.asked);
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

    test(
      'accepts a batch of messages answered by a batch of replies, each with '
      'its message\'s id',
      () {
        checkReplies(
          's',
          <String>['[${call(2)},${call(3)}]'],
          <String>['[{"id":2,"result":{}},{"id":3,"result":{}}]'],
        );
      },
    );

    test('refuses a call the engine refused, alone or in a batch, but on the '
        'lines it is told of', () {
      const String refusal =
          '{"id":2,"jsonrpc":"2.0","result":{"content":[],"isError":true}}';
      for (final (String step, String reply) in <(String, String)>[
        (call(2), refusal),
        ('[${call(1)},${call(2)}]', '[{"id":1,"result":{}},$refusal]'),
        ('[${call(2)},${call(3)}]', '[$refusal,{"id":3,"result":{}}]'),
      ]) {
        final List<String> steps = <String>[mark('case: a'), step];
        final List<String> replies = <String>[
          '{"id":"case: a","result":{}}',
          reply,
        ];
        // A line that is not told of is refused and fails; one that is told of and not refused
        // fails as well, whichever line comes first.
        for (final (List<int> told, String message) in <(List<int>, String)>[
          (<int>[], 's, line 2: the engine refused the line: $reply'),
          (
            <int>[1],
            's, line 1: the index lists the line as refused, and the '
                'engine took it: {"id":"case: a","result":{}}',
          ),
        ]) {
          expect(
            () => checkReplies('s', steps, replies, refused: told),
            throwsA(
              isA<RecordingFailure>().having(
                (RecordingFailure failure) => failure.message,
                'message',
                message,
              ),
            ),
          );
        }
        checkReplies('s', steps, replies, refused: <int>[2]);
      }
      // A message the engine could not take is no refusal of a call, whatever it is told of.
      expect(
        () => checkReplies(
          's',
          <String>[call(2)],
          <String>['{"error":{},"id":2}'],
          refused: <int>[1],
        ),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            's, line 1: the engine refused the line: {"error":{},"id":2}',
          ),
        ),
      );
    });

    for (final (String name, String reply, String message)
        in <(String, String, String)>[
          (
            'a batch answered by one reply',
            '{"id":2,"result":{}}',
            's, line 1: the reply does not answer the line',
          ),
          (
            'a batch answered by too few replies',
            '[{"id":2,"result":{}}]',
            's, line 1: the reply does not answer the line',
          ),
          (
            'a batch answered in another order',
            '[{"id":3,"result":{}},{"id":2,"result":{}}]',
            's, line 1: the reply does not answer the line',
          ),
          (
            'a batch with a reply that is an error',
            '[{"id":2,"result":{}},{"error":{},"id":3}]',
            's, line 1: the engine refused the line: '
                '[{"id":2,"result":{}},{"error":{},"id":3}]',
          ),
        ]) {
      test('refuses $name', () {
        expect(
          () => checkReplies(
            's',
            <String>['[${call(2)},${call(3)}]'],
            <String>[reply],
          ),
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
    test('writes each session\'s replies, each single reply, the numbers of them and the '
        'engine commit into the index, and changes no recipe', () async {
      final Directory fixtures = scratchFixtures();
      final String before = filesOf(fixtures);
      final Map<String, Object?> indexBefore = readIndex(fixtures);
      final Map<String, String> stepsBefore = <String, String>{
        for (final FileSystemEntity file in fixtures.listSync())
          if (file.path.endsWith('.steps.jsonl'))
            file.path: (file as File).readAsStringSync(),
      };
      await record(
        engineFile(),
        fixtures,
        'abc123',
        answers: answersFile(),
        pause: noPause,
      );
      final Map<String, Object?> index = readIndex(fixtures);
      expect(index[recordingEngineKey], 'abc123');
      // Every note and every recipe stay as they were: only the engine, the numbers of each
      // session's replies and the single replies are the recording's to write.
      expect(<String>{...index.keys}, <String>{...indexBefore.keys});
      for (final String key in index.keys) {
        if (key == recordingEngineKey ||
            key == 'sessions' ||
            key == 'replies') {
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
      final List<Object?> singles = index['replies']! as List<Object?>;
      expect(singles, hasLength(scratchSingles.length));
      for (final Object? listed in singles) {
        final Map<String, Object?> single = listed! as Map<String, Object?>;
        final File file = File(p.join(fixtures.path, '${single['file']}'));
        final Map<String, Object?> numbers = entryOf(file);
        expect(single, <String, Object?>{
          'file': single['file'],
          'recipe': 'scene',
          'line': single['line'],
          'bytes': numbers['bytes'],
          'crc32': numbers['crc32'],
          'sha256': numbers['sha256'],
        });
        expect(
          file.readAsStringSync(),
          isNot(endsWith('\n')),
          reason: 'a single reply is the line the engine wrote, with no end of line',
        );
      }
      expect(filesOf(fixtures), isNot(before));
    });

    test('keeps as a single reply the line of the answers to a recipe that the index names, '
        'a batch\'s whole, and makes the pictures a recipe lists', () async {
      final Directory fixtures = scratchFixtures(sessions: 1);
      await record(
        engineFile(),
        fixtures,
        'abc123',
        answers: answersFile(),
        pause: noPause,
      );
      Object? kept(String file) =>
          jsonDecode(File(p.join(fixtures.path, file)).readAsStringSync());
      expect(kept('scene.call.json'), containsPair('id', 2));
      expect(kept('scene.batch.json'), isA<List<Object?>>());
      expect(
        (kept('scene.batch.json')! as List<Object?>).map(
          (Object? reply) => (reply! as Map<String, Object?>)['id'],
        ),
        <int>[3, 4],
      );
      expect(
        kept('scene.folder.json'),
        containsPair(
          'result',
          containsPair('folder', 'photo.png 134217728, tiny.png 134217728, '),
        ),
        reason:
            'the folder the engine runs in holds the picture of the session and the recipe\'s, each '
            'as long as the engine takes a while to read',
      );
    });

    test('takes a refusal of a call on the lines the index lists, and on no other', () async {
      final Directory fixtures = scratchFixtures(sessions: 1);
      File(p.join(fixtures.path, 'scene.steps.jsonl')).writeAsStringSync(
        '${<String>[scratchRecipe.first, '{"jsonrpc":"2.0","id":2,"method":"refuse"}', ...scratchRecipe.skip(2)].join('\n')}\n',
      );
      const String refusal =
          '{"id":2,"jsonrpc":"2.0","result":{"isError":true}}';
      Future<void> recordWith(List<int> refused) {
        final Map<String, Object?> index = readIndex(fixtures);
        entryIn(index, 'recipes')[refusedKey] = refused;
        File(p.join(fixtures.path, recordingIndex))
            .writeAsStringSync(indexText(index));
        return record(
          engineFile(),
          fixtures,
          'abc123',
          answers: answersFile(),
          pause: noPause,
        );
      }

      await expectLater(
        () => recordWith(<int>[3]),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            'scene, line 2: the engine refused the line: $refusal',
          ),
        ),
      );
      await recordWith(<int>[2]);
      expect(
        File(p.join(fixtures.path, 'scene.call.json')).readAsStringSync(),
        refusal,
      );
    });

    test('fails, naming the line, when the index lists as refused a line that the engine took, '
        'alone or in a batch', () async {
      for (final int line in <int>[2, 3]) {
        final Directory fixtures = scratchFixtures(sessions: 1);
        final Map<String, Object?> index = readIndex(fixtures);
        entryIn(index, 'recipes')[refusedKey] = <int>[line];
        File(p.join(fixtures.path, recordingIndex))
            .writeAsStringSync(indexText(index));
        await expectLater(
          () => record(
            engineFile(),
            fixtures,
            'abc123',
            answers: answersFile(),
            pause: noPause,
          ),
          throwsA(
            isA<RecordingFailure>().having(
              (RecordingFailure failure) => failure.message,
              'message',
              startsWith(
                'scene, line $line: the index lists the line as refused, '
                'and the engine took it: ',
              ),
            ),
          ),
          reason: 'line $line',
        );
      }
    });

    test('writes, for each line a session lists as refused, the kind and the sentence the '
        'parent\'s host command line refuses it with, the folder it ran in written back, and no '
        'refusal for a session that lists none', () async {
      final Directory fixtures = scratchFixtures(sessions: 1);
      addSession(fixtures, ownSession, refused: <int>[4, 7]);
      await record(
        engineFile(),
        fixtures,
        'abc123',
        answers: answersFile(),
        pause: noPause,
      );
      final Map<String, Object?> index = readIndex(fixtures);
      expect(entryNamed(index, 'sessions', 'own')[refusalsKey], <Object?>[
        <String, Object?>{
          'line': 4,
          'refused': <String, Object?>{
            'kind': 'NotFound',
            'message': 'cannot read <container>/gone.png',
          },
        },
        <String, Object?>{
          'line': 7,
          'refused': <String, Object?>{
            'kind': 'CommandFailed',
            'message': 'cannot read <container>/gone.png',
          },
        },
      ]);
      expect(
        entryNamed(index, 'sessions', 'ct.timeline').containsKey(refusalsKey),
        isFalse,
      );
    });

    test('sends the parent\'s host command line each line of a session that runs a command, the '
        'jobs\' read among them, as an exec sends it, with the folder it runs in written in, and '
        'nothing else', () async {
      final Directory fixtures = scratchFixtures(sessions: 1);
      addSession(fixtures, ownSession, refused: <int>[4, 7]);
      final File heard = File(p.join(fixtures.path, 'heard'));
      await record(
        engineFile(),
        fixtures,
        'abc123',
        answers: answersFile(
          standInAnswers.replaceFirst(
            'while IFS= read -r -t 5 line; do\n',
            'while IFS= read -r -t 5 line; do\n'
                '  printf \'%s\\n\' "\$line" >> "${heard.path}"\n'
                '  printf \'%s\\n\' "\$(pwd -P)" >> "${heard.path}.folder"\n',
          ),
        ),
        pause: noPause,
      );
      final String folder = File('${heard.path}.folder')
          .readAsLinesSync()
          .first;
      expect(heard.readAsLinesSync(), <String>[
        'exec {"command":"comp.new","params":{"name":"A","path":"$folder/tiny.png"}}',
        'exec {"command":"refuse.NotFound","params":{"layer":9}}',
        'exec {"command":"jobs.list","params":{}}',
        'exec {"command":"refuse.CommandFailed","params":{}}',
      ]);
    });

    test('fails, naming the session and the line, when the parent\'s host command line refuses '
        'a line the index does not list, or answers one it lists, and writes nothing', () async {
      // Where the engine's command line refuses a call: the lines the index lists, so that the
      // host command line is what fails the recording.
      const String refusedByTheEngine = '"\$line" == *\'"id":"refuse.\'*';
      for (final (List<int> refused, String engineRefuses, String failure)
          in <(List<int>, String, String)>[
            (
              <int>[4],
              '"\$line" == *\'"id":"refuse.NotFound"\'*',
              'own, line 7: the parent\'s host command line refused the line: '
                  '{"refused":{"kind":"CommandFailed","message":',
            ),
            (
              <int>[3, 4, 7],
              '$refusedByTheEngine || "\$line" == *\'"id":3,\'*',
              'own, line 3: the index lists the line as refused, and the parent\'s host command '
                  'line answered it: {"comp":1}',
            ),
          ]) {
        // The session of its own alone, so the engine's refusals named here meet no other.
        final Directory fixtures = scratchFixtures(sessions: 0);
        addSession(fixtures, ownSession, refused: refused);
        final String before = filesOf(fixtures);
        await expectLater(
          () => record(
            engineFile(
              standInEngine.replaceFirst(refusedByTheEngine, engineRefuses),
            ),
            fixtures,
            'abc123',
            answers: answersFile(),
            pause: noPause,
          ),
          throwsA(
            isA<RecordingFailure>().having(
              (RecordingFailure failure) => failure.message,
              'message',
              startsWith(failure),
            ),
          ),
          reason: '$refused',
        );
        expect(filesOf(fixtures), before, reason: '$refused');
      }
    });

    test('makes a picture a whole PNG at the start of its file', () {
      final File file = File(
        p.join(
          Directory.systemTemp.createTempSync('picture-').path,
          tinyPicture,
        ),
      );
      addTearDown(() => file.parent.deleteSync(recursive: true));
      putPicture(file);
      expect(file.lengthSync(), pictureLength);
      final Uint8List picture = onePicture();
      final RandomAccessFile open = file.openSync();
      addTearDown(open.closeSync);
      expect(open.readSync(picture.length), picture);
      expect(open.readSync(64), everyElement(0));
    });

    for (final (
          String name,
          void Function(Map<String, Object?> index) spoil,
          String message,
        )
        in <(String, void Function(Map<String, Object?>), String)>[
          for (final String list in <String>['sessions', 'recipes', 'replies'])
            (
              'the index has no list of $list',
              (Map<String, Object?> index) => index.remove(list),
              '<folder>/$recordingIndex lists no $list',
            ),
          (
            'the index lists a recipe that is no entry',
            (Map<String, Object?> index) => index['recipes'] = <Object?>['a'],
            '<folder>/$recordingIndex lists no recipes',
          ),
          (
            'a session has no recipe',
            (Map<String, Object?> index) =>
                entryIn(index, 'sessions').remove('steps'),
            'the index lists a session with no name or file',
          ),
          (
            'a session has no file of its replies',
            (Map<String, Object?> index) =>
                entryIn(index, 'sessions').remove('replies'),
            'the index lists a session with no name or files',
          ),
          (
            'a recipe has no name',
            (Map<String, Object?> index) =>
                entryIn(index, 'recipes').remove('name'),
            'the index lists a recipe with no name or file',
          ),
          (
            'a recipe has no file',
            (Map<String, Object?> index) =>
                entryIn(index, 'recipes').remove('steps'),
            'the index lists a recipe with no name or file',
          ),
          (
            'the file of a recipe is not there',
            (Map<String, Object?> index) => entryIn(index, 'recipes')['steps'] =
                <String, Object?>{'file': 'moved.steps.jsonl'},
            '<folder>/moved.steps.jsonl, the recipe of scene, is not there',
          ),
          (
            'the pictures of a recipe are no list',
            (Map<String, Object?> index) =>
                entryIn(index, 'recipes')[picturesKey] = 'photo.png',
            'the index lists pictures of the recipe scene that are no names of files',
          ),
          (
            'a picture of a recipe is no name',
            (Map<String, Object?> index) =>
                entryIn(index, 'recipes')[picturesKey] = <Object?>[7],
            'the index lists pictures of the recipe scene that are no names of files',
          ),
          (
            'the refused lines of a session are no numbers',
            (Map<String, Object?> index) =>
                entryIn(index, 'sessions')[refusedKey] = <Object?>['7'],
            'the index lists refused of the session ct.timeline that are no numbers of lines',
          ),
          (
            'a single reply names no line',
            (Map<String, Object?> index) =>
                entryIn(index, 'replies').remove('line'),
            'the index lists a single reply with no file, recipe or line: '
                '{file: scene.call.json, recipe: scene, bytes: 0, crc32: 0, sha256: '
                'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855}',
          ),
          (
            'a single reply names line 0',
            (Map<String, Object?> index) =>
                entryIn(index, 'replies')['line'] = 0,
            'scene.call.json: line 0 is not one of the 5 of scene',
          ),
          (
            'a single reply names a line the recipe does not have',
            (Map<String, Object?> index) =>
                entryIn(index, 'replies')['line'] = 6,
            'scene.call.json: line 6 is not one of the 5 of scene',
          ),
          (
            'a recipe is listed twice',
            (Map<String, Object?> index) => (index['recipes']! as List<Object?>)
                .add(Map<String, Object?>.from(entryIn(index, 'recipes'))),
            'the index lists a recipe twice: scene',
          ),
          (
            'two sessions keep their replies in one file',
            (Map<String, Object?> index) {
              final List<Object?> sessions =
                  index['sessions']! as List<Object?>;
              (sessions[1]! as Map<String, Object?>)['replies'] =
                  (sessions[0]! as Map<String, Object?>)['replies'];
            },
            'the index lists a file of replies twice: ct.timeline.replies.jsonl',
          ),
          (
            'two single replies are one file',
            (Map<String, Object?> index) {
              final List<Object?> singles = index['replies']! as List<Object?>;
              (singles[1]! as Map<String, Object?>)['file'] =
                  (singles[0]! as Map<String, Object?>)['file'];
            },
            'the index lists a file of replies twice: scene.call.json',
          ),
          (
            'a single reply is the file of a session\'s replies',
            (Map<String, Object?> index) =>
                entryIn(index, 'replies')['file'] = 'ct.timeline.replies.jsonl',
            'the index lists a file of replies twice: ct.timeline.replies.jsonl',
          ),
          (
            'a single reply names no recipe of the index',
            (Map<String, Object?> index) =>
                entryIn(index, 'replies')['recipe'] = 'elsewhere',
            'scene.call.json: no recipe is named elsewhere',
          ),
        ]) {
      test(
        'fails, naming it, before it starts the engine, when $name',
        () async {
          final Directory fixtures = scratchFixtures(sessions: 2);
          final Map<String, Object?> index = readIndex(fixtures);
          spoil(index);
          File(p.join(fixtures.path, recordingIndex))
              .writeAsStringSync(indexText(index));
          final String before = filesOf(fixtures);
          await expectLater(
            () => record(
              File('/nowhere/effectcraft-cli'),
              fixtures,
              'abc123',
              answers: answersFile(),
              pause: noPause,
            ),
            throwsA(
              isA<RecordingFailure>().having(
                (RecordingFailure failure) => failure.message,
                'message',
                message.replaceFirst('<folder>', fixtures.path),
              ),
            ),
          );
          expect(filesOf(fixtures), before);
        },
      );
    }

    test('leaves the fixtures as they were when a recipe fails, though every session was '
        'answered whole', () async {
      final Directory fixtures = scratchFixtures();
      final File recipe = File(p.join(fixtures.path, 'scene.steps.jsonl'));
      recipe.writeAsStringSync(
        '${<String>[...scratchRecipe.take(3), refusedLine, ...scratchRecipe.skip(4)].join('\n')}\n',
      );
      final String before = filesOf(fixtures);
      await expectLater(
        () => record(
          engineFile(),
          fixtures,
          'abc123',
          answers: answersFile(),
          pause: noPause,
        ),
        throwsA(refusedIn('scene, line 4')),
      );
      expect(filesOf(fixtures), before);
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
        '${<String>[...lines.take(2), refusedLine, ...lines.skip(3)].join('\n')}\n',
      );
      final String before = filesOf(fixtures);
      await expectLater(
        () => record(
          engineFile(),
          fixtures,
          'abc123',
          answers: answersFile(),
          pause: noPause,
        ),
        throwsA(refusedIn('ct.inspector, line 3')),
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
        () => record(
          engineFile(),
          fixtures,
          'abc123',
          answers: answersFile(),
          pause: noPause,
        ),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            '${p.join(fixtures.path, recipe)}, the recipe of ct.timeline, is not there',
          ),
        ),
      );
      File(p.join(fixtures.path, recordingIndex)).writeAsStringSync('{');
      await expectLater(
        () => record(
          engineFile(),
          fixtures,
          'abc123',
          answers: answersFile(),
          pause: noPause,
        ),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            '${p.join(fixtures.path, recordingIndex)} is no JSON',
          ),
        ),
      );
      File(p.join(fixtures.path, recordingIndex)).deleteSync();
      await expectLater(
        () => record(
          engineFile(),
          fixtures,
          'abc123',
          answers: answersFile(),
          pause: noPause,
        ),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            startsWith(
              '${p.join(fixtures.path, recordingIndex)} cannot be read: ',
            ),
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
        await record(
          engineFile(),
          first,
          'abc123',
          answers: answersFile(),
          pause: noPause,
        );
        await record(
          engineFile(),
          second,
          'abc123',
          answers: answersFile(),
          pause: noPause,
        );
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
    test('names a session and holds every file and entry it is not named for to the byte, with the '
        'numbers of the entry it records the recorder\'s own', () async {
      final Directory fixtures = scratchFixtures();
      final Map<String, Object?> listed = readIndex(fixtures);
      final String pinned = listed[recordingEngineKey]! as String;
      // The recipe gains a line, as a change that adds cases leaves it, with no number written by
      // hand beside it.
      final Map<String, Object?> entry = entryNamed(
        listed,
        'sessions',
        'ct.timeline',
      );
      final File steps = File(p.join(fixtures.path, stepsFileOf(entry)));
      steps.writeAsStringSync('${steps.readAsStringSync()}${call(9)}\n');
      final Map<String, String> files = filesIn(fixtures);
      await record(
        engineFile(),
        fixtures,
        pinned,
        answers: answersFile(),
        pause: noPause,
        only: <String>{'ct.timeline'},
      );
      // The index and the file of the session's replies are what the run wrote; everything else of
      // the folder, the other session's replies and every single reply among them, is byte for
      // byte as it was.
      final Map<String, String> after = filesIn(fixtures);
      expect(after.keys.toSet(), files.keys.toSet());
      final String recorded = repliesFileOf(entry);
      for (final MapEntry<String, String> file in files.entries) {
        if (file.key == recorded || file.key == recordingIndex) continue;
        expect(after[file.key], file.value, reason: file.key);
      }
      expect(after[recorded], isNot(files[recorded]));
      // Every entry of the index but the one it recorded is as it stood: the other session whole,
      // the recipe it left with its single replies, and the commit of the engine.
      final Map<String, Object?> index = readIndex(fixtures);
      expect(index[recordingEngineKey], pinned);
      expect(index['recipes'], listed['recipes']);
      expect(index['replies'], listed['replies']);
      expect(
        entryNamed(index, 'sessions', 'ct.inspector'),
        entryNamed(listed, 'sessions', 'ct.inspector'),
      );
      // The entry it recorded holds the numbers of both its files: the recipe's lines, bytes,
      // crc32 and sha256 beside the replies', with none of them set by hand.
      final Map<String, Object?> holds = entryNamed(
        index,
        'sessions',
        'ct.timeline',
      );
      expect(holds['steps'], entryOf(steps));
      expect(holds['replies'], entryOf(File(p.join(fixtures.path, recorded))));
    });

    test('names a recipe and records its single replies beside it, and every name given is recorded', () async {
      final Directory fixtures = scratchFixtures();
      final Map<String, Object?> listed = readIndex(fixtures);
      // The recipe of the single replies gains a line, as a change that adds a case leaves it.
      final File steps = File(p.join(fixtures.path, 'scene.steps.jsonl'));
      steps.writeAsStringSync('${steps.readAsStringSync()}${call(7)}\n');
      final Map<String, String> files = filesIn(fixtures);
      await record(
        engineFile(),
        fixtures,
        listed[recordingEngineKey]! as String,
        answers: answersFile(),
        pause: noPause,
        only: <String>{'scene', 'ct.inspector'},
      );
      // Both the names were recorded: the recipe's answers in the single replies, and the session
      // named beside it, while the session nobody named is left as it was.
      final Map<String, String> after = filesIn(fixtures);
      final String replies = repliesFileOf(
        entryNamed(listed, 'sessions', 'ct.inspector'),
      );
      expect(after[replies], isNot(files[replies]));
      for (final MapEntry<String, String> file in files.entries) {
        if (file.key == replies ||
            file.key == recordingIndex ||
            scratchSingles.values.contains(file.key)) {
          continue;
        }
        expect(after[file.key], file.value, reason: file.key);
      }
      final Map<String, Object?> index = readIndex(fixtures);
      // The recipe's entry holds its lines' numbers as the file stands now, and each single reply
      // of its answers holds the numbers of the answer it is.
      expect(entryNamed(index, 'recipes', 'scene')['steps'], entryOf(steps));
      for (final Map<String, Object?> single
          in (index['replies']! as List<Object?>)
              .cast<Map<String, Object?>>()) {
        final String file = single['file']! as String;
        expect(
          <Object?>[single['bytes'], single['crc32'], single['sha256']],
          numbersOf(File(p.join(fixtures.path, file))),
          reason: file,
        );
      }
      // The session named beside the recipe is recorded whole, its own numbers among them.
      final Map<String, Object?> session = entryNamed(
        index,
        'sessions',
        'ct.inspector',
      );
      expect(session['replies'], entryOf(File(p.join(fixtures.path, replies))));
    });

    for (final (List<String> only, String refused) in <(List<String>, String)>[
      (<String>['ct.timline'], 'ct.timline'),
      (<String>['scene', 'scenery'], 'scenery'),
    ]) {
      test('refuses a name that is no session and no recipe, naming it, and sends and writes nothing, '
          'given ${only.join(', ')}', () async {
        final Directory fixtures = scratchFixtures();
        final String before = filesOf(fixtures);
        // No engine is handed in that could be started: a name of its own is refused before the
        // one thing that would answer is asked for anything.
        await expectLater(
          () => record(
            File('/nowhere/effectcraft-cli'),
            fixtures,
            readIndex(fixtures)[recordingEngineKey]! as String,
            answers: answersFile(),
            pause: noPause,
            only: only.toSet(),
          ),
          throwsA(
            isA<RecordingFailure>().having(
              (RecordingFailure failure) => failure.message,
              'message',
              '--only names no session and no recipe of the index: $refused',
            ),
          ),
        );
        expect(filesOf(fixtures), before);
      });
    }

    test('refuses to record some of the recordings at another engine than they stand at, naming the '
        'commit of each', () async {
      final Directory fixtures = scratchFixtures();
      final String before = filesOf(fixtures);
      final String commit = readIndex(fixtures)[recordingEngineKey]! as String;
      await expectLater(
        () => record(
          File('/nowhere/effectcraft-cli'),
          fixtures,
          'abc123',
          answers: answersFile(),
          pause: noPause,
          only: <String>{'ct.timeline'},
        ),
        throwsA(
          isA<RecordingFailure>().having(
            (RecordingFailure failure) => failure.message,
            'message',
            '--only records at the engine the fixtures were made at: the index says $commit '
                'and the built parent gives abc123; a move of the pin records every session '
                'and recipe, which is the run that writes the engine',
          ),
        ),
      );
      expect(filesOf(fixtures), before);
    });
    for (final (String left, String file) in <(String, String)>[
      ('replies file', 'ct.inspector.replies.jsonl'),
      ('steps file', 'ct.inspector.steps.jsonl'),
      ('single reply', 'scene.call.json'),
    ]) {
      test(
        'refuses a named run whose $left it would leave no longer matches the entry beside '
        'it, naming it, and sends and writes nothing',
        () async {
          final Directory fixtures = scratchFixtures();
          // A whole run that wrote its replies and stopped before its index, or anything else that
          // moved a file out from under its entry: a named run would leave this file standing and
          // write an index that goes on vouching for bytes that are not there.
          File(p.join(fixtures.path, file))
              .writeAsStringSync('one line more than the index counts\n');
          final String before = filesOf(fixtures);
          final File ran = File(
            p.join(
              Directory.systemTemp.createTempSync('engine-ran-').path,
              'ran',
            ),
          );
          addTearDown(() => ran.parent.deleteSync(recursive: true));
          await expectLater(
            () => record(
              engineFile(engineThatSaysItRan(ran)),
              fixtures,
              readIndex(fixtures)[recordingEngineKey]! as String,
              answers: answersFile(),
              pause: noPause,
              only: <String>{'ct.timeline'},
            ),
            throwsA(
              isA<RecordingFailure>().having(
                (RecordingFailure failure) => failure.message,
                'message',
                '--only cannot leave a file the index no longer describes: $file; '
                    'a run with no names records them all again',
              ),
            ),
          );
          expect(
            ran.existsSync(),
            isFalse,
            reason: 'the engine was never started',
          );
          expect(filesOf(fixtures), before);
        },
      );
    }

    test('writes the steps numbers of the bytes it sent when a stand-in writes the steps file '
        'over while it answers, and leaves the folder open against its index', () async {
      final Directory fixtures = scratchFixtures();
      final Map<String, Object?> listed = readIndex(fixtures);
      final Map<String, Object?> entry = entryNamed(
        listed,
        'sessions',
        'ct.timeline',
      );
      final File steps = File(p.join(fixtures.path, stepsFileOf(entry)));
      // The bytes the run sends, read before it sends them: the numbers the entry keeps are
      // these, whatever the file holds once the answers have ended.
      final Map<String, Object?> sent = entryOf(steps);
      // A stand-in that writes the session's steps file over, once it is started and before it
      // answers: the same number of lines with the same ids, a space apart, so no check of lines
      // or ids tells, and not one of the bytes is one the run read and sent.
      final Directory beside = Directory.systemTemp.createTempSync(
        'steps-written-over-',
      );
      addTearDown(() => beside.deleteSync(recursive: true));
      final File other = File(p.join(beside.path, 'other.jsonl'))
        ..writeAsStringSync(
          '${steps.readAsLinesSync().map((String line) => line.replaceFirst('{', '{ ')).join('\n')}\n',
        );
      await record(
        engineFile(
          '#!/bin/bash\ncp "${other.path}" "${steps.path}"\n$standInEngine',
        ),
        fixtures,
        listed[recordingEngineKey]! as String,
        answers: answersFile(),
        pause: noPause,
        only: <String>{'ct.timeline'},
      );
      final Map<String, Object?> holds = entryNamed(
        readIndex(fixtures),
        'sessions',
        'ct.timeline',
      );
      // The index describes the steps the engine was sent. The entries used to come from a second
      // reading of the file after the answers, which would describe bytes the engine never saw —
      // and the replies beside them would answer lines nobody sent.
      expect(holds['steps'], sent);
      // The file does differ from its entry now: the folder stands open against its index, and
      // the fixtures' own test, which weighs every file against the entry beside it, says so of
      // a folder left like this — which is the sign that its recordings must be made again.
      expect(entryOf(steps), isNot(sent));
      expect(
        holds['replies'],
        entryOf(File(p.join(fixtures.path, repliesFileOf(entry)))),
      );
    });
  });

  group('the SDKs\' refusals', () {
    test('are asked of each line of a session that runs a command, as an exec sends it, by the '
        'number of the line, and of no mark and no other read', () {
      expect(execCalls(ownSession), <({int line, String text})>[
        (
          line: 3,
          text: 'exec {"command":"comp.new","params":{"name":"A","path":"<container>/tiny.png"}}',
        ),
        (
          line: 4,
          text: 'exec {"command":"refuse.NotFound","params":{"layer":9}}',
        ),
        (line: 6, text: 'exec {"command":"jobs.list","params":{}}'),
        (line: 7, text: 'exec {"command":"refuse.CommandFailed","params":{}}'),
      ]);
    });

    test('refuse, by its line, a session that writes a whole number as a real one, which an '
        'app\'s exec writes whole, and take a real one that is not whole', () {
      for (final String value in <String>[
        '50.0',
        '[1, 2.0]',
        '{"a": {"b": -3.0}}',
      ]) {
        expect(
          () => execCalls(<String>[
            mark('setup: own'),
            commandLine(2, 'prop.set', '{"value":$value}'),
          ]),
          throwsA(
            isA<RecordingFailure>().having(
              (RecordingFailure failure) => failure.message,
              'message',
              startsWith('line 2 holds '),
            ),
          ),
          reason: value,
        );
      }
      expect(
        execCalls(<String>[commandLine(1, 'prop.set', '{"value":[50,2.5]}')]),
        <({int line, String text})>[
          (
            line: 1,
            text: 'exec {"command":"prop.set","params":{"value":[50,2.5]}}',
          ),
        ],
      );
    });

    const List<({int line, String text})> calls = <({int line, String text})>[
      (line: 3, text: 'exec a'),
      (line: 4, text: 'exec b'),
    ];
    const String refusal =
        '{"refused":{"kind":"NotFound","message":"no /run/rec-q7/a.png"}}';

    test(
      'are each listed line\'s kind and sentence, with the folder written back',
      () {
        expect(
          checkRefusals(
            's',
            calls,
            <String>['{"comp":1}', refusal],
            folder: '/run/rec-q7',
            refused: <int>[4],
          ),
          <Object?>[
            <String, Object?>{
              'line': 4,
              'refused': <String, Object?>{
                'kind': 'NotFound',
                'message': 'no <container>/a.png',
              },
            },
          ],
        );
      },
    );

    for (final (
          String what,
          List<String> answered,
          List<int> refused,
          String failure,
        )
        in <(String, List<String>, List<int>, String)>[
          (
            'a refusal of a line the index does not list',
            <String>['{"comp":1}', refusal],
            <int>[],
            "s, line 4: the parent's host command line refused the line: $refusal",
          ),
          (
            'an answer to a line it lists',
            <String>['{"comp":1}', refusal],
            <int>[3, 4],
            "s, line 3: the index lists the line as refused, and the parent's host command line "
                'answered it: {"comp":1}',
          ),
          (
            'a listed line it was not sent',
            <String>['{"comp":1}', refusal],
            <int>[2, 4],
            "s, line 2: the index lists the line as refused, and it runs no command the parent's "
                'host command line is sent',
          ),
          (
            'an answer that is no JSON',
            <String>['{"comp":1}', 'refused'],
            <int>[4],
            "s, line 4: the parent's host command line answered no JSON: refused",
          ),
          (
            'answers that are not one for each call',
            <String>[refusal],
            <int>[4],
            "s: the parent's host command line gave 1 answers to 2 calls",
          ),
          (
            'a refusal that names the folder in a way that is not written back',
            <String>[
              '{"comp":1}',
              '{"refused":{"kind":"NotFound","message":"no rec-q7/a.png"}}',
            ],
            <int>[4],
            'line 4: the engine named the folder it ran in, /run/rec-q7, in a way',
          ),
        ]) {
      test('fail the recording by name for $what', () {
        expect(
          () => checkRefusals(
            's',
            calls,
            answered,
            folder: '/run/rec-q7',
            refused: refused,
          ),
          throwsA(
            isA<RecordingFailure>().having(
              (RecordingFailure failure) => failure.message,
              'message',
              startsWith(failure),
            ),
          ),
        );
      });
    }

    test('are answered by a refusal alone, an object of the refusal and nothing else', () {
      for (final String answer in <String>[
        '{"refused":{"kind":"NotFound","message":"x"},"comp":1}',
        '{"refused":{"kind":"NotFound"}}',
        '{"refused":"NotFound"}',
        '[{"refused":{"kind":"NotFound","message":"x"}}]',
      ]) {
        expect(
          checkRefusals(
            's',
            calls,
            <String>['{"comp":1}', answer],
            folder: '/run/rec-q7',
            refused: const <int>[],
          ),
          isEmpty,
          reason: '$answer is a reply',
        );
      }
    });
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

    test('refuses a parent built before it held the host command line of the SDKs\' answers, '
        'naming it, and records nothing', () async {
      final Directory fixtures = scratchFixtures();
      final String before = filesOf(fixtures);
      final Directory built = builtParent(
        standInEngine,
        readIndex(fixtures)[recordingEngineKey]! as String,
        answers: false,
      );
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
          'tool/record_sessions.dart: the built parent in ${built.path} holds no host command '
          "line of the SDKs' answers ($builtParentAnswers): it was built before the command made "
          'one, and the command adds it to a parent built before: $parentBuildCommand ',
        ),
      );
      expect(filesOf(fixtures), before);
    });

    test('takes the names before the two folders a move hands in, and records those alone', () async {
      final Directory fixtures = scratchFixtures();
      final Map<String, Object?> listed = readIndex(fixtures);
      final Directory built = builtParent(
        standInEngine,
        listed[recordingEngineKey]! as String,
      );
      final Map<String, String> before = filesIn(fixtures);
      final ProcessResult result = await Process.run('dart', <String>[
        'run',
        'tool/record_sessions.dart',
        '--only',
        'scene',
        built.path,
        fixtures.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('recording recipe scene: '));
      expect(result.stdout, isNot(contains('recording session')));
      // The recipe's own answers and the index are written; every other file of the folder, both
      // sessions' replies among them, is byte for byte as it was.
      final Map<String, String> after = filesIn(fixtures);
      for (final MapEntry<String, String> file in before.entries) {
        if (file.key.startsWith('scene.') || file.key == recordingIndex) {
          continue;
        }
        expect(after[file.key], file.value, reason: file.key);
      }
      final Map<String, Object?> index = readIndex(fixtures);
      expect(index[recordingEngineKey], listed[recordingEngineKey]);
      expect(index['sessions'], listed['sessions']);
      // And what it recorded holds the numbers of its files, the recipe's own lines among them.
      expect(
        entryNamed(index, 'recipes', 'scene')['steps'],
        entryOf(File(p.join(fixtures.path, 'scene.steps.jsonl'))),
      );
      for (final Map<String, Object?> single
          in (index['replies']! as List<Object?>)
              .cast<Map<String, Object?>>()) {
        final String file = single['file']! as String;
        expect(
          <Object?>[single['bytes'], single['crc32'], single['sha256']],
          numbersOf(File(p.join(fixtures.path, file))),
          reason: file,
        );
      }
    });

    test(
      'takes a list of names across one comma and records every name of it',
      () async {
        // The command waits by the clock after the answer to a mark, and the recorded session has
        // dozens of marks: their waits alone are half of the half minute a test is given, so the
        // session named here is a short one.
        final Directory fixtures = scratchFixtures(sessions: 1);
        addSession(fixtures, ownSession, refused: <int>[4, 7]);
        final Map<String, Object?> listed = readIndex(fixtures);
        final Directory built = builtParent(
          standInEngine,
          listed[recordingEngineKey]! as String,
        );
        final Map<String, String> before = filesIn(fixtures);
        final ProcessResult result = await Process.run('dart', <String>[
          'run',
          'tool/record_sessions.dart',
          '--only',
          'own,scene',
          built.path,
          fixtures.path,
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(result.stdout, contains('recording session own: '));
        expect(result.stdout, contains('recording recipe scene: '));
        // The one session nobody named is left as it was.
        final String left = repliesFileOf(
          entryNamed(listed, 'sessions', 'ct.timeline'),
        );
        expect(filesIn(fixtures)[left], before[left]);
      },
    );

    test('refuses a name that is no session and no recipe, naming it, with no line of a recipe '
        'sent and no file written', () async {
      final Directory fixtures = scratchFixtures();
      final String before = filesOf(fixtures);
      final File ran = File(
        p.join(Directory.systemTemp.createTempSync('engine-ran-').path, 'ran'),
      );
      addTearDown(() => ran.parent.deleteSync(recursive: true));
      final Directory built = builtParent(
        engineThatSaysItRan(ran),
        readIndex(fixtures)[recordingEngineKey]! as String,
      );
      final ProcessResult result = await Process.run('dart', <String>[
        'run',
        'tool/record_sessions.dart',
        built.path,
        fixtures.path,
        '--only',
        'ct.timline,scene',
      ]);
      expect(result.exitCode, 1);
      expect(
        result.stderr,
        'tool/record_sessions.dart: --only names no session and no recipe of the index: '
        'ct.timline\n',
      );
      expect(ran.existsSync(), isFalse, reason: 'the engine was never started');
      expect(filesOf(fixtures), before);
    });

    for (final List<String> line in <List<String>>[
      <String>['--only'],
      <String>['--only', 'scene', '--only', 'facts'],
      <String>['--only', '', 'parent', 'fixtures'],
      <String>['--only', 'scene,,ct.timeline', 'parent', 'fixtures'],
      <String>['--only', ',scene', 'parent', 'fixtures'],
      <String>['--only', 'scene,', 'parent', 'fixtures'],
      <String>['parent', 'fixtures', 'more'],
      <String>[],
    ]) {
      test('prints how it is taken, and takes nothing of $line', () async {
        final ProcessResult result = await Process.run('dart', <String>[
          'run',
          'tool/record_sessions.dart',
          ...line,
        ]);
        expect(result.exitCode, 64);
        expect(
          result.stderr,
          'usage: dart run tool/record_sessions.dart <built parent> '
          '<folder of the fixtures> [--only <name>[,<name>…]]\n',
        );
      });
    }
  });
}
