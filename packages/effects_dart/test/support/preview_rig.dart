// One host rigged for tests of an editor's preview pane over a document: a host that answers
// each read of the document's state with a recorded reply of the engine, holding only the
// test's own values changed, records every call of the preview, and lets a test hold an answer
// back the way the engine does. A test starts a document over it and shows its own widget over
// that document, so nothing between the pane and the bridge is stood in for twice.

import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:ui' show Size;

import 'package:dart_craft/testing.dart';
import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/core_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import 'engine_frames.dart';
import 'recorded_engine.dart';
import 'reply_changes.dart';
import 'sent_params.dart';

/// A host with an engine started over it and a document over that engine, whose answers of the
/// document's reads a test may change between the reads.
final class PreviewRig {
  final StandInHost host = StandInHost();
  late final CraftEngine craft;
  late final EffectsDocument document;

  /// The composition the project holds, and the figures its reads answer with.
  int comp = 1;
  int width = 640;
  int height = 360;
  double frameRate = 30;
  double duration = 5;

  /// Whether the project answers an active composition, or none.
  bool hasComp = true;

  /// Where the engine stands its playhead, in seconds: no entry at the start, which is where a
  /// fresh project stands, and a number of the composition after a `time.set` puts it somewhere.
  double? playhead;

  /// How many steps of history the project has, which is what says whether it is dirty.
  int steps = 0;

  /// How many calls that change the project the engine has taken, those that were folded into the
  /// step before among them.
  int writes = 0;

  /// Whether the engine folds each call that changes the project into the step before, as it does a
  /// gesture's calls after its first: the project changes, and the history does not.
  bool folds = false;

  /// The path the project was last saved at, or `null` for one never saved.
  String? path;

  /// The identity of the project, which CraftBridge answers beside the reads of the state.
  int projectEpoch = 1;

  /// Replaces the project as the engine does when it opens a file, starts a project or reverts:
  /// the reads of the state answer another identity from now on.
  void replaceProject() => projectEpoch++;

  /// Every call of the preview, in the words a test weighs: what was asked of it, in order.
  final List<String> asked = <String>[];

  /// The preview's calls of its own, each whole, beside the words: [shows] holds those the
  /// preview began to draw, which a newer one that waits takes the place of before it begins.
  final List<PreviewCreateCall> creates = <PreviewCreateCall>[];
  final List<PreviewShowCall> shows = <PreviewShowCall>[];
  final List<PreviewPlayCall> plays = <PreviewPlayCall>[];

  /// The seconds of every frame put into the texture, in the order they were put there: a show's
  /// once it is drawn, and a play's as [drew] tells it. The last is the frame the texture shows.
  final List<double> presented = <double>[];

  /// For each frame of [presented], how many [writes] the engine had taken as it was drawn: which
  /// state of the project the picture is of.
  final List<int> drawnAt = <int>[];

  /// Commands the document's door sent that this rig answers with nothing, counted by their name.
  final Map<String, int> commands = <String, int>{};

  /// Held by a test to keep an answer of the preview on its way: every show waits on it, so that
  /// the order frames are drawn in — and how many wait — is the test's to make.
  Completer<void>? drawing;

  /// Held to keep a round's line on its way, so an answer may be told in any order.
  Completer<void>? round;

  /// How many rounds' lines the document has sent, each counted as it arrives, before [round]
  /// holds it.
  int rounds = 0;

  /// Held to keep the making of a preview on its way.
  Completer<void>? creating;

  /// Held to keep the answer of a stop of the preview on its way.
  Completer<void>? stopping;

  /// Held to keep the answer of every command on its way, once the command is counted.
  Completer<void>? commanding;

  /// What the preview refuses every frame it is asked for with, for as long as it is set, as an
  /// Android one does while the engine runs a long job.
  CraftException? refuseShow;

  /// What the next size asked of the preview is refused with, once.
  CraftException? refuseSize;

  /// What the next write of the playhead is refused with, once: the engine keeps the
  /// playhead where the last write it took put it, as a real refusal does.
  CraftException? refuseTime;

