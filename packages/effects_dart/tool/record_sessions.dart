// The command of the recordings `tool/gate.yaml` registers: it makes the replies of the eight
// recorded sessions of `test/fixtures` again, and the single replies of its `index.json`, by
// sending each session's and each recipe's lines to the engine's own command line,
// `effectcraft-cli mcp --empty`, the one the built parent holds, and writes the replies with the
// commit of the engine into the fixtures' `index.json`. A single reply is one line of a recipe's
// answers, and a recipe is a session that keeps only those: it makes the scene the reply is read in
// and does not keep the rest of what the engine answered.
//
// The command line reads and writes only absolute paths inside the roots it is given, so it is
// given the folder it runs in as its one read and write root, and a recipe names a file of that
// folder as the parent's conformance corpus does, by `containerMarker` where the folder goes, which
// the sender writes as the folder's path before it sends the line. Where a reply names the folder,
// it is written back as the marker, so a recording reads as its recipe does and holds no path of
// the machine it was made on, wherever that machine keeps its temporary files.
//
//   dart run tool/record_sessions.dart <built parent> <folder of the fixtures>
//       [--only <name>[,<name>…]]
//
// `dart run craft_gate:update` runs it when a move of the pin changes the engine commit, and nothing
// else does: a move that keeps the engine leaves the recordings as they are. Which commit is
// pinned and where its built parent lies are the gate's to know, so this reads the folder it is
// handed, and finds the command line in it through `craft_gate`'s one definition.
//
// `--only` names the sessions and the recipes a run is to record, so that a change that adds cases
// to one session or recipe makes that one again instead of every recording. It records the named
// sessions, the named recipes and every single reply of a named recipe, and leaves every other file
// of the folder and every other entry of `index.json` as it was; a name that is no session and no
// recipe is refused before anything is sent, naming it. A named run starts from a folder that
// stands whole at its index: every file it leaves must match the entry beside it, because a whole
// run that wrote its replies and stopped before its index leaves files the entries no longer
// describe, and a run naming some would keep them standing under numbers that say otherwise — a
// run with no names records them all again. The commit written is the built parent's,
// which is also the one the fixtures stand at: a run that names some cannot leave the rest holding
// a commit they were not made at.
//
// A session the run records whose index entry lists lines under `refused` is also sent to the
// parent's host command line, `craftbridge-effects-conformance --answers`, the one the built parent
// holds, which answers an engine call as the SDKs answer it: each line that runs a command, as an
// app's `exec` sends it and as `example/integration_test/recorded_commands_test.dart` sends it again
// on a device, on one engine from an empty project. The kind and the sentence it refuses each listed
// line with are written under `refusals` of the entry, which is what the stand-ins throw for that
// line: the engine's command line answers a refusal in its own words alone, and which kind of
// failure the SDKs make of it, and in which words, is the parent's to say. A recipe's lines call the
// engine's other tools, which no method of the SDKs' request door takes, so a recipe keeps its
// refusals in the engine's words alone, and no stand-in throws one.
//
// Every number of an entry the run records is the run's, the steps file's lines, bytes, crc32 and
// sha256 among them, so that adding lines to a recipe writes no number by hand. Those of a steps
// file are read once, of the bytes the run sends, before anything is sent: an index written after
// the answers then describes the steps the engine saw, and not whatever the file holds by then.
// What a session or a
// recipe lists under `refused` it does not write: that is which refusals the recipe means, which no
// run can tell, and a run whose engine refused a line the list does not hold, or took a line it
// does, fails by the name of the line.
//
// The replies are written as the engine wrote them, but for the folder it ran in (above), and
// nothing else in them is normalised: the tasks' `seconds` are timings, which differ in every run
// of the same recipe, and the engine counts the ids of the history's states up through a session,
// so a line that names one names it as the reply before it gave it. What holds the recordings to
// the engine is the shape of a reply, never its values
// (`example/integration_test/reply_shapes.dart`), and what holds the parsers to the recordings is
// the gate's tests, so a field the engine renamed fails a parser by name there.
// Nothing is written until every session and every recipe the run records has been answered whole,
// so a recording that fails leaves the fixtures as they were, and the index is written last, so its
// `engine` is what tells a move whether the fixtures stand at a new engine (`recordingIndex` of
// `craft_gate`).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:craft_gate/craft_gate.dart';
import 'package:crypto/crypto.dart';
import 'package:effects_dart/src/command_envelope.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:effects_dart/src/generated/engine_tools.dart';
import 'package:path/path.dart' as p;

import '../example/integration_test/conformance/corpus_files.dart'
    show containerMarker;
import '../example/integration_test/recorded_commands.dart' show Refusal;

/// How long the sender waits after the engine answered a mark, a line whose id is text: the
/// engine's tasks advance with time and not with calls, so a task one case started has ended by
/// the time the next case begins.
const Duration markPause = Duration(milliseconds: 400);

/// The wait after the answer to a mark, which [replay] takes from its caller so that a test counts
/// the waits and never times them.
typedef MarkPause = Future<void> Function();

/// The wait the recordings make after the answer to a mark: [markPause] of the clock.
Future<void> waitAfterMark() => Future<void>.delayed(markPause);

/// How long the engine may take to answer one line, and to end once its input is closed.
const Duration engineWait = Duration(minutes: 2);

