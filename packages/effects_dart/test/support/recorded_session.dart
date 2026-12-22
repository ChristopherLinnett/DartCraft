// A recorded session of the engine's own command line, replayed: the stand-in the controllers'
// tests run over. It answers each call with the line the engine answered it with, at the point of
// the session the call was made at, and refuses a call the recording does not hold next. A call the
// engine refused it throws as the typed error the SDKs throw, of the kind and in the sentence the
// parent's host command line answered it with, which the recording holds beside the session.

import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/json_value.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/recorded_commands.dart' show Refusal;
import '../../example/integration_test/refusal_kind.dart';
import '../../tool/record_sessions.dart' show refusalsKey;
import 'reads.dart';
import 'recorded_engine.dart';
import 'recording_transport.dart';
import 'sent_params.dart';

/// The tools whose calls only read, which a round's line makes.
const Set<String> _readingTools = <String>{
  'get_state',
  'history',
  'get_project',
  'get_comp',
  'get_layer',
  'get_property',
};

/// The tool a recipe runs a command through, and the one command a round reads with.
const String _commandTool = 'command_run';
const String _jobsCommand = 'jobs.list';

/// One line of a session: what was sent and what the engine answered.
final class SessionLine {
  SessionLine._(this.number, this.sent, String answered, this.refusal)
    : reply = asBridgeAnswers(_toolOf(sent), answered);

  static String _toolOf(Map<String, Object?> sent) => switch (sent) {
    {'params': {'name': final String name}} => name,
    _ => '',
  };

  /// The line's number in the session's files, from one.
  final int number;

  /// The message that was sent, decoded.
  final Map<String, Object?> sent;

  /// The line the engine answered, as it wrote it and CraftBridge answers it.
  final String reply;

  /// The name the line marks, `case: …` or `setup: …`, or `null` for a line that is a call.
  String? get mark => switch (sent) {
    {'method': 'ping', 'id': final String name} => name,
    _ => null,
  };

  /// The tool the line calls.
  String get tool => switch (sent) {
    {'params': {'name': final String name}} => name,
    _ => throw TestFailure('line $number of the session calls no tool'),
  };

  /// The arguments the tool is called with.
  Map<String, Object?> get arguments => switch (sent) {
    {'params': {'arguments': final Map<String, Object?> arguments}} =>
      arguments,
    _ => throw TestFailure('line $number of the session calls no tool'),
  };

  /// Whether the line only reads: a call a round makes.
  bool get isRead =>
      mark == null &&
      (_readingTools.contains(tool) ||
          (tool == _commandTool && arguments['id'] == _jobsCommand));

  /// The id of the command the line runs, or `null` for a line that runs none.
  String? get command => mark == null && tool == _commandTool && !isRead
      ? arguments['id']! as String
      : null;

  /// The parameters the line's command is run with.
  Object? get commandParams => arguments['params'];

  /// The text the tool answered.
  String get text => textOf(reply);

  /// Whether the tool answered that it failed.
  bool get isRefusal => switch (jsonDecode(reply)) {
    {'result': {'isError': final bool isError}} => isError,
    _ => throw TestFailure('line $number of the session was not answered'),
  };

  /// How the SDKs refuse the line's command, as the parent's host command line answered it, for a
  /// command the engine refused; `null` for every other line.
  final Refusal? refusal;
}

/// Matches the typed error [session] threw for the command it answered last: of the kind and in
/// the sentence its recording holds for that line, as [refusalKind] names a typed error's kind.
/// What a recorded refusal is held by in a test, read from the recording when the error comes, so
/// no test writes the kind or the words of a refusal itself.
Matcher refusedAsRecorded(RecordedSession session) =>
    _RefusedAsRecorded(session);

final class _RefusedAsRecorded extends Matcher {
  const _RefusedAsRecorded(this.session);

  final RecordedSession session;

  /// The refusal the recording holds for the command the session answered last.
  Refusal? get _recorded => session.answered.lastOrNull?.line.refusal;

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    final Refusal? recorded = _recorded;
    return item is CraftException &&
        recorded != null &&
        refusalKind(item) == recorded.kind &&
        item.message == recorded.message;
  }

  @override
  Description describe(Description description) => description.add(
    'the refusal the session ${session.name} recorded for its last command: '
    '${_recorded ?? 'none'}',
  );

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) => mismatchDescription.add(
    item is CraftException ? 'is ${asRefusal(item)}' : 'is no typed error',
  );
}

