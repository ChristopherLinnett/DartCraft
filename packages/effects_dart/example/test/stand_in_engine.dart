// The engine the example's own tests call in place of a real one.

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';

import '../../test/support/mcp_json.dart';

/// A stand-in for an engine: it keeps what each call sends, as the text an
/// encoder writes, and answers it as it was made to.
final class StandInEngine implements EngineTransport {
  /// An engine that answers each request with what [answer] answers it with,
  /// and refuses it with what that throws, and each tool of a document's round
  /// with what [tools] answers it with when it is given.
  StandInEngine(this.answer, {this.tools});

  /// What a request is answered with.
  final FutureOr<Object?> Function(String method, Map<String, Object?> params)
  answer;

  /// What a tool of a round's line is answered with, as the JSON the tool
  /// answers: a round reads what a document shows, and a stand-in that answers
  /// none leaves every slice with the failure of its read. What it throws is
  /// the tool's own failure, in those words.
  final FutureOr<Object?> Function(String tool, Map<String, Object?> arguments)?
  tools;

  /// What each request sent, in order.
  final List<String> sent = <String>[];

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    sent.add('$method ${jsonEncode(params)}');
    return answer(method, params);
  }

  // A round's line is answered through [tools], with the envelope the engine
  // writes, and a stand-in with none answers no line. The line is read by the
  // one helper every stand-in transport answers through, which the package's
  // tests hold.
  @override
  Future<String?> mcp(String line) async {
    final FutureOr<Object?> Function(String, Map<String, Object?>)? answering =
        tools;
    if (answering == null) return null;
    sent.add('mcp $line');
    final List<Object?> reply = <Object?>[];
    for (final Object? call in jsonDecode(line) as List<Object?>) {
      final Map<String, Object?> request = call! as Map<String, Object?>;
      final Map<String, Object?> params =
          request['params']! as Map<String, Object?>;
      Map<String, Object?> result(String text, {required bool isError}) =>
          <String, Object?>{
            'jsonrpc': '2.0',
            'id': request['id'],
            'result': <String, Object?>{
              'content': <Object?>[
                <String, Object?>{'type': 'text', 'text': text},
              ],
              'isError': isError,
            },
          };
      try {
        reply.add(
          result(
            jsonEncode(
              await answering(
                params['name']! as String,
                params['arguments']! as Map<String, Object?>,
              ),
            ),
            isError: false,
          ),
        );
      } on StandInRefusal catch (refusal) {
        reply.add(result(refusal.words, isError: true));
      }
    }
    return jsonEncode(reply);
  }

  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => answerMcpJson(mcp, message, thenParse: thenParse);

  @override
  Future<EngineJob> startJob(String method, Map<String, Object?> params) =>
      throw UnimplementedError();

  @override
  Future<FrameData> frameBytes(Map<String, Object?> params) =>
      throw UnimplementedError();

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      throw UnimplementedError();

  @override
  Future<Recovery> recovery() => throw UnimplementedError();

  @override
  Future<void> shutDown() => throw UnimplementedError();
}

/// What a tool of the stand-in refuses with, in the words the engine gives.
final class StandInRefusal implements Exception {
  /// A refusal in [words].
  const StandInRefusal(this.words);

  /// What the tool answers as its failure.
  final String words;
}

/// The undo history of an engine, as a stand-in keeps it: what the engine's `history` tool lists, and
/// what its `edit.undo`, `edit.redo` and `edit.history.goto` do to it.
///
/// The states on the working line lie in the order they were made, and the first is `Original`. What
/// an edit after an undo leaves behind is kept as a branch, listed after the line and deeper than it,
/// exactly as the engine lists it: the new state takes the place the undone one held and may be
/// called exactly what it was called, which is why a place and a label name a place and not a step.
final class StandInHistory {
  /// A history whose states are called [labels], the document being in the last of them.
  StandInHistory(List<String> labels)
    : _line = List<String>.of(labels),
      _current = labels.length - 1;

