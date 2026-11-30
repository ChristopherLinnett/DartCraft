// The command of the recordings `tool/gate.yaml` registers: it makes the replies of the seven
// recorded sessions of `test/fixtures` again, and the single replies of its `index.json`, by
// sending each session's and each recipe's lines to the engine's own command line,
// `effectcraft-cli mcp --empty`, the one the built parent holds, and writes the replies with the
// commit of the engine into the fixtures' `index.json`. A single reply is one line of a recipe's
// answers, and a recipe is a session that keeps only those: it makes the scene the reply is read in
// and does not keep the rest of what the engine answered.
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
// Nothing is written until every session and every recipe has been answered whole, so a recording
// that fails leaves the fixtures as they were.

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

/// The wait after the answer to a mark, which [replay] takes from its caller so that a test counts
/// the waits and never times them.
typedef MarkPause = Future<void> Function();

/// The wait the recordings make after the answer to a mark: [markPause] of the clock.
Future<void> waitAfterMark() => Future<void>.delayed(markPause);

/// How long the engine may take to answer one line, and to end once its input is closed.
const Duration engineWait = Duration(minutes: 2);

/// The file a session's recipe imports by name, which sits in the folder the engine runs in.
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
/// folder of its own that holds [tinyPicture], each of [pictures] and a configuration folder of its
/// own, so nothing of the machine changes what it answers. Each line is sent once the one before
/// was answered, and after an answer to a mark the sender calls [pause] and waits for it. Answers
/// the engine's reply lines, one for each step, exactly as it wrote them.
///
/// The engine is ended through its own handle only, and only when it does not end by itself within
/// [wait] of its input being closed.
Future<List<String>> replay(
  File program,
  List<String> steps, {
  List<String> pictures = const <String>[],
  MarkPause pause = waitAfterMark,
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
    for (final String picture in <String>[tinyPicture, ...pictures]) {
      putPicture(File(p.join(work.path, picture)));
    }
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
          // The engine's answers have ended, and it may not have: it is ended as it is at the end of a
          // recording, and what it complained of can still be on its way until then.
          await engine.stdin.close();
          await _endsWithin(engine, wait);
          await drained.timeout(wait, onTimeout: () {});
          throw RecordingFailure(
            'the engine ended after ${answers.length} of ${steps.length} '
            'lines${errors.isEmpty ? '' : ': ${errors.toString().trim()}'}',
          );
        }
        answers.add(replies.current);
        if (jsonDecode(step) case {'id': String _}) {
          await pause();
        }
      }
    } finally {
      await engine.stdin.close();
    }
    final int code = await _endsWithin(engine, wait);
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

/// What the index lists of a session or of a recipe: which of the two it is, its name, the lines
/// the engine is sent, the pictures they import and those of them whose call the engine refuses.
typedef _Listed = ({
  String kind,
  String name,
  List<String> steps,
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
      steps: recipe.readAsLinesSync(),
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

/// Records every session and every recipe the index of [fixtures] lists with [program], and
/// writes the sessions' replies, the single replies each recipe's answers hold, the index's
/// numbers for them and the engine commit [engine] once everything has been answered whole. The
/// index and every file of lines it names are read before anything is sent.
Future<void> record(
  File program,
  Directory fixtures,
  String engine, {
  MarkPause pause = waitAfterMark,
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

  final Map<String, String> written = <String, String>{
    for (final MapEntry<String, _Listed> session in sessions.entries)
      session.key: '${(await answersTo(session.value)).join('\n')}\n',
  };
  final Map<String, List<String>> answers = <String, List<String>>{
    for (final _Listed recipe in recipes.values)
      recipe.name: await answersTo(recipe),
  };
  for (final (:String file, :String recipe, :int line) in singles) {
    written[file] = answers[recipe]![line - 1];
  }
  for (final MapEntry<String, String> reply in written.entries) {
    _writeWhole(File(p.join(fixtures.path, reply.key)), reply.value);
  }
  for (final Map<String, Object?> session in sessionEntries) {
    session['replies'] = entryOf(
      File(p.join(fixtures.path, _repliesFileOf(session))),
    );
  }
  for (final Map<String, Object?> single in singleEntries) {
    final Map<String, Object?> numbers = entryOf(
      File(p.join(fixtures.path, single['file']! as String)),
    );
    single
      ..['bytes'] = numbers['bytes']
      ..['crc32'] = numbers['crc32']
      ..['sha256'] = numbers['sha256'];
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