/// The line the engine answered the first command of the case [name] of the session [session]
/// with: a reply line of the tool that ran it, which a named change takes and gives back.
String recordedAnswer(String session, String name) {
  final RecordedSession recording = RecordedSession(session)..open(name);
  return recording.lines
      .firstWhere((SessionLine line) => line.command != null)
      .reply;
}

/// The reply line of the [nth] call of [tool] in the case [name] of the session [session], counted
/// from 0, or of the first read that ends the case's first block when none is named.
String recordedAnswerOfCase(
  String session,
  String name, {
  String tool = 'history',
  int nth = 0,
}) {
  final RecordedSession recording = RecordedSession(session)..open(name);
  return recording.lines
      .where((SessionLine line) => line.tool == tool)
      .elementAt(nth)
      .reply;
}

/// The reply line of the [index]th read of the jobs in the case [name] of the session [session]:
/// the line a round reads with, counted from 0 in the order the case holds them.
String recordedJobs(String session, String name, [int index = 0]) {
  final RecordedSession recording = RecordedSession(session)..open(name);
  return recording.lines
      .where(
        (SessionLine line) =>
            line.isRead && line.arguments['id'] == _jobsCommand,
      )
      .elementAt(index)
      .reply;
}

/// What the bridge's `exec` answers for [line], the reply line of the tool that ran a command:
/// the JSON its text holds.
Object? asExecReply(String line) => jsonDecode(textOf(line));

/// One command a session answered: what the controller sent and the line that answered it.
typedef Answered = ({String command, Object? params, SessionLine line});

/// A recorded session, replayed case by case.
///
/// ```dart
/// final RecordedSession session = RecordedSession('ct.timeline')..open('move by');
/// final EffectsDocument document = EffectsDocument(session.transport);
/// ```
///
/// A case is the lines from its mark to the next one: what a round reads, the commands a
/// controller sends and, after each, what a round reads then. The stand-in answers a round with
/// the reads recorded at the point the session has reached, and a command only with the next
/// command the case recorded, which must be the same command with the same parameters. Whatever
/// else is sent fails the test.
final class RecordedSession {
  /// The session whose files are `<name>.steps.jsonl` and `<name>.replies.jsonl`.
  RecordedSession(this.name) : _lines = _load(name) {
    transport = RecordingTransport(
      answerRequest: _answerRequest,
      answerLine: (String line) => _engine.answer(line),
    );
  }

  /// The session's name.
  final String name;

  final List<SessionLine> _lines;

  /// The transport a document is given: it answers from the recording, and records what it is
  /// sent as any stand-in does.
  late final RecordingTransport transport;

  /// The commands the session has answered, in order.
  final List<Answered> answered = <Answered>[];

  /// The reads that were asked for and that the recording does not hold at the point they were
  /// asked at, which a test must leave empty.
  final List<String> unanswered = <String>[];

  /// The keys of undo steps a controller made, by the key the recipe wrote in their place.
  final Map<String, String> _stepKeys = <String, String>{};

  RecordedEngine _engine = RecordedEngine();

  /// The line the next command must be found at or after, and the line the case ends before.
  int _next = 0;
  int _end = 0;

  static final Map<String, List<SessionLine>> _loaded =
      <String, List<SessionLine>>{};

