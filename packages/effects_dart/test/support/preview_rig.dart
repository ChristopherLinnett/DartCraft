// One host rigged for tests of an editor's preview pane over a document: a host that answers
// every read of the document's state from tables a test can change, records every call of the
// preview, and lets a test hold an answer back the way the engine does. A test starts a document
// over it and shows its own widget over that document, so nothing between the pane and the
// bridge is stood in for twice.

import 'dart:async';
import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:ui' show Size;

import 'package:dart_craft/testing.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/core_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mcp_json.dart';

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

  /// Held to keep the making of a preview on its way.
  Completer<void>? creating;

  /// Held to keep the answer of a stop of the preview on its way.
  Completer<void>? stopping;

  /// Held to keep the answer of every command on its way, once the command is counted.
  Completer<void>? commanding;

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
  /// the same tables, and the test ends it.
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

  /// Puts the frame at [seconds] into the texture, drawn of the project as the engine holds it.
  void _present(double seconds) {
    presented.add(seconds);
    drawnAt.add(writes);
  }

  /// A call of the engine's door: the typed commands the panes make. Each is answered with
  /// nothing, and what it changes is remembered, so the next round tells what the engine would
  /// hold: `time.set` moves the playhead and makes no step of the history, as the engine makes
  /// none; a project's opening, saving, and the formats read of the export pane change nothing;
  /// every other command is a write, and a step unless the engine [folds] it into the step before.
  Future<String> _command(RequestCall call) async {
    // The door's calls cross as one `exec` request whose parameters name the command.
    final Map<String, Object?> whole =
        jsonDecode(call.params) as Map<String, Object?>;
    final String name = whole['command']! as String;
    final Map<String, Object?> arguments =
        (whole['params'] ?? const <String, Object?>{}) as Map<String, Object?>;
    switch (name) {
      case EngineCommandIds.timeSet:
        if (refuseTime case final CraftException refusal?) {
          refuseTime = null;
          throw refusal;
        }
        playhead = (arguments['time']! as num).toDouble();
      case EngineCommandIds.fileOpen ||
          EngineCommandIds.fileSaveAs ||
          EngineCommandIds.fileNewProject ||
          EngineCommandIds.renderQueueFormats:
        // Reading a project in, saving it, starting one clean, or asking the engine's export
        // formats: no change to weigh. The formats ride a command because the engine answers
        // commands, not because it changes anything.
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
        EngineTools.getState => _said(id, state),
        EngineTools.history => _said(id, history),
        EngineTools.getProject => _said(id, project),
        EngineTools.getComp => _said(id, composition),
        EngineTools.commandRun => _said(id, jobs),
        _ => () {
          commands[name] = (commands[name] ?? 0) + 1;
          return _said(id, '{}');
        }(),
      };
    }
    throw TestFailure('the preview rig was sent what is no tool call: $call');
  }

  // The reads, as the engine writes them: a composition is only in the project that lists it,
  // and the playhead is the composition's time on the engine's own tick.

  Map<String, Object?> get state => <String, Object?>{
    'state': <String, Object?>{
      'active_comp': hasComp ? comp : null,
      'open_comps': <Object?>[if (hasComp) comp],
      'recent_comps': <Object?>[],
      'selected_layers': <Object?>[],
      'selected_props': <Object?>[],
      'selected_keys': <Object?>[],
      'selected_vertices': <Object?>[],
      'comp_selections': <String, Object?>{},
      'project_selection': <Object?>[],
      'times': <String, Object?>{
        if (hasComp && playhead != null)
          '$comp': (playhead! * EngineTicks.perSecond).round(),
      },
    },
  };

  Map<String, Object?> get history => <String, Object?>{
    'branches': 0,
    'current': steps,
    'states': <Object?>[
      for (int at = 0; at <= steps; at++)
        <String, Object?>{
          'current': at == steps,
          'depth': 0,
          'future': false,
          'id': 's$at',
          'index': at,
          'label': at == 0 ? 'Start' : 'Change $at',
          'line': true,
          'parent': at == 0 ? null : at - 1,
        },
    ],
  };

  Map<String, Object?> get project => <String, Object?>{
    'activeComp': hasComp ? comp : null,
    'bitDepth': '8 bpc',
    'dirty': steps > 0,
    'path': path,
    'items': <Object?>[
      if (hasComp)
        <String, Object?>{
          'id': comp,
          'label': 'Sandstone',
          'missing': false,
          'name': 'Composition 1',
          'parent': null,
          'type': 'Composition',
          'size': <int>[width, height],
          'duration': duration,
          'frameRate': frameRate,
          'layers': 0,
        },
    ],
  };

  Map<String, Object?> get composition => <String, Object?>{
    'id': comp,
    'name': 'Composition 1',
    'width': width,
    'height': height,
    'frameRate': frameRate,
    'duration': duration,
    'background': <Object?>[0.0, 0.0, 0.0],
    'resolution': 'Full',
    'workArea': <Object?>[0.0, duration],
    'layers': <Object?>[],
  };

  Map<String, Object?> get jobs => <String, Object?>{
    'running': <Object?>[],
    'finished': <Object?>[],
  };
}

/// One entry's answer, of [id], holding [json] as the text the engine writes it in.
String _said(int id, Object? json) =>
    jsonEncode(toolAnswer(id, json is String ? json : jsonEncode(json)));