  /// Whether the host answers and an engine runs over it. A widget test's messenger belongs to
  /// the test's own zone, so a rig must be started there, not beside it: [start] is what a test
  /// calls when its own body has begun.
  bool get started => _started;
  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    final TestWidgetsFlutterBinding binding =
        TestWidgetsFlutterBinding.ensureInitialized();
    host
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
      ..onStart((_) => 7)
      ..onRequest(_command)
      ..onMcp(_answer)
      ..onPreviewCreate((PreviewCreateCall create) async {
        creates.add(create);
        asked.add('create ${create.width}x${create.height}');
        await creating?.future;
        return (
          textureId: 41,
          feed: PreviewFeed.frame,
          width: create.width,
          height: create.height,
        );
      })
      ..onPreviewShow((PreviewShowCall show) async {
        shows.add(show);
        asked.add('show ${show.seconds}');
        if (refuseShow case final CraftException refusal?) throw refusal;
        await drawing?.future;
        _present(show.seconds);
        return (seconds: show.seconds, presentedMicros: Timeline.now);
      })
      ..onPreviewPlay((PreviewPlayCall play) {
        plays.add(play);
        asked.add('play ${play.from}');
        return (startMicros: Timeline.now);
      })
      ..onPreviewStop((_) async {
        asked.add('stop');
        await stopping?.future;
      })
      ..onPreviewSize((PreviewSizeCall size) {
        asked.add('size ${size.width}x${size.height}');
        if (refuseSize case final CraftException refusal?) {
          refuseSize = null;
          throw refusal;
        }
        return Size(size.width.toDouble(), size.height.toDouble());
      })
      ..onPreviewEnd((_) => asked.add('end'));
    craft = await CraftEngine.start('effects');
    document = EffectsDocument(CoreTransport(craft));
  }

  Future<void> end() async {
    if (!_started) return;
    _started = false;
    try {
      await document.dispose();
    } on Object catch (_) {
      // A test that ended its engine already finds the end refused; nothing else is left to end.
    }
    host.uninstall();
  }

  /// Another document over the same engine, as a second project an editor opens is: it reads
  /// the same recorded replies, and the test ends it.
  EffectsDocument anotherDocument() => EffectsDocument(CoreTransport(craft));

  /// What the last `show` of the preview asked for, in seconds, or `null` where none yet.
  double? get lastShow => shows.isEmpty ? null : shows.last.seconds;

  /// The seconds the document's own playhead reads of the composition.
  double get playheadSeconds => document.playhead.value?.secondsOf(comp) ?? 0;

  /// Has the preview draw the frame at [seconds], as its own report would.
  Future<void> drew(double seconds) {
    _present(seconds);
    return host.reportPreview(
      PreviewReport(
        preview: 1,
        shown: (seconds: seconds, presentedMicros: Timeline.now),
      ),
    );
  }

  /// Has the preview refuse the next frame of its play with [refusal], which ends the play.
  Future<void> refusedPlay(CraftException refusal) => host.reportPreview(
    PreviewReport(
      preview: 1,
      status: PreviewStatus(PreviewState.ready, error: refusal),
    ),
  );

  /// Puts the frame at [seconds] into the texture, drawn of the project as the engine holds it.
  void _present(double seconds) {
    presented.add(seconds);
    drawnAt.add(writes);
  }

  /// A call of the engine's door: the typed commands the panes make. Each is answered with
  /// nothing, and what it changes is remembered, so the next round tells what the engine would
  /// hold: `time.set` moves the playhead, to a frame as the engine does, and makes no step of the
  /// history, as the engine makes none; a project's opening, saving, and the formats read of the
  /// export pane change nothing; every other command is a write, and a step unless the engine
  /// [folds] it into the step before.
  Future<String> _command(RequestCall call) async {
    // The door's calls cross as one `exec` request whose parameters name the command.
    final Map<String, Object?> whole =
        jsonDecode(call.params) as Map<String, Object?>;
    final String name = whole['command']! as String;
    final SentParams arguments = SentParams(
      (whole['params'] ?? const <String, Object?>{}) as Map<String, Object?>,
    );
    switch (name) {
      case EngineCommandIds.timeSet:
        if (refuseTime case final CraftException refusal?) {
          refuseTime = null;
          throw refusal;
        }
        playhead = playheadPutAt(
          (arguments[TimeSetKeys.time]! as num).toDouble(),
          frameRate: frameRate,
          duration: duration,
        );
      case EngineCommandIds.fileOpen ||
          EngineCommandIds.fileSaveAs ||
          EngineCommandIds.fileNewProject ||
          EngineCommandIds.renderQueueFormats:
        // Reading a project in, saving it, starting one clean, or asking the engine's export
        // formats: no change to weigh. The formats ride a command because the engine answers
        // commands, not because it changes anything. A test that has the project replaced says so
        // with [replaceProject].
        break;
      default:
        writes++;
        if (!folds) steps++;
    }
    commands[name] = (commands[name] ?? 0) + 1;
    await commanding?.future;
    return '{}';
  }

  Future<String?> _answer(McpCall call) async {
    final Object? message = jsonDecode(call.line);
    if (message is List<Object?>) {
      rounds++;
      final String answer = '[${message.map(_answerOne).join(',')}]';
      await round?.future;
      return answer;
    }
    return _answerOne(message);
  }

  String _answerOne(Object? call) {
    if (call case {
      'id': final int id,
      'method': 'tools/call',
      'params': {'name': final String name, 'arguments': _},
    }) {
      return switch (name) {
        EngineTools.getState => _said(
          id,
          asBridgeAnswers(name, state, epoch: projectEpoch),
        ),
        EngineTools.history => _said(id, history),
        EngineTools.getProject => _said(
          id,
          asBridgeAnswers(name, project, epoch: projectEpoch),
        ),
        EngineTools.getComp => _said(id, composition),
        EngineTools.commandRun => _said(id, jobs),
        _ => () {
          commands[name] = (commands[name] ?? 0) + 1;
          return _said(id, asToolResult('{}'));
        }(),
      };
    }
    throw TestFailure('the preview rig was sent what is no tool call: $call');
  }

  // The reads. Each is a recorded reply of the engine — a composition is only in the project
  // that lists it, and the playhead is the composition's time on the engine's own tick — changed
  // only by what the test's own project holds: which composition, its figures, where the engine
  // stands the playhead, how many steps it has taken and where it was saved. Those changes are
  // the named ones of reply_changes.dart; no key of the engine is written here.

  /// The state the engine stands at: a recorded round of a project with nothing open, holding
  /// open the composition the test holds, and standing the playhead where the test put it.
  String get state {
    String line = recorded('facts.reopen.7.get_state');
    if (hasComp) {
      line = withActiveComposition(line, comp);
      if (playhead case final double at) {
        line = withPlayhead(
          line,
          comp: comp,
          ticks: (at * EngineTicks.perSecond).round(),
        );
      }
    }
    return line;
  }

  /// The history of the project: a recorded history of its one state, with one recorded step
  /// added on top for every step the engine has taken on the test's calls.
  String get history {
    String line = recorded('facts.reopen.4.history');
    for (int at = 1; at <= steps; at++) {
      line = withStepOnTop(line, id: 's$at');
    }
    return line;
  }

  /// The project itself: a recorded project holding open the one composition the test holds,
  /// dirty of its steps and saved where the test saved it — or, where the test holds nothing
  /// open, a recorded project that holds nothing.
  String get project {
    String line = hasComp
        ? asProjectWithOneOpen(
            recorded('facts.fields.1.get_project'),
            comp: comp,
            width: width,
            height: height,
            frameRate: frameRate,
            duration: duration,
          )
        : recorded('facts.reopen.8.get_project');
    if (path case final String where) {
      line = savedAt(line, where);
    }
    return withStepsTaken(line, steps);
  }

  /// The open composition: a recorded composition, under the id and at the figures the test's
  /// composition stands at.
  String get composition => withFigures(
    asComposition(recorded('facts.fields.2.get_comp'), comp),
    width: width,
    height: height,
    frameRate: frameRate,
    duration: duration,
  );

  /// The jobs of the engine: a recorded answer of one with no task running and none finished.
  String get jobs => recorded('facts.job_list.0.exec-jobs.list');
}

/// The reply to the call of [id], holding [line], a reply line the engine wrote for one read:
/// its same bytes, after the id, which is this call's.
String _said(int id, String line) => reIdentified(line, id);
