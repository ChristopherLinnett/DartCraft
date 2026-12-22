// The one reading of the recorded session the inspector's scene is: each line of the session's
// steps file beside the line of its replies file that answers it, the round's reads and the calls
// apart, for the scene built from the reads and the test that holds it to the calls.

import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';

import '../../test/support/sent_params.dart';

/// The name the session of the inspector's scene goes by in the fixtures.
const String inspectorSession = 'ed.inspector';

/// The fixtures folder, reached from the example the way `stand_in_engine.dart` reaches the
/// package's own support: the package's `test/fixtures`, one folder up from the example, which is
/// where its tests run.
const String _fixtures = '../test/fixtures';

/// The tools a round reads with, and the one command it reads through: what a session line asks of
/// these is a read, and what it asks beside them is a call.
const Set<String> _readingTools = <String>{
  EngineTools.getState,
  EngineTools.history,
  EngineTools.getProject,
  EngineTools.getComp,
  EngineTools.getLayer,
  EngineTools.getProperty,
};
const Set<String> _readingCommands = <String>{
  EngineCommandIds.jobsList,
  EngineCommandIds.effectList,
};

/// One line of the recorded session: what was sent to the engine, and what it answered.
final class SessionLine {
  SessionLine(this.number, this.step, this.reply);

  /// Where the line stands in both files, from one — which is the id it was sent with, a mark aside.
  final int number;

  /// The line the engine was sent, as the session's steps file writes it.
  final Map<String, Object?> step;

  /// The line the engine answered, as its replies file writes it.
  final Map<String, Object?> reply;

  /// The line's mark, when it is one: a `setup:` or `case:` line, which changes nothing and asks
  /// the engine only to wait.
  String? get mark => step['id'] is String ? step['id']! as String : null;

  /// The tool the line calls the engine through.
  String get tool =>
      (step['params']! as Map<String, Object?>)['name']! as String;

  /// What the tool was called with.
  Map<String, Object?> get arguments =>
      (step['params']! as Map<String, Object?>)['arguments']!
          as Map<String, Object?>;

  /// The command the line runs, or `null` when it asks a tool directly.
  String? get command =>
      tool == EngineTools.commandRun ? arguments['id']! as String : null;

  /// The parameters the command was run with.
  SentParams get commandParams =>
      SentParams(arguments['params']! as Map<String, Object?>);

  /// Whether the line is one of what a round reads: a tool of its own, or the one command a read
  /// is run through.
  bool get isRead =>
      mark == null &&
      (_readingTools.contains(tool) || _readingCommands.contains(command));

  /// Whether the engine refused the line's call.
  bool get refused =>
      (reply['result']! as Map<String, Object?>)['isError'] == true;

  /// What the engine answered: its JSON, or its words when it refused. The one place a reply's
  /// text is taken from a reply.
  String get text =>
      (((reply['result']! as Map<String, Object?>)['content']!
                  as List<Object?>)[0]!
              as Map<String, Object?>)['text']!
          as String;

  @override
  String toString() => 'session line $number: ${jsonEncode(step)}';
}

/// A call the session recorded, with the reads that show what it made, the history's first.
final class RecordedCall {
  RecordedCall(this.call) : reads = <SessionLine>[];

  /// The line the call was sent on.
  final SessionLine call;

  /// The reads that followed it, in the order the engine answered them.
  final List<SessionLine> reads;
}

/// The recorded session of the inspector's scene: the lines the engine was sent and what it
/// answered, paired line for line by the id each carries.
final class InspectorSession {
  /// The session as the fixtures hold it, its index entry beside it holding it to the engine.
  InspectorSession() : lines = _pair(_sent(), _answered()) {
    final int caseStart = lines.indexWhere(
      (SessionLine line) => line.mark?.startsWith('case: ') ?? false,
    );
    if (caseStart < 0) {
      throw FormatException('$inspectorSession has no case to replay');
    }
    for (final SessionLine line in lines.skip(caseStart + 1)) {
      if (!line.isRead) {
        calls.add(RecordedCall(line));
      } else if (calls.isEmpty) {
        reads.add(line);
      } else {
        calls.last.reads.add(line);
      }
    }
  }

  /// Every line of the session, in the order the engine was sent them.
  final List<SessionLine> lines;

  /// The reads the case opens with, the effects list among them: what the scene stands on, given
  /// no call yet.
  final List<SessionLine> reads = <SessionLine>[];

  /// The calls the case recorded, each with the reads that show what it made.
  final List<RecordedCall> calls = <RecordedCall>[];

  static List<String> _sent() =>
      File('$_fixtures/$inspectorSession.steps.jsonl').readAsLinesSync();

  static List<String> _answered() =>
      File('$_fixtures/$inspectorSession.replies.jsonl').readAsLinesSync();

  /// The lines sent and the lines answered, each sent line beside the answer that carries its id.
  static List<SessionLine> _pair(List<String> sent, List<String> answered) {
    if (sent.length != answered.length) {
      throw FormatException(
        '$inspectorSession was sent ${sent.length} lines and answered '
        '${answered.length}',
      );
    }
    return <SessionLine>[
      for (int at = 0; at < sent.length; at++)
        () {
          final Map<String, Object?> step =
              jsonDecode(sent[at])! as Map<String, Object?>;
          final Map<String, Object?> reply =
              jsonDecode(answered[at])! as Map<String, Object?>;
          if (step['id'] != reply['id']) {
            throw FormatException(
              '$inspectorSession answers line ${at + 1}, an id of '
              '${step['id']}, with one of ${reply['id']}',
            );
          }
          return SessionLine(at + 1, step, reply);
        }(),
    ];
  }
}
