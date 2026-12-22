// The engine the example's own tests call in place of a real one.

import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';

import '../../test/support/engine_life.dart';
import '../../test/support/mcp_json.dart';
import '../../test/support/recorded_engine.dart'
    show answersProjectEpoch, withProjectEpoch;
import '../../test/support/sent_params.dart';
import '../integration_test/recorded_refusals.dart' show recordedRefusal;

/// [value] as an engine reads it: the JSON the core writes of it, a typed value as what it says it
/// is, as a typed step's reference is the id it names, and a whole number whole.
Object? asSent(Object? value) => jsonDecode(utf8.decode(encodeJson(value)));

/// [value] as a typed call gave it, a typed value read as the JSON it says it is, such as a
/// reference as the id it names: unlike [asSent], it leaves a real that holds a whole number a
/// real, for a stand-in that reads the two apart.
Object? plain(Object? value) =>
    value is JsonRepresentable ? value.toJson() : value;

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
    // A batch is one command of itself. A test whose own answers fold it, as the inspector's
    // scene does, keep it; one that answers none of it is stood in for here: the steps run in
    // their turn through the same answers, each read as the engine reads it ([asSent]), each
    // parameter that names an earlier step's answer given that answer, and the list of their
    // results is answered as the engine answers it. A step that is refused ends the batch there;
    // what the engine's atomic batch rolls back of the steps before it, this does not, so a test
    // that holds what a refused batch leaves runs on a real engine.
    if (method == 'exec' && params['command'] == EngineCommandIds.engineBatch) {
      if (await answer(method, params) case final Object folded) {
        return folded;
      }
      final List<Object?> results = <Object?>[];
      final List<Object?> steps =
          SentParams(
                params['params']! as Map<String, Object?>,
              )[EngineBatchKeys.steps]!
              as List<Object?>;
      for (final Object? step in steps) {
        final Map<String, Object?> one = asSent(step)! as Map<String, Object?>;
        results.add(
          await answer('exec', <String, Object?>{
            'command': one['command'],
            'params': <String, Object?>{
              for (final MapEntry<String, Object?>(:String key, :Object? value)
                  in (one['params']! as Map<String, Object?>).entries)
                key: _answerNamed(value, results),
            },
          }),
        );
      }
      return <String, Object?>{'steps': results.length, 'results': results};
    }
    return answer(method, params);
  }

  /// What a parameter [value] of a batch's step is given, as the engine's batch reads it: a text
  /// `$N`, or `$N.key.0`, is the answer of the step N of those [before] it (from 1), or what lies
  /// at that key and index of it; any other value is itself.
  static Object? _answerNamed(Object? value, List<Object?> before) {
    if (value is! String) return value;
    final RegExpMatch? named = RegExp(r'^\$(\d+)((\.[^.]+)*)$')
        .firstMatch(value);
    if (named == null) return value;
    Object? answer = before[int.parse(named[1]!) - 1];
    for (final String part in named[2]!.split('.').skip(1)) {
      answer = switch (answer) {
        final Map<String, Object?> map => map[part],
        final List<Object?> list => list[int.parse(part)],
        _ => throw StateError('$value names nothing in $answer'),
      };
    }
    return answer;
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
      try {
        final String tool = params['name']! as String;
        final Object? answered = await answering(
          tool,
          params['arguments']! as Map<String, Object?>,
        );
        reply.add(
          toolAnswer(
            request['id'],
            jsonEncode(
              answersProjectEpoch(tool) && answered is Map<String, Object?>
                  ? withProjectEpoch(answered)
                  : answered,
            ),
          ),
        );
      } on StandInRefusal catch (refusal) {
        reply.add(toolAnswer(request['id'], refusal.words, isError: true));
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
/// It is the engine's tree of states, and lists what the engine lists for the same calls
/// (`stand_in_history_test.dart` holds it to listings of the engine's own command line): the states of
/// the working line in the order they were made, and after them those an edit made after an undo, or
/// a jump, left on branches. Of the engine's two limits it has the one on the line, and not the one
/// on how many states all the branches may hold.
final class StandInHistory {
  /// A history whose states are called [labels], the document being in the last of them: made, as
  /// a fresh engine makes them, from its first state on.
  StandInHistory(List<String> labels) {
    _line = _statesCalled(labels);
    _current = _line.length - 1;
  }

  /// How many steps back the engine keeps, unless a person sets it otherwise.
  static const int levels = 32;

  /// What the engine calls the oldest state it keeps, whatever made it.
  static const String oldest = 'Original';

  late List<_State> _line;

  late int _current;

  /// How many states this history has made: an engine counts its states' ids up from its start,
  /// and gives none twice, a new project's among them.
  int _made = 0;

  /// The id of the state this history makes next, as the engine writes one.
  String _nextId() => 's${(_made++).toRadixString(16)}';

  List<_State> _statesCalled(List<String> labels) {
    final List<_State> line = <_State>[];
    for (final String label in labels) {
      final _State state = _State(label, line.lastOrNull, _nextId());
      line.lastOrNull?.children.add(state);
      line.add(state);
    }
    return line;
  }

  /// The states in the order the engine lists them, each with how deep it lies: from each state on
  /// down its first child, which is the line's where it is on the line, and then its others.
  List<(_State, int)> get _listed {
    final List<(_State, int)> listed = <(_State, int)>[];
    void list(_State state, int depth) {
      listed.add((state, depth));
      for (final (int at, _State child) in state.children.indexed) {
        final bool goesOn = _line.contains(state)
            ? _line.contains(child)
            : at == 0;
        list(child, goesOn ? depth : depth + 1);
      }
    }

    list(_line.first, 0);
    return listed;
  }

  /// The index of the state the document is in.
  int get current => _current;

  /// What the engine's `history` tool answers.
  Map<String, Object?> get listing {
    final List<(_State, int)> listed = _listed;
    final List<_State> states = <_State>[for (final (_State s, _) in listed) s];
    int branches = 0;
    for (final (_State state, int depth) in listed.skip(1)) {
      final int from = states.indexOf(state.parent!);
      if (depth > listed[from].$2) branches++;
    }
    return <String, Object?>{
      'branches': branches,
      'current': _current,
      'states': <Object?>[
        for (final (int index, (_State state, int depth)) in listed.indexed)
          <String, Object?>{
            'current': state == _line[_current],
            'depth': depth,
            'future': _line.indexOf(state) > _current,
            'id': state.id,
            'index': index,
            'label': state.label,
            'line': _line.contains(state),
            'parent': index == 0 ? null : states.indexOf(state.parent!),
          },
      ],
    };
  }

  /// What an edit that is called [label] does: it makes a state after the current one, and what lay
  /// ahead of that is kept as a branch. Past [levels] steps the oldest state goes, with every branch
  /// that grew from it.
  void edit(String label) {
    final _State at = _line[_current];
    for (final _State ahead in _line.skip(_current + 1).take(1)) {
      at.children
        ..remove(ahead)
        ..add(ahead);
    }
    final _State made = _State(label, at, _nextId());
    at.children.insert(0, made);
    _line = <_State>[..._line.take(_current + 1), made];
    if (_line.length > levels + 1) {
      // The oldest goes, and the branches that grew from it with it: nothing reaches them now.
      _line = _line.sublist(1);
      _line.first.parent = null;
    }
    _line.first.label = oldest;
    _current = _line.length - 1;
  }

  /// Whether a state lies ahead on the line.
  bool get canRedo => _current < _line.length - 1;

  /// What an undo does: the document steps back along the line. Answers the step it took back.
  String undo() {
    if (_current == 0) {
      throw refused(EngineCommandIds.editUndo, 'nothing to undo');
    }
    return _line[_current--].label;
  }

  /// What a redo does: the document steps forward along the line. Answers the step it took.
  String redo() {
    if (!canRedo) {
      throw refused(EngineCommandIds.editRedo, 'nothing to redo');
    }
    return _line[++_current].label;
  }

  /// What a jump to the state listed at [index] does: the way to it, and on from it, becomes the
  /// line, and the line that was left a branch. Answers what the state is called.
  String goTo(int index) {
    final _State target = _listed[index].$1;
    if (!_line.contains(target)) {
      final List<_State> way = <_State>[target];
      while (way.first != _line.first) {
        way.insert(0, way.first.parent!);
      }
      while (way.last.children.isNotEmpty) {
        way.add(way.last.children.first);
      }
      for (final _State state in way.skip(1)) {
        state.parent!.children
          ..remove(state)
          ..insert(0, state);
      }
      _line = way;
    }
    _current = _line.indexOf(target);
    return target.label;
  }

  /// The identity of the project the history is of, which the stand-in's reads of the state answer
  /// as CraftBridge adds it to what the engine wrote: another project has another.
  int projectEpoch = 1;

  /// What another project in this one's place does, the same one opened again from its file among
  /// them: the history begins again, in one state, and the project has another identity.
  void startedAnew() {
    _line = _statesCalled(<String>[oldest]);
    _current = 0;
    projectEpoch++;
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
  /// a command that is none of the history's. A jump names the state it goes to by its id, and
  /// each of the three may name, as `expect`, the state the history must stand at: the engine
  /// refuses it before it changes anything when the history stands elsewhere.
  Object? command(String command, SentParams params) {
    if (!_commands.contains(command)) return null;
    final String now = _line[_current].id;
    final Object? expected = switch (command) {
      EngineCommandIds.editUndo => params[EditUndoKeys.expect],
      EngineCommandIds.editRedo => params[EditRedoKeys.expect],
      _ => params[EditHistoryGotoKeys.expect],
    };
    if (expected != null && expected != now) {
      throw refusedParams(command, elsewhere(expected, now));
    }
    return switch (command) {
      EngineCommandIds.editUndo => <String, Object?>{
        'steps': 1,
        'undone': undo(),
      },
      EngineCommandIds.editRedo => <String, Object?>{
        'redone': redo(),
        'steps': 1,
      },
      _ => <String, Object?>{
        'label': goTo(_placeOf(command, params[EditHistoryGotoKeys.id])),
      },
    };
  }

  /// The commands of the history, which [command] answers.
  static const Set<String> _commands = <String>{
    EngineCommandIds.editUndo,
    EngineCommandIds.editRedo,
    EngineCommandIds.editHistoryGoto,
  };

  /// Where the state of [id] is listed, for [command], which is refused when no state has it.
  int _placeOf(String command, Object? id) {
    final int place = _listed.indexWhere(
      ((_State, int) one) => one.$1.id == id,
    );
    if (place < 0) {
      throw refusedParams(command, 'no history state `$id`');
    }
    return place;
  }

  /// The stand-in's refusal of [command], made in [reason], for a command it will not take now: the
  /// engine's own words for it, thrown as the SDKs refuse the command in them ([recordedRefusal]),
  /// which its callers may hold an answer to without copying it.
  static CraftException refused(String command, String reason) =>
      recordedRefusal(
        command,
        'command `$command` is not available right now: $reason',
      );

  /// Why the engine refuses a call that names [expected] as the state its history stands at, which
  /// stands at [current]: its words, measured with its own command line.
  static String elsewhere(Object? expected, String current) =>
      'expected state `$expected` but the current state is `$current`; nothing '
      'was changed';

  /// The stand-in's refusal of [command] for parameters that name a state, made in [reason]: the
  /// words the engine refuses parameters with, thrown as the SDKs refuse the command in them
  /// ([recordedRefusal]).
  static CraftException refusedParams(String command, String reason) =>
      recordedRefusal(command, 'invalid parameters for `$command`: $reason');
}

/// One state of a [StandInHistory]: what the step that made it is called, the state it was made from,
/// none for the oldest the history keeps, and those made from it.
final class _State {
  _State(this.label, this.parent, this.id);

  /// The state's id, which no other state of its history is ever given.
  final String id;

  String label;
  _State? parent;
  final List<_State> children = <_State>[];
}