  static List<SessionLine> _load(String name) => _loaded[name] ??= () {
    final List<String> steps = File('$fixtures/$name.steps.jsonl')
        .readAsLinesSync();
    final List<String> replies = File('$fixtures/$name.replies.jsonl')
        .readAsLinesSync();
    if (steps.length != replies.length) {
      throw TestFailure('the session $name has not a reply for each step');
    }
    final Map<int, Refusal> refusals = _refusalsOf(name);
    final List<SessionLine> lines = List<SessionLine>.unmodifiable(
      <SessionLine>[
        for (int index = 0; index < steps.length; index++)
          SessionLine._(
            index + 1,
            jsonDecode(steps[index]) as Map<String, Object?>,
            replies[index],
            refusals.remove(index + 1),
          ),
      ],
    );
    // A command the engine refused is thrown as the SDKs refuse it, so each needs the refusal the
    // parent's host command line gave it, and no other line has one.
    for (final SessionLine line in lines) {
      final bool refusedCommand = line.command != null && line.isRefusal;
      if (refusedCommand != (line.refusal != null)) {
        throw TestFailure(
          refusedCommand
              ? 'line ${line.number} of the session $name runs a command the engine refused, '
                    'and the recordings hold no refusal of the SDKs for it: record the session '
                    'again with tool/record_sessions.dart'
              : 'the recordings hold a refusal of the SDKs for line ${line.number} of the '
                    'session $name, which runs no command the engine refused',
        );
      }
    }
    if (refusals.isNotEmpty) {
      throw TestFailure(
        'the recordings hold a refusal of the SDKs for lines the session $name does not hold: '
        '${refusals.keys.join(', ')}',
      );
    }
    return lines;
  }();

  /// The refusals the index lists for the session [name], by the line each is of, read as the
  /// recorder writes them ([refusalsKey]).
  static Map<int, Refusal> _refusalsOf(String name) {
    final Object? entry = (recordingsIndex()['sessions']! as List<Object?>)
        .firstWhere(
          (Object? session) => session is Map && session['name'] == name,
          orElse: () =>
              throw TestFailure('the recordings list no session $name'),
        );
    final Map<int, Refusal> refusals = <int, Refusal>{};
    for (final Object? listed
        in (entry! as Map<String, Object?>)[refusalsKey] as List<Object?>? ??
            const <Object?>[]) {
      if (listed
          case {
            'line': final int line,
            Refusal.answerKey: final Object? refused,
          }
          when Refusal.fromJson(refused) != null) {
        refusals[line] = Refusal.fromJson(refused)!;
      } else {
        throw TestFailure(
          'the recordings list a refusal of the session $name that is no line and refusal: '
          '$listed',
        );
      }
    }
    return refusals;
  }

  /// Every line of the session, its marks among them, in the order it was recorded.
  List<SessionLine> get everyLine => _lines;

  /// The names of the session's cases, in order.
  List<String> get cases => <String>[
    for (final SessionLine line in _lines)
      if (line.mark case final String mark when mark.startsWith(_caseMark))
        mark.substring(_caseMark.length),
  ];

  static const String _caseMark = 'case: ';

  /// Places the session at the start of the case [name]: a document made now reads the state the
  /// engine was in there.
  void open(String name) {
    final int mark = _lines.indexWhere(
      (SessionLine line) => line.mark == '$_caseMark$name',
    );
    if (mark < 0) {
      throw TestFailure('the session ${this.name} has no case "$name"');
    }
    final int end = _lines.indexWhere(
      (SessionLine line) => line.mark != null,
      mark + 1,
    );
    _firstOfCase = mark + 1;
    _next = _firstOfCase;
    _end = end < 0 ? _lines.length : end;
    _readFrom(_next);
  }

  /// The lines of the case that is open, its mark left out.
  List<SessionLine> get lines => _lines.sublist(_firstOfCase, _end);

  int _firstOfCase = 0;

  /// What the engine answered [read] with at the point the session has reached: the recorded
  /// reply, as the read's own parser reads it.
  R engineSays<R extends Object>(DocumentRead<R> read) {
    final String key = _keyOf(read.tool, read.arguments);
    for (int index = _blockStart; index < _blockEnd; index++) {
      final SessionLine line = _lines[index];
      if (_keyOf(line.tool, line.arguments) == key) {
        return parse(read, line.reply);
      }
    }
    throw TestFailure('the session holds no ${read.tool} at this point');
  }

  /// Fails unless the case's commands were all sent and every read was answered.
  void expectDone() {
    expect(unanswered..addAll(_engine.unanswered), isEmpty);
    expect(
      <String>[
        for (int index = _next; index < _end; index++)
          if (_lines[index].command case final String command) command,
      ],
      isEmpty,
      reason: 'commands the case recorded and nothing sent',
    );
  }

  int _blockStart = 0;
  int _blockEnd = 0;

