// The command of the recordings `tool/gate.yaml` registers: it makes the replies of the seven
// recorded sessions of `test/fixtures` again, by sending each session's recipe to the engine's own
// command line, `effectcraft-cli mcp --empty`, the one the built parent holds, and writes the
// replies with the commit of the engine into the fixtures' `index.json`.
//
//   dart run tool/record_sessions.dart <built parent> <folder of the fixtures>
//
// `dart run craft_gate:update` runs it when a move of the pin changes the engine commit, and nothing
// else does: a move that keeps the engine leaves the recordings as they are. Which commit is
// pinned and where its built parent lies are the gate's to know, so this reads the folder it is
// handed, and finds the command line in it through `craft_gate`'s one definition.
//
// The replies are written as the engine wrote them, and nothing in them is normalised: the ids of
// the history's states are addresses and the tasks' `seconds` are timings, which differ in every
// run of the same recipe. What holds the recordings to the engine is the shape of a reply, never
// its values (`example/integration_test/reply_shapes.dart`), and what holds the parsers to the
// recordings is the gate's tests, so a field the engine renamed fails a parser by name there.
// Nothing is written until every session has been answered whole, so a recording that fails leaves
// the fixtures as they were.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:craft_gate/craft_gate.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// The file in the fixtures that lists every recording.
const String indexFile = 'index.json';

/// How long the sender waits after the engine answered a mark, a line whose id is text: the
/// engine's tasks advance with time and not with calls, so a task one case started has ended by
/// the time the next case begins.
const Duration markPause = Duration(milliseconds: 400);

/// How long the engine may take to answer one line, and to end once its input is closed.
const Duration engineWait = Duration(minutes: 2);

/// The file a session's recipe imports by name, which sits in the folder the engine runs in.
const String tinyPicture = 'tiny.png';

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

List<int> _word(int value) => <int>[
  value >> 24 & 0xff,
  value >> 16 & 0xff,
  value >> 8 & 0xff,
  value & 0xff,
];

/// What the index holds of one recorded file: the numbers the gate's tests hold it to.
Map<String, Object?> entryOf(File file) {
  final Uint8List bytes = file.readAsBytesSync();
  return <String, Object?>{
    'file': p.basename(file.path),
    'lines': bytes.where((int byte) => byte == 0x0a).length,
    'bytes': bytes.length,
    'crc32': crc32Of(bytes),
    'sha256': sha256.convert(bytes).toString(),
  };
}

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
/// folder of its own that holds [tinyPicture] and a configuration folder of its own, so nothing of
/// the machine changes what it answers. Each line is sent once the one before was answered, and
/// after an answer to a mark the sender waits [pause]. Answers the engine's reply lines, one for
/// each step, exactly as it wrote them.
///
/// The engine is ended through its own handle only, and only when it does not end by itself within
/// [wait] of its input being closed.
Future<List<String>> replay(
  File program,
  List<String> steps, {
  Duration pause = markPause,
  Duration wait = engineWait,
}) async {
  for (int line = 0; line < steps.length; line++) {
    try {
      jsonDecode(steps[line]);
    } on FormatException {
      throw RecordingFailure('line ${line + 1} of the recipe is no JSON');
    }
  }
  final Directory work = Directory.systemTemp.createTempSync('record-');
  try {
    File(p.join(work.path, tinyPicture)).writeAsBytesSync(onePicture());
    final Process engine;
    try {
      engine = await Process.start(
        program.path,
        const <String>['mcp', '--empty'],
        workingDirectory: work.path,
        environment: <String, String>{
          'EFFECTCRAFT_CONFIG_DIR': p.join(work.path, 'config'),
        },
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
      for (final String step in steps) {
        engine.stdin.writeln(step);
        await engine.stdin.flush();
        final bool answered;
        try {
          answered = await replies.moveNext().timeout(wait);
        } on TimeoutException {
          engine.kill();
          throw RecordingFailure(
            'the engine gave no answer in ${wait.inSeconds} s to line '
            '${answers.length + 1}: $step',
          );
        }
        if (!answered) {
          throw RecordingFailure(
            'the engine ended after ${answers.length} of ${steps.length} '
            'lines${errors.isEmpty ? '' : ': ${errors.toString().trim()}'}',
          );
        }
        answers.add(replies.current);
        if (jsonDecode(step) case {'id': String _}) {
          await Future<void>.delayed(pause);
        }
      }
    } finally {
      await engine.stdin.close();
    }
    final int code = await engine.exitCode.timeout(
      wait,
      onTimeout: () {
        engine.kill();
        return -1;
      },
    );
    await replies.cancel();
    await drained;
    if (code != 0) {
      throw RecordingFailure(
        'the engine ended with exit code $code'
        '${errors.isEmpty ? '' : ': ${errors.toString().trim()}'}',
      );
    }
    return answers;
  } finally {
    work.deleteSync(recursive: true);
  }
}

/// Holds [replies], the lines the engine answered [steps] with, to what a recording is: a reply
/// for each line, with the line's own id, and no error. Throws a [RecordingFailure] naming the
/// session and the line otherwise.
void checkReplies(String session, List<String> steps, List<String> replies) {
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
    if (reply is! Map<String, Object?> ||
        step is! Map<String, Object?> ||
        reply['id'] != step['id']) {
      throw RecordingFailure('$where: the reply does not answer the line');
    }
    if (reply.containsKey('error')) {
      throw RecordingFailure(
        '$where: the engine refused the line: ${replies[index]}',
      );
    }
  }
}

