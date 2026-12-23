import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart' show recordingIndex;
import 'package:effects_dart/effects_dart.dart' show ItemReference;
import 'package:effects_dart/src/generated/engine_tools.dart';
import 'package:flutter_test/flutter_test.dart';

/// The folder the recorded replies are in. Every opening of a fixture goes through it, here and
/// in the tests that name a fixture file: it is named to the package, so that a test run from
/// the example reads the same files as one run from the package.
final String fixtures = _packageRoot.resolve('test/fixtures').toFilePath();

/// The package's own folder, whichever folder the test was run from: the root pub resolved
/// `package:effects_dart` to for this checkout, read from the `package_config.json` pub writes
/// for the workspace. The walk up from wherever a test runs inside the checkout always reaches
/// that one file, so the folder a run started in never reaches the answer.
final Uri _packageRoot = _resolvePackageRoot();

Uri _resolvePackageRoot() {
  Directory folder = Directory.current;
  while (true) {
    final File config = File('${folder.path}/.dart_tool/package_config.json');
    if (config.existsSync()) {
      final Map<String, Object?> resolved =
          jsonDecode(config.readAsStringSync()) as Map<String, Object?>;
      for (final Object? entry in resolved['packages']! as List<Object?>) {
        final Map<String, Object?> package = entry! as Map<String, Object?>;
        if (package['name'] == 'effects_dart') {
          final String root = package['rootUri']! as String;
          return config.uri.resolve(root.endsWith('/') ? root : '$root/');
        }
      }
      throw TestFailure('${config.path} resolves no package effects_dart');
    }
    final Directory parent = folder.parent;
    if (parent.path == folder.path) {
      throw TestFailure(
        'no .dart_tool/package_config.json stands above '
        '${Directory.current.path}: run the test with flutter test',
      );
    }
    folder = parent;
  }
}

/// The recorded reply in the file [name] of the fixtures, without its `.json`, exactly as the
/// engine sent it.
String recorded(String name) => File('$fixtures/$name.json').readAsStringSync();

/// The index of the recordings.
Map<String, Object?> recordingsIndex() =>
    jsonDecode(File('$fixtures/$recordingIndex').readAsStringSync())
        as Map<String, Object?>;

/// The line the recipe sent that the single reply [name] answers, without its `.json`, as the
/// recipe holds it: the call whose reply that file is, with the id the recipe gave it.
String sentTo(String name) {
  final Map<String, Object?> index = recordingsIndex();
  Map<String, Object?> listed(String list, String key, Object? value) =>
      (index[list]! as List<Object?>).cast<Map<String, Object?>>().singleWhere(
        (Map<String, Object?> entry) => entry[key] == value,
      );
  final Map<String, Object?> single = listed('replies', 'file', '$name.json');
  final Map<String, Object?> recipe = listed(
    'recipes',
    'name',
    single['recipe'],
  );
  final String steps =
      (recipe['steps']! as Map<String, Object?>)['file']! as String;
  return File('$fixtures/$steps')
      .readAsLinesSync()[(single['line']! as int) - 1];
}

/// The ids of the state the history [line] stands at and of the one it was made from (`null` for
/// the first), found by the indexes the history names them with.
(String, String?) historyStates(String line) {
  final Map<String, Object?> history = jsonOf(line);
  final List<Map<String, Object?>> states =
      (history['states']! as List<Object?>).cast<Map<String, Object?>>();
  final Map<String, Object?> current = states[history['current']! as int];
  final Object? parent = current['parent'];
  return (
    current['id']! as String,
    parent == null ? null : states[parent as int]['id']! as String,
  );
}

/// The text a tool answered in [line], the reply line of one tool call.
String textOf(String line) {
  final Object? reply = jsonDecode(line);
  if (reply case {'result': {'content': [{'text': final String text}, ...]}}) {
    return text;
  }
  throw TestFailure('this is no reply line of a tool call: $line');
}

/// The JSON a tool answered in [line], the reply line of one tool call.
Map<String, Object?> jsonOf(String line) =>
    jsonDecode(textOf(line)) as Map<String, Object?>;

final RegExp _id = RegExp(r'^\{"id":\d+,');

/// [line], the reply line of one call, as the reply to the call a line gave the id [id]: the
/// same bytes after the id.
String reIdentified(String line, int id) => _id.hasMatch(line)
    ? line.replaceFirst(_id, '{"id":$id,')
    : throw TestFailure('this is no reply line of one call: $line');

/// [text] as the reply line of a tool call that answered it, written as the engine writes one.
String asToolResult(String text, {bool isError = false}) =>
    '{"id":0,"jsonrpc":"2.0","result":{"content":[{"text":${jsonEncode(text)},'
    '"type":"text"}],"isError":$isError}}';

/// [json] with the keys of every object in it in order, which is how the engine writes one.
Object? _inKeyOrder(Object? json) => switch (json) {
  final Map<String, Object?> object => <String, Object?>{
    for (final String key in object.keys.toList()..sort())
      key: _inKeyOrder(object[key]),
  },
  final List<Object?> list => list.map(_inKeyOrder).toList(),
  _ => json,
};

/// The reply line [line] with the JSON its tool answered changed by [change], and written again
/// as the engine writes it.
String changed(String line, void Function(Map<String, Object?> json) change) {
  final Map<String, Object?> json = jsonOf(line);
  change(json);
  return asToolResult(jsonEncode(_inKeyOrder(json)));
}

