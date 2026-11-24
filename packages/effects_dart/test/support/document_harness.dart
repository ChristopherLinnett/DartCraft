import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_life.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'mcp_json.dart';
import 'recorded_engine.dart';
import 'recording_transport.dart';
import 'reply_changes.dart';

/// The reply of the jobs with nothing running and nothing finished: the engine's recorded answer
/// to `jobs.list`, as the reply line of the tool that runs it in a round.
String get idleJobs =>
    asToolResult(recorded('facts.job_list.0.exec-jobs.list'));

/// The recorded property tree of layer 91 of composition 1, with its `time` made 0 by a named
/// change. The harness's first state has composition 1 active and no time of its own yet, which is
/// a playhead at 0, and the tree was recorded at 9.97 s: a round takes in no tree answered at
/// another time than the playhead it found, and reads it again.
String get treeAtThePlayhead =>
    withField(recorded('facts.same.0.get_layer'), <Object>['time'], 0.0);

/// A document over a stand-in engine that answers with recorded replies: at first those of the
/// document the recordings start from, with two compositions, `C0` of id 1 and `C1` of id 177.
final class Harness {
  /// A harness whose stand-in engine holds the recordings' first document. Its transport decodes
  /// the line a round is answered with by [decode] when one is given, and in place otherwise. The
  /// document is made with [heavyReadLength] when it is given, and with its own otherwise.
  Harness({LineDecoder? decode, int? heavyReadLength}) {
    engine
      ..jobs(idleJobs)
      ..state(recorded('facts.fields.0.get_state'))
      ..history(recorded('facts.fields.3.history'))
      ..project(recorded('facts.fields.1.get_project'))
      ..composition(recorded('facts.fields.2.get_comp'));
    transport = RecordingTransport(
      reply: <String, Object?>{},
      answerLine: engine.answer,
    )..decode = decode ?? decodeLineInPlace;
    document = EffectsDocument(
      transport,
      heavyReadLength:
          heavyReadLength ?? EffectsDocument.defaultHeavyReadLength,
    );
  }

  /// The stand-in engine.
  final RecordedEngine engine = RecordedEngine();

  /// The transport the document was given, which records what it is sent.
  late final RecordingTransport transport;

  /// The document under test.
  late final EffectsDocument document;

  /// The calls of each line the transport was sent, in order.
  List<List<String>> get rounds => transport.lines.map(callsOf).toList();

  /// Makes a call an app would make, which can change the document, and lets the round after it
  /// end.
  Future<void> edit() async {
    await document.engine.exec('a.command');
    await settle();
  }

  /// Gives the stand-in the engine's recorded replies to [setOpacityLine] and [undoLine].
  void answerRecordedEdits() {
    engine
      ..answers('set_property', <String, Object?>{
        'comp': 'C0',
        'layer': 'L0_1',
        'path': 'transform/opacity',
        'value': 77.0,
      }, recorded('b2facts.stale.1.set_property'))
      ..answers('undo', <String, Object?>{}, recorded('b2facts.stale.2.undo'));
  }

  /// Fails unless the stand-in had a reply for every call it was sent.
  void expectAllAnswered() => expect(engine.unanswered, isEmpty);

  /// Fails unless the document has not ended and its engine was never asked to shut down: what a
  /// controller or a gesture leaves when it is disposed of, since a document that started its
  /// engine ends that engine as it ends.
  void expectRunning() {
    expect(DocumentLife.hasEnded(document).value, isFalse, reason: 'ended');
    expect(transport.life.shutDowns, 0, reason: 'asked to shut down');
  }
}

/// The line a read of the jobs alone is, as the document sends it: a batch of the one call.
const String jobsAloneLine =
    '[{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"command_run",'
    '"arguments":{"id":"jobs.list","params":{}}}}]';

/// The calls [line] makes, each as the tool's name and its arguments.
List<String> callsOf(String line) {
  final Object? message = jsonDecode(line);
  return <String>[
    for (final Object? call
        in message is List<Object?> ? message : <Object?>[message])
      if (call case {
        'params': {
          'name': final String tool,
          'arguments': final Map<String, Object?> arguments,
        },
      })
        '$tool ${jsonEncode(arguments)}'
      else
        throw TestFailure('this is no tool call: $call'),
  ];
}

/// The line the recordings set a property with, which the engine's recorded reply answers with
/// the property at 77.
const String setOpacityLine =
    '{"jsonrpc":"2.0","id":45,"method":"tools/call","params":{"name":"set_property",'
    '"arguments":{"comp":"C0","layer":"L0_1","path":"transform/opacity","value":77.0}}}';

/// The line the recordings undo that with.
const String undoLine =
    '{"jsonrpc":"2.0","id":46,"method":"tools/call","params":{"name":"undo",'
    '"arguments":{}}}';

/// The read of the project, as a round's line makes it.
const String readProject = 'get_project {}';

/// The read of the recordings' first composition, as a round's line makes it.
const String readComposition = 'get_comp {"comp":1}';

/// The three reads every round starts with.
const List<String> eagerReads = <String>[
  'command_run {"id":"jobs.list","params":{}}',
  'get_state {}',
  'history {}',
];

/// Lets every round that was asked for run to its end.
Future<void> settle() => pumpEventQueue();

/// Counts how often [listenable] calls its listeners.
final class Calls {
  /// A counter that listens to [listenable].
  Calls(this.listenable) {
    listenable.addListener(_count);
  }

  /// What is listened to.
  final Listenable listenable;

  /// How often the listeners were called.
  int count = 0;

  void _count() => count++;

  /// Stops listening.
  void stop() => listenable.removeListener(_count);
}
