// What a slice holds is an immutable value with value equality.

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/json_value.dart';
import 'package:effects_dart/src/state/reply_parsers.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/expectations.dart';
import '../support/reads.dart';
import '../support/recorded_engine.dart';
import '../support/reply_changes.dart';

/// Fails unless what [make] makes is equal, with the same hash, each time it is made, and unequal
/// to each of [others], which each differ from it in one thing, with another hash.
///
/// Two values may share a hash and be right, so the last is more than a hash owes. It is asked
/// here because it is how a field left out of a `hashCode` shows: `Object.hash` mixes each field
/// in by steps that lose nothing, so two values that differ in one field differ in their hash.
void expectValue(Object Function() make, List<Object> others) {
  expect(make(), make());
  expect(make().hashCode, make().hashCode);
  for (int index = 0; index < others.length; index++) {
    expect(others[index], isNot(make()), reason: 'the difference $index');
    expect(make(), isNot(others[index]), reason: 'the difference $index');
    expect(
      others[index].hashCode,
      isNot(make().hashCode),
      reason: 'the hash of the difference $index',
    );
  }
}

void main() {
  group('the engine\'s ticks', () {
    test('are 254,016,000,000 a second', () {
      expect(EngineTicks.perSecond, 254016000000);
    });

    test('become seconds by one division, which gives the double the engine '
        'itself answers', () {
      expect(EngineTicks.toSeconds(0), 0.0);
      expect(EngineTicks.toSeconds(762048000000), 3.0);
      expect(EngineTicks.toSeconds(2531692800000), 9.966666666666667);
      expect(EngineTicks.toSeconds(2531692800000), 299 / 30);
      expect(EngineTicks.toSeconds(533433600000), 2.1);
      expect(EngineTicks.toSeconds(1261612800000), 4.966666666666667);
      // Frame 1 at 23.976 frames a second, in ticks and as the seconds a Dart double holds.
      expect(EngineTicks.toSeconds(10594584000), 1001 / 24000);
    });

    test('keep, as seconds, a double of their own each at an hour, which gives '
        'the tick back', () {
      const int hour = 3600 * EngineTicks.perSecond;
      expect(hour, 914457600000000);
      expect(EngineTicks.toSeconds(hour), 3600.0);
      for (int ticks = hour - 1000; ticks <= hour + 1000; ticks++) {
        final double seconds = EngineTicks.toSeconds(ticks);
        expect(
          seconds,
          lessThan(EngineTicks.toSeconds(ticks + 1)),
          reason: 'the tick after $ticks is another double',
        );
        expect((seconds * EngineTicks.perSecond).round(), ticks);
      }
      // What separates two doubles at an hour, against one tick: 2^-41 s, under an eighth of it.
      expect(3600.0 + 1 / (1 << 41) > 3600.0, isTrue);
      expect(3600.0 + 1 / (1 << 42) > 3600.0, isFalse);
      expect(8 / (1 << 41), lessThan(1 / EngineTicks.perSecond));
    });
  });

  group('each value equals another that holds the same, and no other:', () {
    test('the editor\'s', () {
      expectValue(
        () => ActiveCompositionState(
          active: 1,
          open: <int>[1, 2],
          recent: <int>[2],
        ),
        <Object>[
          const ActiveCompositionState(
            active: 2,
            open: <int>[1, 2],
            recent: <int>[2],
          ),
          const ActiveCompositionState(
            active: null,
            open: <int>[1, 2],
            recent: <int>[2],
          ),
          const ActiveCompositionState(
            active: 1,
            open: <int>[2, 1],
            recent: <int>[2],
          ),
          const ActiveCompositionState(
            active: 1,
            open: <int>[1, 2],
            recent: <int>[],
          ),
        ],
      );
      expectValue(() => const PropertyReference(layer: 1, uid: 2), <Object>[
        const PropertyReference(layer: 2, uid: 2),
        const PropertyReference(layer: 1, uid: 3),
      ]);
      expectValue(
        () => const KeyReference(layer: 1, property: 2, ticks: 3),
        <Object>[
          const KeyReference(layer: 9, property: 2, ticks: 3),
          const KeyReference(layer: 1, property: 9, ticks: 3),
          const KeyReference(layer: 1, property: 2, ticks: 9),
        ],
      );
      expectValue(
        () => const VertexReference(layer: 1, mask: 2, index: 3),
        <Object>[
          const VertexReference(layer: 9, mask: 2, index: 3),
          const VertexReference(layer: 1, mask: 9, index: 3),
          const VertexReference(layer: 1, mask: 2, index: 9),
        ],
      );
      CompositionSelection selection() => CompositionSelection(
        layers: <int>[1],
        properties: <PropertyReference>[
          const PropertyReference(layer: 1, uid: 2),
        ],
        keys: <KeyReference>[
          const KeyReference(layer: 1, property: 2, ticks: 3),
        ],
        vertices: <VertexReference>[
          const VertexReference(layer: 1, mask: 2, index: 3),
        ],
      );
      expectValue(selection, <Object>[
        CompositionSelection(
          layers: const <int>[2],
          properties: selection().properties,
          keys: selection().keys,
          vertices: selection().vertices,
        ),
        CompositionSelection(
          layers: selection().layers,
          keys: selection().keys,
          vertices: selection().vertices,
        ),
        CompositionSelection(
          layers: selection().layers,
          properties: selection().properties,
          vertices: selection().vertices,
        ),
        CompositionSelection(
          layers: selection().layers,
          properties: selection().properties,
          keys: selection().keys,
        ),
      ]);
      expectValue(
        () => SelectionState(
          active: selection(),
          others: <int, CompositionSelection>{7: selection()},
          projectItems: <int>[7],
        ),
        <Object>[
          SelectionState(
            others: <int, CompositionSelection>{7: selection()},
            projectItems: const <int>[7],
          ),
          SelectionState(active: selection(), projectItems: const <int>[7]),
          SelectionState(
            active: selection(),
            others: <int, CompositionSelection>{8: selection()},
            projectItems: const <int>[7],
          ),
          SelectionState(
            active: selection(),
            others: <int, CompositionSelection>{7: selection()},
          ),
        ],
      );
      expectValue(
        () => PlayheadState(composition: 1, times: <int, int>{1: 5}),
        <Object>[
          const PlayheadState(composition: 2, times: <int, int>{1: 5}),
          const PlayheadState(composition: 1, times: <int, int>{1: 6}),
          const PlayheadState(composition: 1, times: <int, int>{}),
        ],
      );
    });

    test('the project\'s', () {
      expectValue(() => const ItemSize(1, 2), <Object>[
        const ItemSize(2, 2),
        const ItemSize(1, 3),
      ]);
      ProjectItem item({
        int id = 1,
        String name = 'n',
        String type = 't',
        String label = 'l',
        bool missing = false,
        int? parent = 4,
        ItemSize? size = const ItemSize(1, 2),
        double? duration = 5,
        double? frameRate = 30,
        int? layerCount = 3,
      }) => ProjectItem(
        id: id,
        name: name,
        type: type,
        label: label,
        missing: missing,
        parent: parent,
        size: size,
        duration: duration,
        frameRate: frameRate,
        layerCount: layerCount,
      );
      expectValue(item, <Object>[
        item(id: 2),
        item(name: 'other'),
        item(type: 'other'),
        item(label: 'other'),
        item(missing: true),
        item(parent: null),
        item(size: null),
        item(duration: null),
        item(frameRate: 24),
        item(layerCount: 4),
      ]);
      expectValue(
        () => ProjectState(
          path: 'p',
          dirty: true,
          bitDepth: '8 bpc',
          items: <ProjectItem>[item()],
        ),
        <Object>[
          ProjectState(
            path: null,
            dirty: true,
            bitDepth: '8 bpc',
            items: <ProjectItem>[item()],
          ),
          ProjectState(
            path: 'p',
            dirty: false,
            bitDepth: '8 bpc',
            items: <ProjectItem>[item()],
          ),
          ProjectState(
            path: 'p',
            dirty: true,
            bitDepth: '16 bpc',
            items: <ProjectItem>[item()],
          ),
          ProjectState(
            path: 'p',
            dirty: true,
            bitDepth: '8 bpc',
            items: <ProjectItem>[item(id: 2)],
          ),
        ],
      );
      CompositionSummary summary({
        int id = 1,
        String name = 'n',
        ItemSize size = const ItemSize(1, 2),
        double duration = 5,
        double frameRate = 30,
        int layerCount = 3,
      }) => CompositionSummary(
        id: id,
        name: name,
        size: size,
        duration: duration,
        frameRate: frameRate,
        layerCount: layerCount,
      );
      expectValue(summary, <Object>[
        summary(id: 2),
        summary(name: 'other'),
        summary(size: const ItemSize(2, 2)),
        summary(duration: 6),
        summary(frameRate: 24),
        summary(layerCount: 4),
      ]);
      expectValue(
        () => CompositionsState(<CompositionSummary>[summary()]),
        <Object>[
          const CompositionsState(<CompositionSummary>[]),
          CompositionsState(<CompositionSummary>[summary(id: 2)]),
        ],
      );
    });

    test('a composition\'s', () {
      CompositionState settings({
        int width = 1,
        int height = 2,
        double frameRate = 30,
        double duration = 5,
        RgbColor background = const RgbColor(0, 0, 0),
        String resolution = 'Auto',
      }) => CompositionState(
        width: width,
        height: height,
        frameRate: frameRate,
        duration: duration,
        background: background,
        resolution: resolution,
      );
      expectValue(settings, <Object>[
        settings(width: 9),
        settings(height: 9),
        settings(frameRate: 24),
        settings(duration: 6),
        settings(background: const RgbColor(1, 0, 0)),
        settings(resolution: 'Half'),
      ]);
      expectValue(() => const WorkArea(start: 1, end: 2), <Object>[
        const WorkArea(start: 0, end: 2),
        const WorkArea(start: 1, end: 3),
      ]);
      expectValue(() => const TrackMatte(layer: 1, kind: 'k'), <Object>[
        const TrackMatte(layer: 2, kind: 'k'),
        const TrackMatte(layer: 1, kind: 'other'),
      ]);
      LayerSwitches switched({
        bool video = true,
        bool audio = true,
        bool solo = false,
        bool locked = false,
        bool shy = false,
        bool collapse = false,
        String quality = 'Best',
        String sampling = 'Bilinear',
        bool effects = true,
        String frameBlend = 'Off',
        bool motionBlur = false,
        bool adjustment = false,
        bool threeD = false,
        bool guide = false,
      }) => LayerSwitches(
        video: video,
        audio: audio,
        solo: solo,
        locked: locked,
        shy: shy,
        collapse: collapse,
        quality: quality,
        sampling: sampling,
        effects: effects,
        frameBlend: frameBlend,
        motionBlur: motionBlur,
        adjustment: adjustment,
        threeD: threeD,
        guide: guide,
      );
      expect(switched(), recordedSwitches);
      expectValue(switched, <Object>[
        switched(video: false),
        switched(audio: false),
        switched(solo: true),
        switched(locked: true),
        switched(shy: true),
        switched(collapse: true),
        switched(quality: 'Draft'),
        switched(sampling: 'Bicubic'),
        switched(effects: false),
        switched(frameBlend: 'Frame Mix'),
        switched(motionBlur: true),
        switched(adjustment: true),
        switched(threeD: true),
        switched(guide: true),
      ]);
      LayerState layer({
        int id = 1,
        int index = 1,
        String name = 'n',
        String type = 't',
        String label = 'l',
        double inPoint = 0,
        double outPoint = 10,
        double start = 0,
        double stretch = 100,
        String blendMode = 'Normal',
        LayerSwitches held = recordedSwitches,
        int? parent = 3,
        TrackMatte? trackMatte = const TrackMatte(layer: 1, kind: 'k'),
      }) => LayerState(
        id: id,
        index: index,
        name: name,
        type: type,
        label: label,
        inPoint: inPoint,
        outPoint: outPoint,
        start: start,
        stretch: stretch,
        blendMode: blendMode,
        switches: held,
        parent: parent,
        trackMatte: trackMatte,
      );
      expectValue(layer, <Object>[
        layer(id: 2),
        layer(index: 2),
        layer(name: 'other'),
        layer(type: 'other'),
        layer(label: 'other'),
        layer(inPoint: 1),
        layer(outPoint: 9),
        layer(start: 1),
        layer(stretch: 50),
        layer(blendMode: 'Multiply'),
        layer(held: switched(solo: true)),
        layer(parent: null),
        layer(trackMatte: null),
      ]);
      expectValue(() => CompositionLayers(<LayerState>[layer()]), <Object>[
        const CompositionLayers(<LayerState>[]),
        CompositionLayers(<LayerState>[layer(id: 2)]),
        CompositionLayers(<LayerState>[layer(), layer(id: 2)]),
      ]);
    });

    test('a property\'s', () {
      PropertyKey key({
        double time = 1,
        Object? value = const <double>[1, 2],
        String inInterpolation = 'Linear',
        String outInterpolation = 'Linear',
      }) => PropertyKey(
        time: time,
        value: value,
        inInterpolation: inInterpolation,
        outInterpolation: outInterpolation,
      );
      PropertyKeyframe keyframe({
        double time = 1,
        Object? value = const <double>[1, 2],
        String inInterpolation = 'Linear',
        String outInterpolation = 'Linear',
        double compTime = 1,
        double layerTime = 1,
      }) => PropertyKeyframe(
        time: time,
        value: value,
        inInterpolation: inInterpolation,
        outInterpolation: outInterpolation,
        compTime: compTime,
        layerTime: layerTime,
      );
      expectValue(key, <Object>[
        key(time: 2),
        key(value: const <double>[1, 3]),
        key(value: 1.0),
        key(inInterpolation: 'Hold'),
        key(outInterpolation: 'Hold'),
        // The same four things with a place in the composition's time are another kind of key.
        keyframe(),
      ]);
      expectValue(keyframe, <Object>[
        keyframe(compTime: 2),
        keyframe(layerTime: 2),
        // What it holds as any key does counts for it too: a keyframe given another value at the
        // same time is another keyframe.
        keyframe(time: 2),
        keyframe(value: const <double>[1, 3]),
        keyframe(inInterpolation: 'Hold'),
        keyframe(outInterpolation: 'Hold'),
        key(),
      ]);
      expectValue(() => const PropertyOption(value: 1, label: 'On'), <Object>[
        const PropertyOption(value: 2, label: 'On'),
        const PropertyOption(value: 1, label: 'Off'),
      ]);
      PropertyNode node({
        String path = 'a/b',
        String name = 'n',
        String match = 'm',
        int uid = 1,
        String? type = 'scalar',
        Object? value = 5.0,
        List<PropertyKey>? keys,
        List<PropertyOption> options = const <PropertyOption>[],
        String? expression,
        List<PropertyNode>? children,
        bool? enabled,
        PropertyMask? mask,
        String? effect,
        bool truncated = false,
      }) => PropertyNode(
        path: path,
        name: name,
        match: match,
        uid: uid,
        type: type,
        value: value,
        keys: keys ?? <PropertyKey>[key()],
        options: options,
        expression: expression,
        children: children,
        enabled: enabled,
        mask: mask,
        effect: effect,
        truncated: truncated,
      );
      expectValue(
        () => const PropertyMask(mode: 'Add', inverted: false),
        <Object>[
          const PropertyMask(mode: 'Subtract', inverted: false),
          const PropertyMask(mode: 'Add', inverted: true),
        ],
      );
      expectValue(node, <Object>[
        node(path: 'a/c'),
        node(name: 'other'),
        node(match: 'other'),
        node(uid: 2),
        node(type: 'vec3'),
        node(value: 6.0),
        node(keys: const <PropertyKey>[]),
        node(
          options: const <PropertyOption>[
            PropertyOption(value: 1, label: 'On'),
          ],
        ),
        node(expression: 'time*90'),
        node(children: const <PropertyNode>[]),
        node(enabled: true),
        node(mask: const PropertyMask(mode: 'Add', inverted: false)),
        node(effect: 'an.effect'),
        node(truncated: true),
      ]);
      // A node that holds one of them differs from one that holds another of it.
      expectValue(
        () => node(
          expression: 'time*90',
          mask: const PropertyMask(mode: 'Add', inverted: false),
          effect: 'an.effect',
        ),
        <Object>[
          node(
            expression: 'time',
            mask: const PropertyMask(mode: 'Add', inverted: false),
            effect: 'an.effect',
          ),
          node(
            expression: 'time*90',
            mask: const PropertyMask(mode: 'Add', inverted: true),
            effect: 'an.effect',
          ),
          node(
            expression: 'time*90',
            mask: const PropertyMask(mode: 'Add', inverted: false),
            effect: 'another.effect',
          ),
        ],
      );
      expectValue(
        () => node(children: <PropertyNode>[node()], enabled: true),
        <Object>[
          node(children: <PropertyNode>[node(uid: 2)], enabled: true),
          node(children: const <PropertyNode>[], enabled: true),
        ],
      );
      // What a failed expectation prints of a node says what sets it apart.
      expect(
        '${node(expression: 'time*90')}',
        'PropertyNode(a/b: 5.0, expression: time*90)',
      );
      expect(
        '${node(
          children: const <PropertyNode>[],
          mask: const PropertyMask(mode: 'Add', inverted: true),
          truncated: true,
        )}',
        'PropertyNode(group a/b, 0 children, truncated, '
            'PropertyMask(mode: Add, inverted: true))',
      );
      expect(
        '${node(children: const <PropertyNode>[], effect: 'an.effect')}',
        'PropertyNode(group a/b, 0 children, effect: an.effect)',
      );
      expect(node().isGroup, isFalse);
      expect(node(children: const <PropertyNode>[]).isGroup, isTrue);
      expectValue(() => LayerPropertiesState(node(), time: 1), <Object>[
        LayerPropertiesState(node(uid: 2), time: 1),
        LayerPropertiesState(node(), time: 2),
      ]);
      PropertyState property({
        int uid = 1,
        String type = 'scalar',
        Object? value = 5.0,
        bool animated = true,
        double time = 0,
        List<PropertyKeyframe>? keys,
        String? expression,
        Object? evaluated,
        String? expressionError,
      }) => PropertyState(
        uid: uid,
        type: type,
        value: value,
        animated: animated,
        time: time,
        keys: keys ?? <PropertyKeyframe>[keyframe()],
        expression: expression,
        evaluated: evaluated,
        expressionError: expressionError,
      );
      expectValue(property, <Object>[
        property(uid: 2),
        property(type: 'vec3'),
        property(value: 6.0),
        property(animated: false),
        property(time: 1),
        property(keys: const <PropertyKeyframe>[]),
        property(expression: 'time'),
        property(evaluated: 6.0),
        property(expressionError: 'no'),
      ]);
      // What an expression gives is compared as JSON is, by what it holds: a list made anew is the
      // same value, and one that differs in an item is another.
      expectValue(() => property(evaluated: <double>[1, 2]), <Object>[
        property(evaluated: <double>[1, 3]),
        property(),
      ]);
      expectValue(
        () => property(expression: 'time', expressionError: 'no'),
        <Object>[property(expression: 'time', expressionError: 'never')],
      );
      // What a failed expectation prints of a property says what its expression made of it.
      expect(
        '${property()}',
        'PropertyState(uid: 1, type: scalar, value: 5.0, animated: true, '
            'keys: 1)',
      );
      expect(
        '${property(expression: 'time', evaluated: 2.5)}',
        'PropertyState(uid: 1, type: scalar, value: 5.0, animated: true, '
            'keys: 1, expression: time, evaluated: 2.5)',
      );
      expect(
        '${property(expression: '1 +', evaluated: 5.0, expressionError: 'no')}',
        'PropertyState(uid: 1, type: scalar, value: 5.0, animated: true, '
            'keys: 1, expression: 1 +, evaluated: 5.0, expressionError: no)',
      );
    });
  });

  group('what a slice holds cannot be changed:', () {
    Matcher refuses = throwsUnsupportedError;

    test('the lists and maps of a value read from the engine', () {
      final StateAnswer state = parse(
        const ReadState(),
        recorded('facts.fields.0.get_state'),
      );
      expect(() => state.active.open.add(9), refuses);
      expect(() => state.active.recent.clear(), refuses);
      expect(() => state.selection.active.layers.add(9), refuses);
      expect(() => state.selection.active.properties.clear(), refuses);
      expect(() => state.selection.active.keys.clear(), refuses);
      expect(() => state.selection.active.vertices.clear(), refuses);
      expect(() => state.selection.others.remove(177), refuses);
      expect(() => state.selection.others[177]!.layers.add(9), refuses);
      expect(() => state.selection.projectItems.add(9), refuses);
      expect(() => state.playhead.times[5] = 1, refuses);

      final ProjectAnswer project = parse(
        const ReadProject(),
        recorded('facts.fields.1.get_project'),
      );
      expect(() => project.project.items.removeLast(), refuses);
      expect(() => project.compositions.compositions.removeLast(), refuses);

      final CompositionAnswer composition = parse(
        const ReadComposition(1),
        recorded('facts.fields.2.get_comp'),
      );
      expect(() => composition.layers.layers.removeLast(), refuses);
    });

    test(
      'a property\'s value, its keyframes and its tree, all the way down',
      () {
        final PropertyState property = parse(
          const ReadProperty(1, 91, 'transform/position'),
          recorded('facts.same.2.get_property'),
        );
        expect(() => (property.value! as List<Object?>)[0] = 1, refuses);
        expect(() => property.keys.clear(), refuses);
        final PropertyState driven = parse(
          const ReadProperty(1, 91, 'transform/position'),
          withExpression(
            recorded('facts.same.2.get_property'),
            text: '[time*90 + 100, 540]',
            evaluated: <double>[100, 540, 0],
          ),
        );
        expect(() => (driven.evaluated! as List<Object?>)[0] = 1, refuses);
        expect(
          () => (property.keys.first.value! as List<Object?>).add(1),
          refuses,
        );

        final PropertyNode root = parse(
          const ReadLayerProperties(1, 91, 16),
          recorded('facts.same.0.get_layer'),
        ).root;
        final PropertyNode position = root.children![2].children![1];
        expect(() => root.children!.clear(), refuses);
        expect(() => root.children![2].children!.clear(), refuses);
        expect(() => (position.value! as List<Object?>)[0] = 1, refuses);
        expect(() => position.keys.clear(), refuses);
        expect(() => root.children![3].children![0].options.clear(), refuses);
      },
    );

    test('JSON is frozen and compared by what it holds', () {
      final Object? frozen = frozenJson(<String, Object?>{
        'a': <Object?>[
          1,
          <String, Object?>{'b': <Object?>[]},
        ],
      });
      final Map<Object?, Object?> top = frozen! as Map<Object?, Object?>;
      final List<Object?> list = top['a']! as List<Object?>;
      expect(() => top['c'] = 1, refuses);
      expect(() => list.add(1), refuses);
      expect(() => (list[1]! as Map<Object?, Object?>)['d'] = 1, refuses);

      Object? made() => <String, Object?>{
        'a': <Object?>[1, 'x', null, true],
        'b': <String, Object?>{'c': 2.5},
      };
      expect(jsonEquals(made(), made()), isTrue);
      expect(jsonHash(made()), jsonHash(made()));
      expect(jsonEquals(frozenJson(made()), made()), isTrue);
      expect(jsonEquals(1, 1.0), isTrue);
      expect(jsonHash(1), jsonHash(1.0));
      for (final Object? other in <Object?>[
        <String, Object?>{
          'a': <Object?>[1, 'x', null, false],
          'b': <String, Object?>{'c': 2.5},
        },
        <String, Object?>{
          'a': <Object?>[1, 'x', null],
          'b': <String, Object?>{'c': 2.5},
        },
        <String, Object?>{
          'a': <Object?>[1, 'x', null, true],
          'b': <String, Object?>{'d': 2.5},
        },
        <String, Object?>{
          'a': <Object?>[1, 'x', null, true],
        },
        <String, Object?>{
          'a': <Object?>[1, 'x', null, true],
          'b': <String, Object?>{'c': null},
        },
        <Object?>[],
        null,
      ]) {
        expect(jsonEquals(made(), other), isFalse, reason: '$other');
        expect(jsonEquals(other, made()), isFalse, reason: '$other');
      }
      expect(
        jsonEquals(<String, Object?>{'c': null}, <String, Object?>{'d': null}),
        isFalse,
        reason: 'a key that is not there is not one that holds null',
      );
    });
  });

  test('the playhead of a composition whose time never moved, and of none, is '
      '0', () {
    const PlayheadState playhead = PlayheadState(
      composition: 1,
      times: <int, int>{177: 254016000000},
    );
    expect(playhead.ticks, 0);
    expect(playhead.seconds, 0.0);
    expect(playhead.ticksOf(177), 254016000000);
    expect(playhead.secondsOf(177), 1.0);
    expect(playhead.ticksOf(5), 0);
    const PlayheadState none = PlayheadState(
      composition: null,
      times: <int, int>{177: 254016000000},
    );
    expect(none.ticks, 0);
    expect(none.secondsOf(null), 0.0);
  });
}