/// The key CraftBridge answers the project's identity under.
const String projectEpochKey = 'projectEpoch';

/// Whether CraftBridge answers the project's identity beside what [tool] answers: the two reads of
/// the state (`craftbridge-effects/src/mcp.rs` at the pin, `READS_STATE`).
bool answersProjectEpoch(String tool) =>
    tool == EngineTools.getState || tool == EngineTools.getProject;

/// [answer], what the engine's own command line wrote for a read of the state, as CraftBridge
/// answers it: the command line has no project identity to answer, and CraftBridge adds
/// `projectEpoch` beside what the engine wrote. It is [epoch] when one is given, and otherwise
/// the answer's own, or 1 when it holds none.
Map<String, Object?> withProjectEpoch(
  Map<String, Object?> answer, {
  int? epoch,
}) => <String, Object?>{
  ...answer,
  projectEpochKey: epoch ?? answer[projectEpochKey] ?? 1,
};

/// [line], the reply line of the engine's own command line to a call of [tool], as CraftBridge
/// answers it ([withProjectEpoch]). A reply of another tool and a refusal are left as they are.
String asBridgeAnswers(String tool, String line, {int? epoch}) {
  if (!answersProjectEpoch(tool)) {
    return line;
  }
  if (jsonDecode(line) case {'result': {'isError': true}}) {
    return line;
  }
  return changed(line, (Map<String, Object?> json) {
    json.addAll(withProjectEpoch(json, epoch: epoch));
  });
}

/// A stand-in engine fed recorded replies: it answers each tool call of a line with the reply line
/// a test gave it for that call, as one batch when the line is one.
final class RecordedEngine {
  final Map<String, String> _replies = <String, String>{};

  /// The identity of the project the stand-in answers its reads of the state with, as CraftBridge
  /// answers it: [replaceProject] gives it another.
  int projectEpoch = 1;

  /// Whether the stand-in answers as CraftBridge does, with the project's identity. A test of
  /// what the engine's own command line wrote, byte for byte, turns it off.
  bool asBridge = true;

  /// Replaces the project as the engine does when it opens a file, starts a project or reverts:
  /// every read of the state answers another identity from now on.
  void replaceProject() => projectEpoch++;

  /// The calls the stand-in was sent and has no reply for, which a test must leave empty.
  final List<String> unanswered = <String>[];

  static String _key(String tool, Map<String, Object?> arguments) =>
      '$tool ${jsonEncode(<String, Object?>{for (final String key in arguments.keys.toList()..sort()) key: arguments[key]})}';

  /// Answers every later call of [tool] with [arguments] with [line], a reply line of one call.
  void answers(String tool, Map<String, Object?> arguments, String line) =>
      _replies[_key(tool, arguments)] = line;

  /// Answers the read of the jobs with [line].
  void jobs(String line) => answers('command_run', <String, Object?>{
    'id': 'jobs.list',
    'params': <String, Object?>{},
  }, line);

  /// Answers the read of the editor's state with [line].
  void state(String line) => answers('get_state', <String, Object?>{}, line);

  /// Answers the read of the history with [line].
  void history(String line) => answers('history', <String, Object?>{}, line);

  /// Answers the read of the project with [line].
  void project(String line) =>
      answers('get_project', <String, Object?>{}, line);

  /// Answers the read of the composition [line] is the reply of, by the id it holds, or of [id]
  /// when [line] is no composition's reply.
  void composition(String line, {int? id}) => answers(
    'get_comp',
    <String, Object?>{'comp': id ?? jsonOf(line)['id']},
    line,
  );

  /// Answers the read, [depth] groups deep, of the property tree of the layer [line] is the reply
  /// of, by the id it holds, or of [id] when given, in the composition [comp].
  void layer(String line, {required int comp, required int depth, int? id}) =>
      answers('get_layer', <String, Object?>{
        'comp': comp,
        'layer': ItemReference.id(id ?? jsonOf(line)['id']! as int),
        'depth': depth,
      }, line);

  /// Answers the read of the property at [path] of the layer [line] names, or of [layer] when
  /// given, in the composition [comp].
  void property(
    String line, {
    required int comp,
    required String path,
    int? layer,
  }) => answers('get_property', <String, Object?>{
    'comp': comp,
    'layer': ItemReference.id(layer ?? jsonOf(line)['layer']! as int),
    'path': path,
  }, line);

  /// What the stand-in answers [line] with: the reply to its one call, or to each call of its
  /// batch in order, each with the id the line gave it.
  String answer(String line) {
    final Object? message = jsonDecode(line);
    return message is List<Object?>
        ? '[${message.map(_answerTo).join(',')}]'
        : _answerTo(message);
  }

  String _answerTo(Object? call) {
    if (call case {
      'id': final int id,
      'method': 'tools/call',
      'params': {
        'name': final String tool,
        'arguments': final Map<String, Object?> arguments,
      },
    }) {
      final String key = _key(tool, arguments);
      final String? reply = _replies[key];
      if (reply != null) {
        return reIdentified(
          asBridge ? asBridgeAnswers(tool, reply, epoch: projectEpoch) : reply,
          id,
        );
      }
      unanswered.add(key);
      return '{"id":$id,"jsonrpc":"2.0","error":{"code":-32602,'
          '"message":"the stand-in has no reply for $tool"}}';
    }
    throw TestFailure('the stand-in was sent what is no tool call: $call');
  }
}