/// The file a session's recipe imports by its path in the folder the engine runs in, which holds
/// it.
const String tinyPicture = 'tiny.png';

/// How many bytes long each picture's file is made: the picture, and after it nothing that was ever
/// written, which takes no room in the file system. An import in the background reads its file
/// whole, on a thread of the engine's own, before it has ended, and a file no longer than its
/// picture is read before the next line reaches the engine as often as not, so whether a recording
/// found the task running would be chance. Reading this much takes the engine some tens of
/// milliseconds: many times what the next line takes to reach it, and a small part of [markPause].
const int pictureLength = 128 << 20;

/// The key of an index entry of a session or a recipe that lists the pictures, besides
/// [tinyPicture], its lines import by name.
const String picturesKey = 'pictures';

/// The key of an index entry of a session or a recipe that lists the lines, counted from one, whose
/// call the engine refuses there, as the recipe means it to.
const String refusedKey = 'refused';

/// The key of an index entry of a session the run writes for each line the entry lists under
/// [refusedKey]: the line's number under `line`, and under `refused` the refusal the parent's host
/// command line answered the line's call with, its kind and its sentence ([Refusal]).
const String refusalsKey = 'refusals';

/// The flag that has the parent's host command line answer calls as the SDKs answer them, one a
/// line on its input (the parent's `conformance/effects/README.md`).
const String answersFlag = '--answers';

/// The CRC-32 of [bytes], as the gzip format's own trailer holds it.
int crc32Of(List<int> bytes) {
  final List<int> zipped = gzip.encode(bytes);
  final int end = zipped.length;
  return zipped[end - 8] |
      zipped[end - 7] << 8 |
      zipped[end - 6] << 16 |
      zipped[end - 5] << 24;
}