  final List<String> _line;

  /// The states an edit after an undo left behind, in the order the engine lists them: the
  /// history keeps them as one branch.
  final List<String> _left = <String>[];

  int _current;

  /// What the engine's `history` tool answers.
  Map<String, Object?> get listing => <String, Object?>{
    'branches': _left.isEmpty ? 0 : 1,
    'current': _current,
    'states': <Object?>[
      for (int index = 0; index < _line.length; index++)
        _state(
          index: index,
          label: _line[index],
          depth: 0,
          line: true,
          future: index > _current,
        ),
      for (int index = 0; index < _left.length; index++)
        _state(
          index: _line.length + index,
          label: _left[index],
          depth: 1,
          line: false,
          future: false,
        ),
    ],
  };

  Map<String, Object?> _state({
    required int index,
    required String label,
    required int depth,
    required bool line,
    required bool future,
  }) => <String, Object?>{
    'current': line && index == _current,
    'depth': depth,
    'future': future,
    'id': 's$index',
    'index': index,
    'label': label,
    'line': line,
    'parent': index == 0 ? null : index - 1,
  };

  /// What an edit that is called [label] does: it makes a state after the current one, and what
  /// lay ahead of it is left behind, as the engine leaves it, as a branch it keeps.
  void edit(String label) {
    if (_current < _line.length - 1) {
      _left.addAll(_line.sublist(_current + 1));
      _line.removeRange(_current + 1, _line.length);
    }
    _line.add(label);
    _current++;
  }

  /// What an undo does: the document steps back along the line, and what it stepped over stays.
  void undo() {
    if (_current == 0) {
      throw refused(EngineCommandIds.editUndo, 'nothing to undo');
    }
    _current--;
  }

  /// What a redo does: the document steps forward again over what an undo stepped over, the line
  /// being as it was while nothing was edited in between.
  void redo() {
    if (_current == _line.length - 1) {
      throw refused(EngineCommandIds.editRedo, 'nothing to redo');
    }
    _current++;
  }

  /// What opening the project again from its file does: the history begins again, in one state
  /// called `Original`, in a project found at the very path the one it replaced stood at. The
  /// states the last project made are not listed at all, and no place of them means what it meant.
  void startedAnew() {
    _line
      ..clear()
      ..add('Original');
    _left.clear();
    _current = 0;
  }

  /// What the engine's tool [name] answers, as `tools` of a [StandInEngine] asks it.
  Object? tool(String name, Map<String, Object?> arguments) => switch (name) {
    EngineTools.history => listing,
    EngineTools.commandRun => const <String, Object?>{
      'running': <Object?>[],
      'finished': <Object?>[],
    },
    _ => throw StandInRefusal('no tool called $name'),
  };

  /// What a request of the engine's `exec` that runs [command] with [params] answers, or `null` for
  /// a command that is none of the history's.
  Object? command(String command, Map<String, Object?> params) {
    switch (command) {
      case EngineCommandIds.editUndo:
        if (_current == 0) {
          throw refused(EngineCommandIds.editUndo, 'nothing to undo');
        }
        // The engine answers the step it took back, not the state it arrived at.
        final String taken = _line[_current];
        undo();
        return <String, Object?>{'undone': taken};
      case EngineCommandIds.editRedo:
        if (_current == _line.length - 1) {
          throw refused(EngineCommandIds.editRedo, 'nothing to redo');
        }
        final String coming = _line[_current + 1];
        redo();
        return <String, Object?>{'redone': coming};
      case EngineCommandIds.editHistoryGoto:
        _current = params['index']! as int;
        return <String, Object?>{'label': _line[_current]};
    }
    return null;
  }

  /// The stand-in's one refusal of [command], made in [reason]: what it throws for a command
  /// it will not take now, and what its callers may hold an answer to without copying it.
  static CommandFailedException refused(String command, String reason) {
    final String words =
        'command `$command` is not available right now: $reason';
    return CommandFailedException(command, words, message: '$command: $words');
  }
}
