// Whose time a layer's property tree is read at: the engine answers a tree at the playhead of the
// composition that is active, so the document asks for the layer's own composition's time, and
// the tree carries the time it was read at, so that it and a property slice of the same layer never
// disagree at rest about a value at the same time.

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/document_harness.dart';
import '../support/reads.dart';
import '../support/recorded_session.dart';

/// The composition and the layer of the recording, and the property that is animated in it.
const int one = 1;
const int two = 27;
const int layerA = 4;
const String opacity = 'transform/opacity';

/// The case where composition 2 is active and composition 1 is at 3 seconds.
const String notActive = 'a layer of the composition that is not active';

/// The value at [path] of [node]'s tree, a leaf.
Object? valueAt(PropertyNode node, String path) {
  if (node.path == path) {
    return node.value;
  }
  for (final PropertyNode child in node.children ?? const <PropertyNode>[]) {
    final Object? found = valueAt(child, path);
    if (found != null) {
      return found;
    }
  }
  return null;
}

/// A document over the recorded session, with a listener on the tree of layer 4 and on its
/// opacity, both of composition 1.
final class Rig {
  Rig() : session = RecordedSession('st35.time')..open(notActive) {
    document = EffectsDocument(session.transport);
    final LayerSlices layer = document.composition(one).layer(layerA);
    tree = layer.properties(depth: 2);
    property = layer.property(opacity);
    Calls(property);
    seen = <LayerPropertiesState>[];
    tree.addListener(() => seen.add(tree.value!));
  }

  final RecordedSession session;
  late final EffectsDocument document;
  late final DocumentSlice<LayerPropertiesState> tree;
  late final DocumentSlice<PropertyState> property;

  /// Every value the tree slice told its listener, in order.
  late final List<LayerPropertiesState> seen;

  /// The tree reads of each line sent, as the line makes them.
  List<List<String>> get treeReads => <List<String>>[
    for (final String line in session.transport.lines)
      <String>[
        for (final String call in callsOf(line))
          if (call.startsWith('get_layer')) call,
      ],
  ];

  /// Lets every round end, and fails unless the tree and the property agree about the opacity,
  /// which both were read at the time [at].
  Future<void> expectAgreeAt(double at, double opacityValue) async {
    await settle();
    final LayerPropertiesState tree = this.tree.value!;
    final PropertyState property = this.property.value!;
    expect(tree.time, at);
    expect(property.time, at);
    expect(valueAt(tree.root, opacity), opacityValue);
    expect(property.value, opacityValue);
    expect(valueAt(tree.root, opacity), property.value);
    expect(document.error.value, isNull);
  }
}

