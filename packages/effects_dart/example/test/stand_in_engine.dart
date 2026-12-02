// The engine the example's own tests call in place of a real one.

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';

import '../../test/support/engine_life.dart';
import '../../test/support/mcp_json.dart';

/// A stand-in for an engine: it keeps what each call sends, as the text an
/// encoder writes, and answers it as it was made to.
final class StandInEngine implements EngineTransport {
  /// An engine that answers each request with what [answer] answers it with,
  /// and refuses it with what that throws, and each tool of a document's round
  /// with what [tools] answers it with when it is given.
  ///
  /// Its engine's start, end, jobs and frames are kept in [life] and answered
  /// through the one helpers every stand-in answers them through; a test that
  /// holds one gives the same [life] to ask what was asked of it.
  StandInEngine(this.answer, {this.tools, EngineLife? life})
    : life = life ?? EngineLife();

  /// What a request is answered with.
  final FutureOr<Object?> Function(String method, Map<String, Object?> params)
  answer;

  /// What a tool of a round's line is answered with, as the JSON the tool
  /// answers: a round reads what a document shows, and a stand-in that answers
  /// none leaves every slice with the failure of its read. What it throws is
  /// the tool's own failure, in those words.
  final FutureOr<Object?> Function(String tool, Map<String, Object?> arguments)?
  tools;

  /// What the engine was asked of its start and end, its jobs and its frames.
  final EngineLife life;

  /// When given, what the answer to this engine's recovery fails with: a test that wants to know
  /// what its caller does when the engine will not say what its start found gives this and asks.
  CraftException? recoveryFault;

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

  // The start of a job, a frame, the engine's start report and its end are answered through the
  // one helpers every stand-in transport answers them through, which the package's tests hold.
  @override
  Future<EngineJob> startJob(String method, Map<String, Object?> params) =>
      answerStartJob(life, method, params);

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      answerFrame(life, params, layout);

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      answerFrameImage(life, params);

  @override
  Future<Recovery> recovery() => answerRecovery(life, failure: recoveryFault);

  @override
  Future<void> shutDown() => answerShutDown(life);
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
/// Its states lie on one working line, in the order they were made, and the first is `Original`.
final class StandInHistory {
  /// A history whose states are called [labels], the document being in the last of them.
  StandInHistory(List<String> labels)
    : _line = List<String>.of(labels),
      _current = labels.length - 1;

  final List<String> _line;
  int _current;

  /// The index of the state the document is in.
  int get current => _current;

  /// What the engine's `history` tool answers.
  Map<String, Object?> get listing => <String, Object?>{
    'branches': 0,
    'current': _current,
    'states': <Object?>[
      for (int index = 0; index < _line.length; index++)
        <String, Object?>{
          'current': index == _current,
          'depth': 0,
          'future': index > _current,
          'id': 's$index',
          'index': index,
          'label': _line[index],
          'line': true,
          'parent': index == 0 ? null : index - 1,
        },
    ],
  };

  /// What an edit that is called [label] does: it makes a state after the current one, and what lay
  /// ahead of it is gone.
  void edit(String label) {
    _line
      ..removeRange(_current + 1, _line.length)
      ..add(label);
    _current++;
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
        if (_current == 0) throw refused(command, 'nothing to undo');
        return <String, Object?>{'undone': _line[_current--]};
      case EngineCommandIds.editRedo:
        if (_current == _line.length - 1) {
          throw refused(command, 'nothing to redo');
        }
        return <String, Object?>{'redone': _line[++_current]};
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