/// Records every session the index of [fixtures] lists with [program], and writes the replies, the
/// index's numbers for them and the engine commit [engine] once every session has been answered
/// whole.
Future<void> record(
  File program,
  Directory fixtures,
  String engine, {
  Duration pause = markPause,
  Duration wait = engineWait,
}) async {
  final File indexAt = File(p.join(fixtures.path, indexFile));
  final Object? decoded;
  try {
    decoded = jsonDecode(indexAt.readAsStringSync());
  } on FormatException {
    throw RecordingFailure('${indexAt.path} is no JSON');
  } on FileSystemException catch (error) {
    throw RecordingFailure('${indexAt.path} cannot be read: ${error.message}');
  }
  if (decoded is! Map<String, Object?> ||
      decoded['sessions'] is! List<Object?>) {
    throw RecordingFailure('${indexAt.path} lists no sessions');
  }
  final Map<String, Object?> index = decoded;
  final List<Object?> sessions = index['sessions']! as List<Object?>;
  final Map<String, String> written = <String, String>{};
  for (final Object? listed in sessions) {
    if (listed case {
      'name': final String name,
      'steps': {'file': final String stepsFile},
      'replies': {'file': final String repliesFile},
    }) {
      final File recipe = File(p.join(fixtures.path, stepsFile));
      if (!recipe.existsSync()) {
        throw RecordingFailure(
          '${recipe.path}, the recipe of $name, is not there',
        );
      }
      final List<String> steps = recipe.readAsLinesSync();
      stdout.writeln('recording $name: ${steps.length} lines');
      final List<String> replies = await replay(
        program,
        steps,
        pause: pause,
        wait: wait,
      );
      checkReplies(name, steps, replies);
      written[repliesFile] = '${replies.join('\n')}\n';
    } else {
      throw RecordingFailure(
        '${indexAt.path} lists a session with no name or files',
      );
    }
  }
  for (final MapEntry<String, String> reply in written.entries) {
    _writeWhole(File(p.join(fixtures.path, reply.key)), reply.value);
  }
  for (final Object? listed in sessions) {
    final Map<String, Object?> session = listed! as Map<String, Object?>;
    final Map<String, Object?> replies =
        session['replies']! as Map<String, Object?>;
    session['replies'] = entryOf(
      File(p.join(fixtures.path, replies['file']! as String)),
    );
  }
  index['engine'] = engine;
  _writeWhole(indexAt, indexText(index));
}

/// Writes [text] into [file] whole: into a file beside it that is then renamed over it, so a file
/// is never seen half written.
void _writeWhole(File file, String text) {
  final File beside = File('${file.path}.writing')..writeAsStringSync(text);
  beside.renameSync(file.path);
}

Future<void> main(List<String> arguments) async {
  if (arguments.length != 2) {
    stderr.writeln(
      'usage: dart run tool/record_sessions.dart <built parent> '
      '<folder of the fixtures>',
    );
    exitCode = 64;
    return;
  }
  try {
    final Directory built = Directory(arguments.first);
    final Directory? repository = pinRepositoryFrom(
      Directory(p.dirname(p.dirname(Platform.script.toFilePath()))),
    );
    if (repository == null) {
      throw const RecordingFailure(
        'this tool lies in no repository with a parent.yaml',
      );
    }
    final File program = Parent.read(repository)
        .madePart(built, builtParentCommandLine);
    await record(program, Directory(arguments.last), engineCommitIn(built));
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