  static String _keyOf(String tool, Map<String, Object?> arguments) =>
      '$tool ${jsonEncode(<String, Object?>{for (final String key in arguments.keys.toList()..sort()) key: arguments[key]})}';

  /// Makes the reads recorded from the line at [start] on, up to the next command, the ones a
  /// round is answered with.
  void _readFrom(int start) {
    unanswered.addAll(_engine.unanswered);
    _engine = RecordedEngine();
    int index = start;
    while (index < _end && _lines[index].isRead) {
      final SessionLine line = _lines[index];
      _engine.answers(line.tool, line.arguments, line.reply);
      index++;
    }
    _blockStart = start;
    _blockEnd = index;
  }

  Object? _answerRequest(String method, Map<String, Object?> params) {
    if (method != EngineMethods.exec) {
      throw TestFailure(
        'the session answers `exec` alone, and was sent $method',
      );
    }
    final Object? sent = jsonDecode(jsonEncode(params));
    final String command = switch (sent) {
      {'command': final String command} => command,
      _ => throw TestFailure('this is no command: $sent'),
    };
    final Object? sentParams = (sent as Map<String, Object?>)['params'];
    int index = _next;
    while (index < _end && _lines[index].isRead) {
      index++;
    }
    if (index >= _end) {
      throw TestFailure(
        'the case holds no more commands, and was sent $command $sentParams',
      );
    }
    final SessionLine line = _lines[index];
    final Object? asRecorded = _withRecordedStepKey(
      command,
      sentParams,
      line.commandParams,
    );
    if (line.command != command ||
        !jsonEquals(asRecorded, line.commandParams)) {
      throw TestFailure(
        'line ${line.number} of the session $name is '
        '${line.command} ${jsonEncode(line.commandParams)}, and the controller sent '
        '$command ${jsonEncode(sentParams)}',
      );
    }
    answered.add((command: command, params: sentParams, line: line));
    _next = index + 1;
    _readFrom(_next);
    if (line.refusal case final Refusal refusal) {
      throw typedRefusal(refusal, command);
    }
    return jsonDecode(line.text);
  }

  /// [params], what [command] was sent with, with the key of the undo step a controller made up
  /// replaced by the one the recipe wrote for the same step in [written], the parameters themselves
  /// or each step of the engine's batch: a controller's key is new for every gesture, and a
  /// recipe's is fixed. One key of a controller stands for one key of the recipe, and never for two.
  Object? _withRecordedStepKey(
    String command,
    Object? params,
    Object? written,
  ) {
    if (params is! Map<String, Object?> || written is! Map<String, Object?>) {
      return params;
    }
    final SentParams sent = SentParams(params);
    final SentParams recorded = SentParams(written);
    if (command == EngineCommandIds.engineBatch) {
      if ((sent[EngineBatchKeys.steps], recorded[EngineBatchKeys.steps])
          case (final List<Object?> steps, final List<Object?> recordedSteps)
          when steps.length == recordedSteps.length) {
        return <String, Object?>{
          ...sent,
          EngineBatchKeys.steps: <Object?>[
            for (int at = 0; at < steps.length; at++)
              switch ((steps[at], recordedSteps[at])) {
                (
                  {
                        ExecMethodKeys.command: final String stepCommand,
                        ExecMethodKeys.params: final Object? stepParams,
                      } &&
                      final Map<String, Object?> step,
                  {ExecMethodKeys.params: final Object? writtenParams},
                ) =>
                  <String, Object?>{
                    ...step,
                    ExecMethodKeys.params: _withRecordedStepKey(
                      stepCommand,
                      stepParams,
                      writtenParams,
                    ),
                  },
                (final Object? step, _) => step,
              },
          ],
        };
      }
      return params;
    }
    final (String, Object?)? step = undoStepIn(command, sent);
    if (step == null) return params;
    final (String merge, Object? made) = step;
    if (made is! String) return params;
    final Object? key = undoStepIn(command, recorded)?.$2;
    if (key is String &&
        !_stepKeys.containsKey(made) &&
        !_stepKeys.containsValue(key)) {
      _stepKeys[made] = key;
    }
    return <String, Object?>{...sent, merge: _stepKeys[made] ?? made};
  }
}