void main() {
  group('a layer of a composition that is not active', () {
    test('is read at its own composition\'s time, as the engine can be asked '
        'for it, and the tree and the property agree', () async {
      final Rig rig = Rig();
      await rig.expectAgreeAt(3, 30);
      // The first line had no playhead to go by, so the engine's own time was asked for, which is
      // the active composition's: 1 second. The playhead the same line read said composition 1
      // is at 3, so that tree was taken in by nobody, and a second line read the tree at 3.
      expect(rig.treeReads, <List<String>>[
        <String>['get_layer {"comp":1,"layer":"@4","depth":2}'],
        <String>['get_layer {"comp":1,"layer":"@4","depth":2,"time":3.0}'],
      ]);
      expect(
        rig.seen.map((LayerPropertiesState tree) => tree.time),
        <double>[3],
        reason:
            'the tree the first line read at another composition\'s time is '
            'shown to nobody',
      );
      expect(
        rig.tree.value,
        rig.session.engineSays(
          const ReadLayerProperties(one, layerA, 2, time: 3),
        ),
      );
      expect(
        rig.property.value,
        rig.session.engineSays(const ReadProperty(one, layerA, opacity)),
      );
    });

    test(
      'is asked for its composition\'s time in the first line of every '
      'round once the playhead is known, so no second line is sent',
      () async {
        final Rig rig = Rig();
        await rig.expectAgreeAt(3, 30);
        final int lines = rig.session.transport.lines.length;
        await rig.document.refresh();
        await settle();
        expect(rig.session.transport.lines, hasLength(lines + 1));
        expect(rig.treeReads.last, <String>[
          'get_layer {"comp":1,"layer":"@4","depth":2,"time":3.0}',
        ]);
        await rig.expectAgreeAt(3, 30);
      },
    );

    test('is read at its own time through every change of which composition '
        'is active and of where its playhead is, and the tree and the '
        'property never disagree at rest', () async {
      final Rig rig = Rig();
      await rig.expectAgreeAt(3, 30);

      // Its composition becomes the active one: the engine's own time is its own.
      await rig.document.engine.exec(
        EngineCommandIds.compOpen,
        params: <String, Object?>{CompOpenKeys.comp: one},
      );
      await rig.expectAgreeAt(3, 30);
      expect(rig.treeReads.last, <String>[
        'get_layer {"comp":1,"layer":"@4","depth":2,"time":3.0}',
      ], reason: 'the line was made before the round knew it became active');
      await rig.document.refresh();
      await rig.expectAgreeAt(3, 30);
      expect(rig.treeReads.last, <String>[
        'get_layer {"comp":1,"layer":"@4","depth":2}',
      ], reason: 'and the next one lets the engine choose the time it chooses');

      // Its playhead moves while it is active.
      await rig.document.engine.exec(
        EngineCommandIds.timeSet,
        params: <String, Object?>{TimeSetKeys.time: 4.5},
      );
      await rig.expectAgreeAt(4.5, 45);
      expect(rig.treeReads.last, hasLength(1));

      // Another composition becomes active, in a round whose line asked for the engine's own time,
      // which is that other composition's now: the round reads the tree again at its own.
      final int lines = rig.session.transport.lines.length;
      await rig.document.engine.exec(
        EngineCommandIds.compOpen,
        params: <String, Object?>{CompOpenKeys.comp: two},
      );
      await rig.expectAgreeAt(4.5, 45);
      expect(rig.session.transport.lines, hasLength(lines + 2));
      expect(rig.treeReads.sublist(lines), <List<String>>[
        <String>['get_layer {"comp":1,"layer":"@4","depth":2}'],
        <String>['get_layer {"comp":1,"layer":"@4","depth":2,"time":4.5}'],
      ]);
      expect(
        rig.seen.map((LayerPropertiesState tree) => tree.time).toSet(),
        <double>{3, 4.5},
        reason: 'no tree was shown at the time of the composition 2',
      );
      expect(rig.seen.last.time, 4.5);
      rig.session.expectDone();
    });

    test(
      'a refresh ends only when the tree is at its composition\'s time',
      () async {
        final Rig rig = Rig();
        final Future<RefreshOutcome> refreshed = rig.document.refresh();
        expect(await refreshed, RefreshOutcome.readEverything);
        expect(rig.tree.value!.time, 3);
        expect(rig.property.value!.time, 3);
      },
    );
  });

  group('what the engine answers, as recorded', () {
    List<String> repliesOf(String tool, Map<String, Object?> arguments) =>
        <String>[
          for (final SessionLine line in (RecordedSession(
            'st35.time',
          )..open(notActive)).lines)
            if (line.mark == null &&
                line.tool == tool &&
                line.arguments.toString() == arguments.toString())
              line.reply.replaceFirst(RegExp(r'^\{"id":\d+,'), '{"id":0,'),
        ];

    test('a tree is read at the time of the composition that is active when no '
        'time is asked for, and at the time asked for otherwise', () {
      final List<String> noTime = repliesOf('get_layer', <String, Object?>{
        'comp': one,
        'layer': ItemReference.id(layerA).toJson(),
        'depth': 2,
      });
      final List<String> atThree = repliesOf('get_layer', <String, Object?>{
        'comp': one,
        'layer': ItemReference.id(layerA).toJson(),
        'depth': 2,
        'time': 3.0,
      });
      expect(
        parse(const ReadLayerProperties(one, layerA, 2), noTime.first).time,
        1,
        reason: 'composition 2 is active, at 1 second',
      );
      expect(
        parse(const ReadLayerProperties(one, layerA, 2), noTime[1]).time,
        3,
        reason: 'composition 1 is active, at 3 seconds',
      );
      expect(
        parse(const ReadLayerProperties(one, layerA, 2), atThree.first).time,
        3,
      );
    });

    test('a property is read at the time of its own composition, whichever is '
        'active, and the reads that name their composition do not depend on '
        'which is active', () {
      final List<String> property = repliesOf('get_property', <String, Object?>{
        'comp': one,
        'layer': ItemReference.id(layerA).toJson(),
        'path': opacity,
      });
      final List<String> composition = repliesOf('get_comp', <String, Object?>{
        'comp': one,
      });
      // Read with composition 2 active, and again once composition 1 was.
      expect(property.length, greaterThanOrEqualTo(2));
      expect(property.first, property[1]);
      expect(composition.first, composition[1]);
      // So are the reads that are the document's own, and not any composition's.
      final List<String> history = repliesOf('history', <String, Object?>{});
      final List<String> jobs = repliesOf('command_run', <String, Object?>{
        'id': 'jobs.list',
        'params': <String, Object?>{},
      });
      expect(history.first, history[1]);
      expect(jobs.first, jobs[1]);
      expect(
        parse(const ReadProperty(one, layerA, opacity), property.first).time,
        3,
      );
    });
  });
}