/// A PNG of [width] by [height] pixels of one colour, as the recipes' working folder holds it.
Uint8List onePicture({int width = 64, int height = 48}) {
  final BytesBuilder png = BytesBuilder()
    ..add(<int>[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  void chunk(String type, List<int> data) {
    final List<int> body = <int>[...type.codeUnits, ...data];
    png
      ..add(_word(data.length))
      ..add(body)
      ..add(_word(crc32Of(body)));
  }

  chunk('IHDR', <int>[..._word(width), ..._word(height), 8, 2, 0, 0, 0]);
  final List<int> rows = <int>[
    for (int row = 0; row < height; row++) ...<int>[
      0,
      for (int column = 0; column < width; column++) ...<int>[200, 80, 40],
    ],
  ];
  chunk('IDAT', zlib.encode(rows));
  chunk('IEND', const <int>[]);
  return png.takeBytes();
}

/// Makes [file] a picture, [pictureLength] bytes long.
void putPicture(File file) {
  file.writeAsBytesSync(onePicture());
  final RandomAccessFile written = file.openSync(mode: FileMode.append);
  try {
    written.truncateSync(pictureLength);
  } finally {
    written.closeSync();
  }
}

List<int> _word(int value) => <int>[
  value >> 24 & 0xff,
  value >> 16 & 0xff,
  value >> 8 & 0xff,
  value & 0xff,
];

/// What the index holds of one recorded file: the numbers the gate's tests hold it to.
Map<String, Object?> entryOf(File file) =>
    entryOfBytes(p.basename(file.path), file.readAsBytesSync());

/// [entryOf] of [bytes] held under the name [name]. A run that records a steps file gives its
/// entry these, of the bytes it read and sent, read once before anything was sent: reading the
/// file again after the answers would let an edit made while the engine ran slip an entry in
/// that describes lines the engine was never sent, over replies that answer the old ones.
Map<String, Object?> entryOfBytes(String name, List<int> bytes) =>
    <String, Object?>{
      'file': name,
      'lines': bytes.where((int byte) => byte == 0x0a).length,
      'bytes': bytes.length,
      'crc32': crc32Of(bytes),
      'sha256': sha256.convert(bytes).toString(),
    };

/// [index] as the file holds it: one space for each level, a line's end after the last.
String indexText(Map<String, Object?> index) =>
    '${const JsonEncoder.withIndent(' ').convert(index)}\n';

/// Why a session could not be recorded: what the engine did, or failed to do.
final class RecordingFailure implements Exception {
  /// A failure that says [message].
  const RecordingFailure(this.message);

  /// What to tell whoever runs the command.
  final String message;

  @override
  String toString() => message;
}

/// Sends each of [steps], the lines of a recipe, to the engine `program mcp --empty`, run in a
/// folder of its own that holds [tinyPicture], each of [pictures] and a configuration folder of its
/// own, so nothing of the machine changes what it answers, and that is the one folder it may read
/// and write. Each line is sent with [containerMarker] written as that folder's path, once the one
/// before was answered, and after an answer to a mark the sender calls [pause] and waits for it.
/// Answers the engine's reply lines, one for each step, as it wrote them with that folder's path
/// written back as [containerMarker] ([markedFolder]); a reply that names the folder in another way
/// is refused by its line, since its recording would keep a path of this machine.
///
/// The engine is given [wait] for each answer. It is ended through its own handle only, and only
/// when it does not end by itself within [endWait] of its input being closed, which is [wait] where
/// none is given.
Future<List<String>> replay(
  File program,
  List<String> steps, {
  List<String> pictures = const <String>[],
  MarkPause pause = waitAfterMark,
  Duration wait = engineWait,
  Duration? endWait,
}) async {
  for (int line = 0; line < steps.length; line++) {
    try {
      jsonDecode(steps[line]);
    } on FormatException {
      throw RecordingFailure('line ${line + 1} of the recipe is no JSON');
    }
  }
  final ({List<String> answers, String folder}) exchanged = await _exchange(
    program,
    // A session without a window reads and writes nothing outside the roots it is given, so the
    // folder it runs in is both.
    const <String>[
      'mcp',
      '--empty',
      '--automation-read-root',
      '.',
      '--automation-write-root',
      '.',
    ],
    <({int line, String text})>[
      for (final (int index, String step) in steps.indexed)
        (line: index + 1, text: step),
    ],
    who: 'the engine',
    environment: (String work) => <String, String>{
      'EFFECTCRAFT_CONFIG_DIR': p.join(work, 'config'),
    },
    pictures: pictures,
    afterAnswer: (String step) async {
      if (jsonDecode(step) case {'id': String _}) {
        await pause();
      }
    },
    wait: wait,
    endWait: endWait,
  );
  return <String>[
    for (final (int line, String answer) in exchanged.answers.indexed)
      _writtenBack(answer, exchanged.folder, line + 1),
  ];
}

/// Sends each of [lines] to [program], which [who] names, started with [arguments] in a folder of
/// its own that holds [tinyPicture] and each of [pictures], with no environment but what
/// [environment] gives for that folder: each line's text with [containerMarker] written as the
/// folder's path, once the one before was answered, and [afterAnswer] awaited with the text once
/// its answer has come. Answers the lines [program] wrote, one for each line, as it wrote them, and
/// the folder's path as the engine names it, resolved through links, which [markedFolder] writes
/// back. A failure names the line by its number.
///
/// [program] is given [wait] for each answer. It is ended through its own handle only, and only when
/// it does not end by itself within [endWait] of its input being closed, which is [wait] where none
/// is given.
Future<({List<String> answers, String folder})> _exchange(
  File program,
  List<String> arguments,
  List<({int line, String text})> lines, {
  required String who,
  required Map<String, String> Function(String work) environment,
  required List<String> pictures,
  required Future<void> Function(String text) afterAnswer,
  required Duration wait,
  Duration? endWait,
}) async {
  final Directory work = Directory.systemTemp.createTempSync('record-');
  try {
    for (final String picture in <String>[tinyPicture, ...pictures]) {
      putPicture(File(p.join(work.path, picture)));
    }
    // The folder as the engine names it: resolved through links, as the engine resolves the root it
    // is given, so a path in it lies inside that root.
    final String folder = work.resolveSymbolicLinksSync();
    final Process engine;
    try {
      engine = await Process.start(
        program.path,
        arguments,
        workingDirectory: work.path,
        environment: environment(work.path),
        includeParentEnvironment: false,
      );
    } on ProcessException catch (error) {
      throw RecordingFailure(
        '${program.path} could not start: ${error.message}',
      );
    }
    final StringBuffer errors = StringBuffer();
    final Future<void> drained = engine.stderr
        .transform(utf8.decoder)
        .forEach(errors.write);
    final StreamIterator<String> replies = StreamIterator<String>(
      engine.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final List<String> answers = <String>[];
    try {
      for (final (:int line, :String text) in lines) {
        engine.stdin.writeln(
          text.replaceAll(containerMarker, _inJsonString(folder)),
        );
        await engine.stdin.flush();
        final bool answered;
        try {
          answered = await replies.moveNext().timeout(wait);
        } on TimeoutException {
          engine.kill();
          throw RecordingFailure(
            '$who gave no answer in ${wait.inSeconds} s to line $line: $text',
          );
        }
        if (!answered) {
          // The answers have ended, and the program may not have: it is ended as it is at the end
          // of a run, and what it complained of can still be on its way until then.
          await engine.stdin.close();
          await _endsWithin(engine, endWait ?? wait);
          await drained.timeout(wait, onTimeout: () {});
          throw RecordingFailure(
            '$who ended after ${answers.length} of ${lines.length} '
            'lines${errors.isEmpty ? '' : ': ${errors.toString().trim()}'}',
          );
        }
        answers.add(replies.current);
        await afterAnswer(text);
      }
    } finally {
      await engine.stdin.close();
    }
    final int code = await _endsWithin(engine, endWait ?? wait);
    await replies.cancel();
    await drained;
    if (code != 0) {
      throw RecordingFailure(
        '$who ended with exit code $code'
        '${errors.isEmpty ? '' : ': ${errors.toString().trim()}'}',
      );
    }
    return (answers: answers, folder: folder);
  } finally {
    work.deleteSync(recursive: true);
  }
}

/// The calls of [steps], the lines of a session, that run a command, as an app's `exec` makes each
/// and as `example/integration_test/recorded_commands_test.dart` sends them again on a device: the
/// line's number from one, and the call as the parent's host command line reads it, the method
/// [EngineMethods.exec], a space and the command's envelope ([commandEnvelope]) as JSON. A line runs
/// a command when it calls the tool [EngineTools.commandRun], the jobs' read among them; a mark and
/// every other read is no call, and changes nothing that a later call meets.
///
/// An app's `exec` writes a whole number whole (`encodeJson` of `dart_craft`), where `dart:convert`
/// writes a whole number held as a real one with its fraction, and the engine names a refused value
/// as it was written: so a line whose parameters hold a whole number written as a real one, which
/// would reach the engine here in other words than on a device, is refused by its line.
List<({int line, String text})> execCalls(
  List<String> steps,
) => <({int line, String text})>[
  for (final (int index, String step) in steps.indexed)
    if (jsonDecode(step) case {
      'method': 'tools/call',
      'params': {
        'name': EngineTools.commandRun,
        'arguments':
            {'id': final String command} &&
            final Map<String, Object?> arguments,
      },
    })
      (
        line: index + 1,
        text: switch (_wholeRealIn(arguments['params'])) {
          final double whole => throw RecordingFailure(
            'line ${index + 1} holds $whole, a whole number written as a real one, which an '
            "app's `exec` writes whole: write it ${whole.toInt()}, as the engine is sent it",
          ),
          null =>
            '${EngineMethods.exec} '
                '${jsonEncode(commandEnvelope(command, arguments['params'] ?? const <String, Object?>{}))}',
        },
      ),
];

/// The first number of [value] that is whole and held as a real one, or `null` where it holds none.
double? _wholeRealIn(Object? value) => switch (value) {
  final double number when number == number.truncateToDouble() => number,
  final Map<String, Object?> object =>
    object.values.map(_wholeRealIn).nonNulls.firstOrNull,
  final List<Object?> list => list.map(_wholeRealIn).nonNulls.firstOrNull,
  _ => null,
};

/// Sends [calls], the calls of a session that run a command ([execCalls]), to [answers], the
/// parent's host command line, run with [answersFlag] in a folder of its own that holds
/// [tinyPicture] and each of [pictures], which is the container of the one engine it starts.
/// Answers what it wrote for each call, in order, and that folder's path, which a refusal it keeps
/// is written back from ([checkRefusals]).
Future<({List<String> answers, String folder})> askAnswers(
  File answers,
  List<({int line, String text})> calls, {
  List<String> pictures = const <String>[],
  Duration wait = engineWait,
}) => _exchange(
  answers,
  const <String>[answersFlag],
  calls,
  who: "the parent's host command line",
  environment: (String work) => const <String, String>{},
  pictures: pictures,
  afterAnswer: (String _) async {},
  wait: wait,
);

/// Holds [answered], what the parent's host command line answered [calls] with in [folder], to the
/// lines [refused] lists of the session [session]: a refusal on each listed line and on no other,
/// and a listed line that is a call. Answers, for each listed line, the entry [refusalsKey] lists
/// it by: its number, and the refusal ([Refusal]) with [folder] written back as [containerMarker],
/// as a reply of a recording is. Throws a [RecordingFailure] naming the session and the line
/// otherwise.
List<Map<String, Object?>> checkRefusals(
  String session,
  List<({int line, String text})> calls,
  List<String> answered, {
  required String folder,
  required List<int> refused,
}) {
  if (answered.length != calls.length) {
    throw RecordingFailure(
      "$session: the parent's host command line gave ${answered.length} answers to "
      '${calls.length} calls',
    );
  }
  final Map<int, Refusal> refusals = <int, Refusal>{};
  for (final (int index, (:int line, text: _)) in calls.indexed) {
    final String where = '$session, line $line';
    final String answer = answered[index];
    final Object? decoded;
    try {
      decoded = jsonDecode(answer);
    } on FormatException {
      throw RecordingFailure(
        "$where: the parent's host command line answered no JSON: $answer",
      );
    }
    final bool listed = refused.contains(line);
    if (Refusal.answeredIn(decoded) == null) {
      if (listed) {
        throw RecordingFailure(
          "$where: the index lists the line as refused, and the parent's host command line "
          'answered it: $answer',
        );
      }
      continue;
    }
    if (!listed) {
      throw RecordingFailure(
        "$where: the parent's host command line refused the line: $answer",
      );
    }
    // What is kept is written back as a reply of a recording is, so it holds no path of this
    // machine.
    refusals[line] = Refusal.answeredIn(
      jsonDecode(_writtenBack(answer, folder, line)),
    )!;
  }
  return <Map<String, Object?>>[
    for (final int line in refused)
      <String, Object?>{
        'line': line,
        Refusal.answerKey:
            (refusals[line] ??
                    (throw RecordingFailure(
                      '$session, line $line: the index lists the line as refused, and it runs '
                      "no command the parent's host command line is sent",
                    )))
                .toJson(),
      },
  ];
}

/// [answer], the engine's reply to [line], with [folder] written back as [containerMarker]. The
/// folder's own name is the machine's alone, so a reply that still holds it named the folder in a
/// way no level of JSON accounts for, and would keep its path in the recording: that is a
/// [RecordingFailure] by the line.
String _writtenBack(String answer, String folder, int line) {
  final String marked = markedFolder(answer, folder);
  if (marked.contains(p.basename(folder))) {
    throw RecordingFailure(
      'line $line: the engine named the folder it ran in, $folder, in a way the recorder does not '
      'write back as $containerMarker: $answer',
    );
  }
  return marked;
}

/// [reply] with [folder] written as [containerMarker] wherever it names the folder: in a string of
/// the reply, in a string of the JSON text such a string holds, and so on down. Each level escapes
/// the path once more, so the form of each is written back, the deepest first, since a deeper form
/// can hold a shallower one; none is longer than the reply that would hold it.
String markedFolder(String reply, String folder) {
  final List<String> forms = <String>[];
  for (
    String form = _inJsonString(folder);
    form.length <= reply.length && (forms.isEmpty || form != forms.last);
    form = _inJsonString(form)
  ) {
    forms.add(form);
  }
  return forms.reversed.fold(
    reply,
    (String marked, String form) => marked.replaceAll(form, containerMarker),
  );
}

/// [text] as it stands between the quotes of a JSON string.
String _inJsonString(String text) {
  final String quoted = jsonEncode(text);
  return quoted.substring(1, quoted.length - 1);
}

/// How [engine] ended: by itself within [wait], or through its own handle, which answers -1.
Future<int> _endsWithin(Process engine, Duration wait) =>
    engine.exitCode.timeout(
      wait,
      onTimeout: () {
        engine.kill();
        return -1;
      },
    );

/// Holds [replies], the lines the engine answered [steps] with, to what a recording is: a reply
/// for each line, with the line's own id, no error, and a call refused on the lines of [refused]
/// and on no other. A line of a scene that the engine refused is no line of it, and nothing that
/// reads one of the other answers would say so; and a line of [refused] that the engine took is
/// one the number no longer means, as when a line before it was added, which leaves its permission
/// to refuse on a line nobody meant. A line that is a batch of messages is answered by a batch of
/// as many replies, each with its message's id, in order, and is refused when one of them is.
/// Throws a [RecordingFailure] naming the session and the line otherwise.
void checkReplies(
  String session,
  List<String> steps,
  List<String> replies, {
  List<int> refused = const <int>[],
}) {
  if (replies.length != steps.length) {
    throw RecordingFailure(
      '$session: ${replies.length} replies to ${steps.length} lines',
    );
  }
  for (int index = 0; index < steps.length; index++) {
    final String where = '$session, line ${index + 1}';
    final Object? step = jsonDecode(steps[index]);
    final Object? reply;
    try {
      reply = jsonDecode(replies[index]);
    } on FormatException {
      throw RecordingFailure('$where: the engine answered no JSON');
    }
    final List<Object?> sent = step is List<Object?> ? step : <Object?>[step];
    final List<Object?> answered = reply is List<Object?>
        ? reply
        : <Object?>[reply];
    if ((step is List<Object?>) != (reply is List<Object?>) ||
        sent.length != answered.length) {
      throw RecordingFailure('$where: the reply does not answer the line');
    }
    bool taken = true;
    for (int message = 0; message < sent.length; message++) {
      final Object? one = sent[message];
      final Object? answer = answered[message];
      if (answer is! Map<String, Object?> ||
          one is! Map<String, Object?> ||
          answer['id'] != one['id']) {
        throw RecordingFailure('$where: the reply does not answer the line');
      }
      final bool refusal = switch (answer) {
        {'result': {'isError': true}} => !refused.contains(index + 1),
        _ => answer.containsKey('error'),
      };
      if (refusal) {
        throw RecordingFailure(
          '$where: the engine refused the line: ${replies[index]}',
        );
      }
      if (answer case {'result': {'isError': true}}) {
        taken = false;
      }
    }
    if (taken && refused.contains(index + 1)) {
      throw RecordingFailure(
        '$where: the index lists the line as refused, and the engine took it: '
        '${replies[index]}',
      );
    }
  }
}

/// What the index lists of a session or of a recipe: which of the two it is, its name, the entry it
/// is listed by and the file its lines are read from, the lines the engine is sent with the numbers
/// of the bytes those lines were read from, the pictures they import and those of them whose call
/// the engine refuses.
typedef _Listed = ({
  String kind,
  String name,
  Map<String, Object?> entry,
  String stepsFile,
  List<String> steps,
  Map<String, Object?> stepsEntry,
  List<String> pictures,
  List<int> refused,
});

/// The session or the recipe, as [kind] says, the index [entry] lists, its lines read from the file
/// it names in [fixtures].
_Listed _listedIn(Map<String, Object?> entry, String kind, Directory fixtures) {
  if (entry case {
    'name': final String name,
    'steps': {'file': final String stepsFile},
  }) {
    final File recipe = File(p.join(fixtures.path, stepsFile));
    if (!recipe.existsSync()) {
      throw RecordingFailure(
        '${recipe.path}, the recipe of $name, is not there',
      );
    }
    // One reading of the file: these bytes are what the run sends and all the index will ever
    // hold numbers of, so that an edit made while the engine answers can leave no entry
    // describing lines the engine was not sent.
    final Uint8List sent = recipe.readAsBytesSync();
    List<T> list<T>(String key, String what) =>
        switch (entry[key] ?? const <Object?>[]) {
          final List<Object?> listed
              when listed.every((Object? one) => one is T) =>
            listed.cast<T>(),
          _ => throw RecordingFailure(
            'the index lists $key of the $kind $name that are no $what',
          ),
        };
    return (
      kind: kind,
      name: name,
      entry: entry,
      stepsFile: stepsFile,
      steps: const LineSplitter().convert(utf8.decode(sent)),
      stepsEntry: entryOfBytes(stepsFile, sent),
      pictures: list<String>(picturesKey, 'names of files'),
      refused: list<int>(refusedKey, 'numbers of lines'),
    );
  }
  throw RecordingFailure('the index lists a $kind with no name or file');
}

/// The file of the replies of the session the index [entry] lists.
String _repliesFileOf(Map<String, Object?> entry) => switch (entry) {
  {'replies': {'file': final String file}} => file,
  _ => throw const RecordingFailure(
    'the index lists a session with no name or files',
  ),
};

/// The single reply the index [entry] lists: its file, and the line of one of [recipes] whose
/// answer it is.
({String file, String recipe, int line}) _singleIn(
  Map<String, Object?> entry,
  Map<String, _Listed> recipes,
) {
  if (entry case {
    'file': final String file,
    'recipe': final String recipe,
    'line': final int line,
  }) {
    final int? lines = recipes[recipe]?.steps.length;
    if (lines == null) {
      throw RecordingFailure('$file: no recipe is named $recipe');
    }
    if (line < 1 || line > lines) {
      throw RecordingFailure(
        '$file: line $line is not one of the $lines of $recipe',
      );
    }
    return (file: file, recipe: recipe, line: line);
  }
  throw RecordingFailure(
    'the index lists a single reply with no file, recipe or line: $entry',
  );
}

/// [listed] with the name it is kept under.
(String, _Listed) _named(_Listed listed) => (listed.name, listed);

/// [pairs] as a map from each key to its value. The index is a list, and a map would let a key it
/// lists twice silently replace its first, so that one of the two is never recorded or one reply
/// overwrites another: a [RecordingFailure] says which [what] is listed twice instead.
Map<String, T> _byKey<T>(List<(String, T)> pairs, String what) {
  final Map<String, T> byKey = <String, T>{};
  for (final (String key, T value) in pairs) {
    if (byKey.containsKey(key)) {
      throw RecordingFailure('the index lists $what twice: $key');
    }
    byKey[key] = value;
  }
  return byKey;
}

/// The entries of [index] under [key], each a map, or a [RecordingFailure] naming [indexAt] when
/// there is no such list.
List<Map<String, Object?>> _entriesOf(
  Map<String, Object?> index,
  String key,
  File indexAt,
) {
  final Object? listed = index[key];
  if (listed is! List<Object?> || listed.any((Object? e) => e is! Map)) {
    throw RecordingFailure('${indexAt.path} lists no $key');
  }
  return <Map<String, Object?>>[
    for (final Object? entry in listed) entry! as Map<String, Object?>,
  ];
}

/// Whether [file] is the file [entry] describes: every number the entry holds — its lines where it
/// counts them, and always its bytes, crc32 and sha256 — is a number of the bytes the file holds
/// now. A file that is not there matches no entry. The numbers are read with [entryOf], which is
/// the one reader the fixtures' tests weigh their files by too.
bool _matchesEntry(File file, Map<String, Object?> entry) {
  final Map<String, Object?> numbers;
  try {
    numbers = entryOf(file);
  } on FileSystemException {
    return false;
  }
  return <String>['lines', 'bytes', 'crc32', 'sha256'].every(
    (String key) => !entry.containsKey(key) || entry[key] == numbers[key],
  );
}

/// Records the sessions and the recipes [only] names — every one the index of [fixtures] lists,
/// when [only] names none — with [program], and writes their replies, the single replies the
/// recipes' answers hold, the refusals of each session it records, which [answers], the parent's
/// host command line, gives the lines the session lists as refused ([refusalsKey]), every number of
/// the entries it records and the engine commit [engine] once every one of them has been answered
/// whole. The index and every file of lines it names are read before anything is sent, and a name
/// of [only] that is no session and no recipe is refused there, before anything is sent either. What a run does not record stays as it was: the replies of
/// a session it leaves, and the single replies of a recipe it leaves, with the numbers of them. A
/// run that names some starts only from a folder that stands whole at its index: every file it
/// leaves must match the entry beside it, or it refuses naming any — a whole run that wrote its
/// replies before its index is mended by the run that records them all again, not by one that
/// writes an index still vouching for files it left.
Future<void> record(
  File program,
  Directory fixtures,
  String engine, {
  required File answers,
  MarkPause pause = waitAfterMark,
  Duration wait = engineWait,
  Set<String> only = const <String>{},
}) async {
  final File indexAt = File(p.join(fixtures.path, recordingIndex));
  final Object? decoded;
  try {
    decoded = jsonDecode(indexAt.readAsStringSync());
  } on FormatException {
    throw RecordingFailure('${indexAt.path} is no JSON');
  } on FileSystemException catch (error) {
    throw RecordingFailure('${indexAt.path} cannot be read: ${error.message}');
  }
  if (decoded is! Map<String, Object?>) {
    throw RecordingFailure('${indexAt.path} lists no sessions');
  }
  final Map<String, Object?> index = decoded;
  final List<Map<String, Object?>> sessionEntries = _entriesOf(
    index,
    'sessions',
    indexAt,
  );
  final Map<String, _Listed> sessions = _byKey(<(String, _Listed)>[
    for (final Map<String, Object?> entry in sessionEntries)
      (_repliesFileOf(entry), _listedIn(entry, 'session', fixtures)),
  ], 'a file of replies');
  final Map<String, _Listed> recipes = _byKey(<(String, _Listed)>[
    for (final Map<String, Object?> entry in _entriesOf(
      index,
      'recipes',
      indexAt,
    ))
      _named(_listedIn(entry, 'recipe', fixtures)),
  ], 'a recipe');
  final List<Map<String, Object?>> singleEntries = _entriesOf(
    index,
    'replies',
    indexAt,
  );
  final List<({String file, String recipe, int line})> singles =
      <({String file, String recipe, int line})>[
        for (final Map<String, Object?> entry in singleEntries)
          _singleIn(entry, recipes),
      ];
  _byKey(<(String, String)>[
    for (final String file in sessions.keys) (file, file),
    for (final ({String file, String recipe, int line}) single in singles)
      (single.file, single.file),
  ], 'a file of replies');

  // A name the index holds no session and no recipe for is refused here, before a line of a recipe
  // is sent and before a file is written: whoever named it meant one of them, and the run that
  // carries on would record the ones spelt right and leave that one out.
  final Set<String> names = <String>{
    for (final _Listed session in sessions.values) session.name,
    ...recipes.keys,
  };
  final List<String> unknown = <String>[
    for (final String name in only)
      if (!names.contains(name)) name,
  ];
  if (unknown.isNotEmpty) {
    throw RecordingFailure(
      '--only names no session and no recipe of the index: '
      '${unknown.join(', ')}',
    );
  }
  // The sessions a named run leaves keep the engine commit the index says they were recorded at, so
  // the commit it writes can only be that one. A move of the pin, which records every one, is the
  // run that moves it.
  if (only.isNotEmpty && index[recordingEngineKey] != engine) {
    throw RecordingFailure(
      '--only records at the engine the fixtures were made at: the index says '
      '${index[recordingEngineKey]} and the built parent gives $engine; a move of the pin records '
      'every session and recipe, which is the run that writes the engine',
    );
  }
  // What this run records: everything the index lists, when no name was given, and the named ones,
  // with every single reply of a named recipe, beside that.
  bool records(String name) => only.isEmpty || only.contains(name);

  // What this run leaves keeps its entry, and the index it writes keeps the entry that stands for
  // it: after a whole run wrote its replies and stopped before its index, the files beside an old
  // index say something the entries no longer say, and a named run over such a folder would write
  // a new index that goes on vouching for bytes that are not there. So every file this run leaves
  // must match its entry, here, before anything is sent. The run with no names records every one
  // again and writes their numbers; nothing less mends such a folder.
  if (only.isNotEmpty) {
    final List<String> left = <String>[];
    void checkLeft(String file, Map<String, Object?> entry) {
      if (!_matchesEntry(File(p.join(fixtures.path, file)), entry)) {
        left.add(file);
      }
    }

    for (final _Listed session in sessions.values) {
      if (records(session.name)) continue;
      checkLeft(
        session.stepsFile,
        session.entry['steps']! as Map<String, Object?>,
      );
      checkLeft(
        _repliesFileOf(session.entry),
        session.entry['replies']! as Map<String, Object?>,
      );
    }
    for (final _Listed recipe in recipes.values) {
      if (records(recipe.name)) continue;
      checkLeft(
        recipe.stepsFile,
        recipe.entry['steps']! as Map<String, Object?>,
      );
    }
    for (final Map<String, Object?> single in singleEntries) {
      if (records(single['recipe']! as String)) continue;
      checkLeft(single['file']! as String, single);
    }
    if (left.isNotEmpty) {
      throw RecordingFailure(
        '--only cannot leave a file the index no longer describes: '
        '${left.join(', ')}; a run with no names records them all again',
      );
    }
  }

  Future<List<String>> answersTo(_Listed listed) async {
    stdout.writeln(
      'recording ${listed.kind} ${listed.name}: ${listed.steps.length} lines',
    );
    final List<String> replies = await replay(
      program,
      listed.steps,
      pictures: listed.pictures,
      pause: pause,
      wait: wait,
    );
    checkReplies(listed.name, listed.steps, replies, refused: listed.refused);
    return replies;
  }

  // What the SDKs make of each line a session lists as refused: the session's commands sent again
  // to the parent's host command line, as a device sends them, and its refusals held to the list.
  Future<List<Map<String, Object?>>> refusalsOf(_Listed session) async {
    final List<({int line, String text})> calls = execCalls(session.steps);
    stdout.writeln(
      "asking the parent's host command line of session ${session.name}: "
      '${calls.length} commands',
    );
    final ({List<String> answers, String folder}) asked = await askAnswers(
      answers,
      calls,
      pictures: session.pictures,
      wait: wait,
    );
    return checkRefusals(
      session.name,
      calls,
      asked.answers,
      folder: asked.folder,
      refused: session.refused,
    );
  }

  final Map<String, String> written = <String, String>{
    for (final MapEntry<String, _Listed> session in sessions.entries)
      if (records(session.value.name))
        session.key: '${(await answersTo(session.value)).join('\n')}\n',
  };
  final Map<String, List<Map<String, Object?>>> refusals =
      <String, List<Map<String, Object?>>>{
        for (final MapEntry<String, _Listed> session in sessions.entries)
          if (records(session.value.name) && session.value.refused.isNotEmpty)
            session.key: await refusalsOf(session.value),
      };
  final Map<String, List<String>> recipeAnswers = <String, List<String>>{
    for (final _Listed recipe in recipes.values)
      if (records(recipe.name)) recipe.name: await answersTo(recipe),
  };
  for (final (:String file, :String recipe, :int line) in singles) {
    if (recipeAnswers.containsKey(recipe)) {
      written[file] = recipeAnswers[recipe]![line - 1];
    }
  }
  for (final MapEntry<String, String> reply in written.entries) {
    _writeWhole(File(p.join(fixtures.path, reply.key)), reply.value);
  }
  // Every number of an entry this run recorded is its own: the answers it wrote to the file of
  // replies beside the lines of the recipe they answer, which is the file a change that adds cases
  // edits and leaves no number to be set by hand. The steps file's numbers are those of the bytes
  // read and sent before anything was sent, so the entry describes the lines the engine saw and
  // not whatever the file holds by the time the answers have ended.
  for (final MapEntry<String, _Listed> session in sessions.entries) {
    if (!records(session.value.name)) continue;
    session.value.entry
      ..['steps'] = session.value.stepsEntry
      ..['replies'] = entryOf(File(p.join(fixtures.path, session.key)));
    // A session that lists no refusal keeps none, so no entry vouches for a refusal it no longer
    // makes.
    if (refusals[session.key] case final List<Map<String, Object?>> made) {
      session.value.entry[refusalsKey] = made;
    } else {
      session.value.entry.remove(refusalsKey);
    }
  }
  for (final _Listed recipe in recipes.values) {
    if (!records(recipe.name)) continue;
    recipe.entry['steps'] = recipe.stepsEntry;
  }
  for (final Map<String, Object?> single in singleEntries) {
    if (!records(single['recipe']! as String)) continue;
    final Map<String, Object?> numbers = entryOf(
      File(p.join(fixtures.path, single['file']! as String)),
    );
    single
      ..['bytes'] = numbers['bytes']
      ..['crc32'] = numbers['crc32']
      ..['sha256'] = numbers['sha256'];
  }
  index[recordingEngineKey] = engine;
  _writeWhole(indexAt, indexText(index));
}

/// Writes [text] into [file] whole: into a file beside it that is then renamed over it, so a file
/// is never seen half written.
void _writeWhole(File file, String text) {
  final File beside = File('${file.path}.writing')..writeAsStringSync(text);
  beside.renameSync(file.path);
}

/// The flag that names the sessions and the recipes a run records, and the one way it is written:
/// the flag, then the names, separated by commas.
const String _onlyFlag = '--only';

/// How the command is taken, which it prints when it is given a line it is not, and which a test
/// holds to the shape it takes.
const String _usage =
    'usage: dart run tool/record_sessions.dart <built parent> <folder of the fixtures> '
    '[--only <name>[,<name>…]]';

/// The two folders the command works on and the names it is told to record, or null when the
/// [arguments] are not a line it takes: a folder missing or one too many, the flag twice, a flag
/// with no name after it, and a list with a name the commas leave empty — one at either end or
/// between two — are each that.
({String built, String fixtures, Set<String> only})? _command(
  List<String> arguments,
) {
  final List<String> folders = <String>[];
  Set<String>? only;
  for (int at = 0; at < arguments.length; at++) {
    final String argument = arguments[at];
    if (argument != _onlyFlag) {
      folders.add(argument);
      continue;
    }
    // The flag's own list of names, if it has one: it takes the next argument, and nothing else
    // about the line says where its name ends. A list that dropped an empty name would record
    // beside none of what the line named, so the line is refused whole, the usage printed.
    if (only != null || ++at >= arguments.length) return null;
    final List<String> names = arguments[at].split(',');
    if (names.any((String name) => name.isEmpty)) return null;
    only = names.toSet();
  }
  if (folders.length != 2) return null;
  return (
    built: folders.first,
    fixtures: folders.last,
    only: only ?? const <String>{},
  );
}

Future<void> main(List<String> arguments) async {
  final ({String built, String fixtures, Set<String> only})? line = _command(
    arguments,
  );
  if (line == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  try {
    final Directory built = Directory(line.built);
    final Directory? repository = pinRepositoryFrom(
      Directory(p.dirname(p.dirname(Platform.script.toFilePath()))),
    );
    if (repository == null) {
      throw const RecordingFailure(
        'this tool lies in no repository with a parent.yaml',
      );
    }
    final Parent pin = Parent.read(repository);
    await record(
      pin.madePart(built, builtParentCommandLine),
      Directory(line.fixtures),
      engineCommitIn(built),
      answers: pin.madePart(built, builtParentAnswers),
      only: line.only,
    );
  } on RecordingFailure catch (failure) {
    stderr.writeln('tool/record_sessions.dart: ${failure.message}');
    exitCode = 1;
  } on PinRefusal catch (refusal) {
    stderr.writeln('tool/record_sessions.dart: ${refusal.message}');
    exitCode = 1;
  } on FileSystemException catch (error) {
    stderr.writeln(
      'tool/record_sessions.dart: ${error.path ?? 'a file'}: ${error.message}',
    );
    exitCode = 1;
  }
}
