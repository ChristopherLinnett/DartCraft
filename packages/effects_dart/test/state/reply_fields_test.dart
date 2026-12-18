// Every field the slices read, read by name from a reply the engine really gave: the value the
// reply holds for it, and the refusal that names it when the reply calls it something else.

import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_parsers.dart';
import 'package:effects_dart/src/state/reply_value.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/conformance/corpus_files.dart'
    show containerMarker;
import '../support/expectations.dart';
import '../support/reads.dart';
import '../support/recorded_engine.dart';
import '../support/recorded_session.dart';
import '../support/reply_changes.dart';

/// [path] as a refusal names it: `items[0].id`.
String named(List<Object> path) {
  final StringBuffer name = StringBuffer();
  for (final Object step in path) {
    name.write(switch (step) {
      final int index => '[$index]',
      _ => name.isEmpty ? '$step' : '.$step',
    });
  }
  return name.toString();
}

/// Fails unless [read], given [line] with each field of [fields] renamed in turn, refuses the reply
/// by the name of that field and of what it expected there.
void expectReadByName<R extends Object>(
  DocumentRead<R> read,
  String line,
  Map<List<Object>, String> fields,
) {
  fields.forEach((List<Object> path, String expected) {
    final String words =
        '`${read.tool}`: the engine replied with nothing for `${named(path)}` '
        'where $expected was expected';
    expect(
      () => parse(read, renamed(line, path)),
      throwsA(internalError(words)),
      reason: named(path),
    );
  });
}

/// Fails unless [read] reads each field of [fields], which a reply may leave out: given [line] with
/// the field renamed, it refuses the reply or makes another value of it.
void expectReadWhenPresent<R extends Object>(
  DocumentRead<R> read,
  String line,
  List<List<Object>> fields,
  Object? Function(R value) part,
) {
  final Object? whole = part(parse(read, line));
  for (final List<Object> path in fields) {
    Object? withoutIt;
    try {
      withoutIt = part(parse(read, renamed(line, path)));
    } on InternalErrorException {
      continue;
    }
    expect(withoutIt, isNot(whole), reason: named(path));
  }
}

/// Fails unless [read], given [line] with the value at each of [paths] in turn no list of as many
/// numbers as [count] says in words, refuses the reply by the name of what is wrong. The line holds
/// such a list there.
void expectNumbers<R extends Object>(
  DocumentRead<R> read,
  String line,
  int count,
  String words,
  List<List<Object>> paths,
) {
  final List<Object?> numbers = List<Object?>.filled(count, 1.5);
  for (final List<Object> path in paths) {
    for (final (List<Object?> given, String came, String where, String expected)
        in <(List<Object?>, String, String, String)>[
          (<Object?>[], 'a list', '', 'a list of $words numbers'),
          (numbers.sublist(1), 'a list', '', 'a list of $words numbers'),
          (
            <Object?>[...numbers, 1.5],
            'a list',
            '',
            'a list of $words numbers',
          ),
          (
            <Object?>[...numbers.sublist(1), 'left'],
            'text',
            '[${count - 1}]',
            'a number',
          ),
        ]) {
      expect(
        () => parse(read, withField(line, path, given)),
        throwsA(
          internalError(
            '`${read.tool}`: the engine replied with $came for '
            '`${named(path)}$where` where $expected was expected',
          ),
        ),
        reason: '${named(path)} as $given',
      );
    }
  }
}

LayerState layer(int id, int index, String name, String type, String label) =>
    LayerState(
      id: id,
      index: index,
      name: name,
      type: type,
      label: label,
      inPoint: 0,
      outPoint: 10,
      start: 0,
      stretch: 100,
      blendMode: 'Normal',
      switches: recordedSwitches,
    );

ProjectItem solid(int id, String name) => ProjectItem(
  id: id,
  name: name,
  type: 'Solid',
  label: 'Red',
  missing: false,
  parent: 41,
  size: const ItemSize(1920, 1080),
);

void main() {
  group('the editor\'s state', () {
    const ReadState read = ReadState();
    final String line = recorded('facts.fields.0.get_state');

    test('holds what the engine answered', () {
      final StateAnswer answer = parse(read, line);
      expect(
        answer.active,
        const ActiveCompositionState(
          active: 1,
          open: <int>[1, 177],
          recent: <int>[177],
        ),
      );
      expect(
        answer.selection,
        const SelectionState(
          active: CompositionSelection(layers: <int>[345]),
          others: <int, CompositionSelection>{
            177: CompositionSelection(
              layers: <int>[314],
              properties: <PropertyReference>[
                PropertyReference(layer: 242, uid: 341),
              ],
            ),
          },
          projectItems: <int>[177],
        ),
      );
      expect(
        answer.playhead,
        const PlayheadState(composition: 1, times: <int, int>{}),
      );
    });

    test('holds the identity of the project the engine answered, and refuses '
        'a reply that holds none', () {
      expect(
        parse(read, withField(line, <Object>['projectEpoch'], 7)).projectEpoch,
        7,
      );
      expect(
        () => read.parse(ReplyValue(read.tool, jsonOf(line))),
        throwsA(
          internalError(
            '`get_state`: the engine replied with nothing for `projectEpoch` '
            'where a whole number was expected; a transport must pass on the '
            "engine's project identity, which it answers with every read of "
            'the state',
          ),
        ),
        reason: 'a recording of the engine\'s own command line holds none',
      );
    });

    test('reads every field by its name', () {
      expectReadByName(read, line, <List<Object>, String>{
        <Object>['state']: 'an object',
        <Object>['state', 'active_comp']: 'a whole number',
        <Object>['state', 'open_comps']: 'a list',
        <Object>['state', 'recent_comps']: 'a list',
        <Object>['state', 'selected_layers']: 'a list',
        <Object>['state', 'selected_props']: 'a list',
        <Object>['state', 'selected_keys']: 'a list',
        <Object>['state', 'selected_vertices']: 'a list',
        <Object>['state', 'comp_selections']: 'an object',
        <Object>['state', 'comp_selections', '177', 'layers']: 'a list',
        <Object>['state', 'comp_selections', '177', 'props']: 'a list',
        <Object>['state', 'comp_selections', '177', 'keys']: 'a list',
        <Object>['state', 'comp_selections', '177', 'vertices']: 'a list',
        <Object>['state', 'project_selection']: 'a list',
        <Object>['state', 'times']: 'an object',
      });
    });

    test('reads the playhead in ticks, which are seconds as the engine itself '
        'answers them', () {
      // The same moment, as the state's ticks and as the project's seconds.
      for (final (String state, String project) in <(String, String)>[
        ('facts.playhead.1.get_state', 'facts.playhead.2.get_project'),
        ('facts.time.go.5.get_state', 'facts.time.go.6.get_project'),
      ]) {
        final PlayheadState playhead = parse(read, recorded(state)).playhead;
        final Object? seconds = jsonOf(recorded(project))['time'];
        expect(playhead.seconds, seconds, reason: state);
        expect(playhead.secondsOf(177), seconds, reason: state);
      }
      final PlayheadState moved = parse(
        read,
        recorded('facts.time.go.5.get_state'),
      ).playhead;
      expect(moved.times, <int, int>{1: 2531692800000, 177: 2531692800000});
      expect(moved.ticks, 2531692800000);
      expect(moved.seconds, 299 / 30);
      expect(
        parse(read, recorded('facts.playhead.1.get_state')).playhead.seconds,
        3.0,
      );
    });

    test(
      'reads a selected keyframe and a selected vertex, which the recordings '
      'never hold, as the engine\'s own state writes them',
      () {
        final String selected = withField(
          withField(
            line,
            <Object>['state', 'selected_keys'],
            <Object?>[
              <String, Object?>{'layer': 91, 'prop': 96, 'time': 1143072000000},
            ],
          ),
          <Object>['state', 'selected_vertices'],
          <Object?>[
            <String, Object?>{'layer': 91, 'mask': 120, 'index': 2},
          ],
        );
        final CompositionSelection active = parse(
          read,
          selected,
        ).selection.active;
        expect(active.keys, const <KeyReference>[
          KeyReference(layer: 91, property: 96, ticks: 1143072000000),
        ]);
        expect(active.keys.single.seconds, 4.5);
        expect(active.vertices, const <VertexReference>[
          VertexReference(layer: 91, mask: 120, index: 2),
        ]);
        expectReadByName(read, selected, <List<Object>, String>{
          <Object>['state', 'selected_keys', 0, 'layer']: 'a whole number',
          <Object>['state', 'selected_keys', 0, 'prop']: 'a whole number',
          <Object>['state', 'selected_keys', 0, 'time']: 'a whole number',
          <Object>['state', 'selected_vertices', 0, 'layer']: 'a whole number',
          <Object>['state', 'selected_vertices', 0, 'mask']: 'a whole number',
          <Object>['state', 'selected_vertices', 0, 'index']: 'a whole number',
        });
      },
    );
  });

  group('the project', () {
    const ReadProject read = ReadProject();
    final String line = recorded('facts.fields.1.get_project');

    test('holds what the engine answered', () {
      final ProjectAnswer answer = parse(read, line);
      expect(
        answer.project,
        ProjectState(
          path: null,
          dirty: true,
          bitDepth: '8 bpc',
          items: <ProjectItem>[
            const ProjectItem(
              id: 1,
              name: 'C0',
              type: 'Composition',
              label: 'Sandstone',
              missing: false,
              size: ItemSize(1920, 1080),
              duration: 10,
              frameRate: 30,
              layerCount: 7,
            ),
            const ProjectItem(
              id: 41,
              name: 'Solids',
              type: 'Folder',
              label: 'Yellow',
              missing: false,
            ),
            solid(42, 'L0_1'),
            solid(66, 'L0_2'),
            solid(90, 'L0_3'),
            solid(114, 'L0_4'),
            const ProjectItem(
              id: 177,
              name: 'C1',
              type: 'Composition',
              label: 'Sandstone',
              missing: false,
              size: ItemSize(1920, 1080),
              duration: 10,
              frameRate: 30,
              layerCount: 6,
            ),
            solid(217, 'L1_1'),
            solid(241, 'L1_2'),
            solid(265, 'L1_3'),
            solid(289, 'L1_4'),
            solid(313, 'L1_5'),
          ],
        ),
      );
      expect(
        answer.compositions,
        const CompositionsState(<CompositionSummary>[
          CompositionSummary(
            id: 1,
            name: 'C0',
            size: ItemSize(1920, 1080),
            duration: 10,
            frameRate: 30,
            layerCount: 7,
          ),
          CompositionSummary(
            id: 177,
            name: 'C1',
            size: ItemSize(1920, 1080),
            duration: 10,
            frameRate: 30,
            layerCount: 6,
          ),
        ]),
      );
    });

    test('reads every field by its name', () {
      expectReadByName(read, line, <List<Object>, String>{
        <Object>['path']: 'text',
        <Object>['dirty']: 'a bool',
        <Object>['bitDepth']: 'text',
        <Object>['items']: 'a list',
        <Object>['items', 0, 'id']: 'a whole number',
        <Object>['items', 0, 'name']: 'text',
        <Object>['items', 0, 'type']: 'text',
        <Object>['items', 0, 'parent']: 'a whole number',
        <Object>['items', 0, 'label']: 'text',
        <Object>['items', 0, 'missing']: 'a bool',
        // What an item may leave out, a composition must hold.
        <Object>['items', 0, 'size']: 'a list',
        <Object>['items', 0, 'duration']: 'a number',
        <Object>['items', 0, 'frameRate']: 'a number',
        <Object>['items', 0, 'layers']: 'a whole number',
      });
      expectReadWhenPresent(read, line, <List<Object>>[
        <Object>['items', 2, 'size'],
      ], (ProjectAnswer answer) => answer.project);
    });

    test('holds the identity of the project the engine answered, and refuses '
        'a reply that holds none', () {
      expect(
        parse(read, withField(line, <Object>['projectEpoch'], 7)).projectEpoch,
        7,
      );
      expect(
        () => read.parse(ReplyValue(read.tool, jsonOf(line))),
        throwsA(
          internalError(
            '`get_project`: the engine replied with nothing for `projectEpoch` '
            'where a whole number was expected; a transport must pass on the '
            "engine's project identity, which it answers with every read of "
            'the state',
          ),
        ),
        reason: 'a recording of the engine\'s own command line holds none',
      );
    });

    test('holds the path of a project that is saved', () {
      expect(
        parse(read, savedAt(line, 'folder/saved.ecproj')).project,
        isA<ProjectState>()
            .having((ProjectState p) => p.path, 'path', 'folder/saved.ecproj')
            .having((ProjectState p) => p.dirty, 'dirty', false),
      );
    });
  });

  group('a composition', () {
    const ReadComposition read = ReadComposition(1);
    final String line = recorded('facts.fields.2.get_comp');

    test('holds what the engine answered', () {
      final CompositionAnswer answer = parse(read, line);
      expect(
        answer.settings,
        const CompositionState(
          width: 1920,
          height: 1080,
          frameRate: 30,
          duration: 10,
          background: RgbColor(0, 0, 0),
          resolution: 'Auto',
        ),
      );
      expect(answer.workArea, const WorkArea(start: 0, end: 10));
      expect(
        answer.layers,
        CompositionLayers(<LayerState>[
          layer(345, 1, 'C1', 'Composition', 'Sandstone'),
          layer(138, 2, 'L0_5', 'Text', 'Red'),
          layer(115, 3, 'L0_4', 'Solid', 'Red'),
          layer(91, 4, 'L0_3', 'Solid', 'Red'),
          layer(67, 5, 'L0_2', 'Solid', 'Red'),
          layer(43, 6, 'L0_1', 'Solid', 'Red'),
          layer(2, 7, 'L0_0', 'Text', 'Red'),
        ]),
      );
    });

    test('reads every field by its name', () {
      expectReadByName(read, line, <List<Object>, String>{
        <Object>['width']: 'a whole number',
        <Object>['height']: 'a whole number',
        <Object>['frameRate']: 'a number',
        <Object>['duration']: 'a number',
        <Object>['background']: 'a list',
        <Object>['resolution']: 'text',
        <Object>['workArea']: 'a list',
        <Object>['layers']: 'a list',
        <Object>['layers', 0, 'id']: 'a whole number',
        <Object>['layers', 0, 'index']: 'a whole number',
        <Object>['layers', 0, 'name']: 'text',
        <Object>['layers', 0, 'type']: 'text',
        <Object>['layers', 0, 'label']: 'text',
        <Object>['layers', 0, 'in']: 'a number',
        <Object>['layers', 0, 'out']: 'a number',
        <Object>['layers', 0, 'start']: 'a number',
        <Object>['layers', 0, 'stretch']: 'a number',
        <Object>['layers', 0, 'blendMode']: 'text',
        <Object>['layers', 0, 'parent']: 'a whole number',
        <Object>['layers', 0, 'trackMatte']: 'an object',
        <Object>['layers', 0, 'switches']: 'an object',
        <Object>['layers', 0, 'switches', 'video']: 'a bool',
        <Object>['layers', 0, 'switches', 'audio']: 'a bool',
        <Object>['layers', 0, 'switches', 'solo']: 'a bool',
        <Object>['layers', 0, 'switches', 'locked']: 'a bool',
        <Object>['layers', 0, 'switches', 'shy']: 'a bool',
        <Object>['layers', 0, 'switches', 'collapse']: 'a bool',
        <Object>['layers', 0, 'switches', 'quality']: 'text',
        <Object>['layers', 0, 'switches', 'sampling']: 'text',
        <Object>['layers', 0, 'switches', 'effects']: 'a bool',
        <Object>['layers', 0, 'switches', 'frame_blend']: 'text',
        <Object>['layers', 0, 'switches', 'motion_blur']: 'a bool',
        <Object>['layers', 0, 'switches', 'adjustment']: 'a bool',
        <Object>['layers', 0, 'switches', 'three_d']: 'a bool',
        <Object>['layers', 0, 'switches', 'guide']: 'a bool',
      });
    });

    test(
      'reads a parent and a track matte, which the recordings never hold, as '
      'the engine writes them',
      () {
        final String held = withField(
          withField(line, <Object>['layers', 1, 'parent'], 345),
          <Object>['layers', 1, 'trackMatte'],
          <String, Object?>{'layer': 115, 'kind': 'Alpha Matte'},
        );
        final LayerState second = parse(read, held).layers.layers[1];
        expect(second.parent, 345);
        expect(
          second.trackMatte,
          const TrackMatte(layer: 115, kind: 'Alpha Matte'),
        );
        expectReadByName(read, held, <List<Object>, String>{
          <Object>['layers', 1, 'trackMatte', 'layer']: 'a whole number',
          <Object>['layers', 1, 'trackMatte', 'kind']: 'text',
        });
      },
    );

    test(
      'refuses a size, a colour or a work area of the wrong length by name',
      () {
        String words(String field, String expected) =>
            '`get_comp`: the engine replied with a list for `$field` where '
            '$expected was expected';
        expect(
          () => parse(read, withField(line, <Object>['workArea'], <double>[1])),
          throwsA(internalError(words('workArea', 'a start and an end'))),
        );
        expect(
          () => parse(
            read,
            withField(line, <Object>['background'], <double>[0, 0, 0, 1]),
          ),
          throwsA(
            internalError(words('background', 'a red, a green and a blue')),
          ),
        );
        expect(
          () => parse(
            const ReadProject(),
            withField(
              recorded('facts.fields.1.get_project'),
              <Object>['items', 0, 'size'],
              <int>[1920],
            ),
          ),
          throwsA(
            internalError(
              '`get_project`: the engine replied with a list for '
              '`items[0].size` where a width and a height was expected',
            ),
          ),
        );
      },
    );
  });

  group('a layer\'s property tree', () {
    const ReadLayerProperties read = ReadLayerProperties(1, 91, 16);
    final String line = recorded('facts.same.0.get_layer');
    const List<Object> transform = <Object>['properties', 'children', 2];
    const List<Object> position = <Object>[...transform, 'children', 1];
    const List<Object> castsShadows = <Object>[
      'properties',
      'children',
      3,
      'children',
      0,
    ];

    test('holds the time the engine read the values at', () {
      expect(parse(read, line).time, 9.966666666666667);
      expect(parse(read, withField(line, <Object>['time'], 3.5)).time, 3.5);
    });

    test('is refused when a vector in it, a value or a keyframe\'s, is not as '
        'many numbers as the vector has parts', () {
      expectNumbers(read, line, 3, 'three', <List<Object>>[
        <Object>[...position, 'value'],
        <Object>[...position, 'keys', 0, 'value'],
      ]);
    });

    test('holds what the engine answered', () {
      final PropertyNode root = parse(read, line).root;
      expect(root.path, '');
      expect(root.name, 'L0_3');
      expect(root.match, 'layer');
      expect(root.uid, 92);
      expect(root.enabled, isTrue);
      expect(root.isGroup, isTrue);
      expect(root.truncated, isFalse);
      expect(root.children!.map((PropertyNode node) => node.path), <String>[
        'masks',
        'effects',
        'transform',
        'materialOptions',
      ]);
      expect(
        root.children![0],
        const PropertyNode(
          path: 'masks',
          name: 'Masks',
          match: 'masks',
          uid: 93,
          children: <PropertyNode>[],
          enabled: true,
        ),
      );
      final PropertyNode transformGroup = root.children![2];
      expect(transformGroup.children, hasLength(8));
      expect(
        transformGroup.children![1],
        const PropertyNode(
          path: 'transform/position',
          name: 'Position',
          match: 'position',
          uid: 96,
          type: 'vec3',
          value: <double>[10, 5, 0],
          keys: <PropertyKey>[
            PropertyKey(
              time: 0,
              value: <double>[0, 0, 0],
              inInterpolation: 'Linear',
              outInterpolation: 'Linear',
            ),
            PropertyKey(
              time: 4.5,
              value: <double>[10, 5, 0],
              inInterpolation: 'Linear',
              outInterpolation: 'Linear',
            ),
          ],
        ),
      );
      expect(
        root.children![3].children![0],
        const PropertyNode(
          path: 'materialOptions/castsShadows',
          name: 'Casts Shadows',
          match: 'castsShadows',
          uid: 105,
          type: 'enum',
          value: 0,
          options: <PropertyOption>[
            PropertyOption(value: 0, label: 'Off'),
            PropertyOption(value: 1, label: 'On'),
            PropertyOption(value: 2, label: 'Only'),
          ],
        ),
      );
    });

    test('reads every field by its name', () {
      expectReadByName(read, line, <List<Object>, String>{
        <Object>['properties']: 'an object',
        <Object>['time']: 'a number',
        <Object>['properties', 'path']: 'text',
        <Object>['properties', 'name']: 'text',
        <Object>['properties', 'match']: 'text',
        <Object>['properties', 'uid']: 'a whole number',
        <Object>['properties', 'enabled']: 'a bool',
        <Object>[...transform, 'enabled']: 'a bool',
        <Object>[...position, 'path']: 'text',
        <Object>[...position, 'name']: 'text',
        <Object>[...position, 'match']: 'text',
        <Object>[...position, 'uid']: 'a whole number',
        <Object>[...position, 'type']: 'text',
        <Object>[...position, 'value']: 'a value',
        <Object>[...position, 'keys', 0, 'time']: 'a number',
        <Object>[...position, 'keys', 0, 'value']: 'a value',
        <Object>[...position, 'keys', 0, 'in']: 'text',
        <Object>[...position, 'keys', 0, 'out']: 'text',
        <Object>[...castsShadows, 'options', 0, 'value']: 'a value',
        <Object>[...castsShadows, 'options', 0, 'label']: 'text',
      });
      expectReadWhenPresent(read, line, <List<Object>>[
        <Object>['properties', 'children'],
        <Object>[...transform, 'children'],
        <Object>[...position, 'keys'],
        <Object>[...castsShadows, 'options'],
      ], (LayerPropertiesState tree) => tree);
    });

    test(
      'says whose it is by its layer\'s id, read by name: the engine '
      'answers a number that is no layer\'s id with the layer at that place',
      () {
        ReplyValue reply(String line) =>
            ReplyValue(read.tool, jsonDecode(textOf(line)));
        expect(read.answersAnotherLayer(reply(line)), isFalse);
        expect(
          const ReadLayerProperties(1, 4, 16).answersAnotherLayer(reply(line)),
          isTrue,
        );
        expect(
          () => read.answersAnotherLayer(reply(renamed(line, <Object>['id']))),
          throwsA(
            internalError(
              '`get_layer`: the engine replied with nothing for `id` where a '
              'whole number was expected',
            ),
          ),
        );
      },
    );

    test('reads a group the tree was not read deep enough to open as '
        'truncated, as the engine writes one', () {
      final String shallow = truncatedAt(line, 1);
      final PropertyNode root = parse(read, shallow).root;
      expect(root.truncated, isFalse);
      // A group with nothing in it has nothing left out.
      expect(
        <String, bool>{
          for (final PropertyNode group in root.children!)
            group.path: group.truncated,
        },
        <String, bool>{
          'masks': false,
          'effects': false,
          'transform': true,
          'materialOptions': true,
        },
      );
      for (final PropertyNode group in root.children!) {
        expect(group.children, isEmpty, reason: group.path);
        expect(group.isGroup, isTrue, reason: group.path);
      }
      expectReadWhenPresent(read, shallow, <List<Object>>[
        <Object>[...transform, 'truncated'],
      ], (LayerPropertiesState tree) => tree);
      expect(parse(read, truncatedAt(line, 0)).root.truncated, isTrue);
      expect(parse(read, truncatedAt(line, 2)), parse(read, line));
    });

    group('holds what the recordings never do, as the engine writes it:', () {
      const List<Object> mask = <Object>[
        'properties',
        'children',
        0,
        'children',
        0,
      ];
      const List<Object> effect = <Object>[
        'properties',
        'children',
        1,
        'children',
        0,
      ];
      // A property with an expression, a layer with a mask that subtracts and is inverted, and an
      // instance of an effect: the leaf's field and the two groups the engine writes for them.
      final String held = withEffect(
        withMask(
          withField(line, <Object>[...position, 'expression'], 'time*90'),
          name: 'Mask 1',
          mode: 'Subtract',
          inverted: true,
          uid: 120,
        ),
        effect: 'ec.blur.gaussian',
        name: 'Gaussian Blur',
        uid: 130,
      );

      test('a property\'s expression, a mask\'s mode and whether it is '
          'inverted, and the effect a group is an instance of', () {
        final PropertyNode root = parse(read, held).root;
        final PropertyNode positionLeaf = root.children![2].children![1];
        expect(positionLeaf.expression, 'time*90');
        expect(positionLeaf.mask, isNull);
        expect(positionLeaf.effect, isNull);
        expect(root.children![0].children, const <PropertyNode>[
          PropertyNode(
            path: 'masks/mask',
            name: 'Mask 1',
            match: 'mask',
            uid: 120,
            children: <PropertyNode>[],
            enabled: true,
            mask: PropertyMask(mode: 'Subtract', inverted: true),
            truncated: true,
          ),
        ]);
        expect(root.children![1].children, const <PropertyNode>[
          PropertyNode(
            path: 'effects/#1',
            name: 'Gaussian Blur',
            match: 'ec.blur.gaussian',
            uid: 130,
            children: <PropertyNode>[],
            enabled: true,
            effect: 'ec.blur.gaussian',
            truncated: true,
          ),
        ]);
        // A second mask is named by its number, and nothing of the first is the second's.
        final PropertyNode second = parse(
          read,
          withMask(
            held,
            name: 'Mask 2',
            mode: 'Add',
            inverted: false,
            uid: 121,
          ),
        ).root.children![0].children![1];
        expect(second.path, 'masks/mask#2');
        expect(second.mask, const PropertyMask(mode: 'Add', inverted: false));
      });

      test('each of which the recorded tree, which has none, holds as '
          'nothing', () {
        void visit(PropertyNode node) {
          expect(node.expression, isNull, reason: node.path);
          expect(node.mask, isNull, reason: node.path);
          expect(node.effect, isNull, reason: node.path);
          node.children?.forEach(visit);
        }

        visit(parse(read, line).root);
      });

      test('each read by its name', () {
        expectReadByName(read, held, <List<Object>, String>{
          <Object>[...mask, 'mask', 'mode']: 'text',
          <Object>[...mask, 'mask', 'inverted']: 'a bool',
        });
        expectReadWhenPresent(read, held, <List<Object>>[
          <Object>[...position, 'expression'],
          <Object>[...mask, 'mask'],
          <Object>[...effect, 'effect'],
        ], (LayerPropertiesState tree) => tree);
      });

      test('each refused by name when it is of the wrong kind', () {
        final Map<(List<Object>, Object?), String> wrong =
            <(List<Object>, Object?), String>{
              (<Object>[...position, 'expression'], 90):
                  '`get_layer`: the engine replied with a number for '
                  '`properties.children[2].children[1].expression` where '
                  'text was expected',
              (<Object>[...mask, 'mask'], 'Subtract'):
                  '`get_layer`: the engine replied with text for '
                  '`properties.children[0].children[0].mask` where an '
                  'object was expected',
              (<Object>[...mask, 'mask', 'inverted'], 'yes'):
                  '`get_layer`: the engine replied with text for '
                  '`properties.children[0].children[0].mask.inverted` where '
                  'a bool was expected',
              (<Object>[...effect, 'effect'], <String, Object?>{}):
                  '`get_layer`: the engine replied with an object for '
                  '`properties.children[1].children[0].effect` where text '
                  'was expected',
            };
        wrong.forEach(((List<Object>, Object?) change, String words) {
          expect(
            () => parse(read, withField(held, change.$1, change.$2)),
            throwsA(internalError(words)),
            reason: words,
          );
        });
      });
    });
  });

  group('a property', () {
    const ReadProperty read = ReadProperty(1, 91, 'transform/position');
    final String line = recorded('facts.same.2.get_property');

    test('holds what the engine answered', () {
      expect(
        parse(read, line),
        const PropertyState(
          uid: 96,
          type: 'vec3',
          value: <double>[10, 5, 0],
          animated: true,
          time: 9.966666666666667,
          keys: <PropertyKeyframe>[
            PropertyKeyframe(
              time: 0,
              compTime: 0,
              layerTime: 0,
              value: <double>[0, 0, 0],
              inInterpolation: 'Linear',
              outInterpolation: 'Linear',
            ),
            PropertyKeyframe(
              time: 4.5,
              compTime: 4.5,
              layerTime: 4.5,
              value: <double>[10, 5, 0],
              inInterpolation: 'Linear',
              outInterpolation: 'Linear',
            ),
          ],
        ),
      );
    });

    test('is refused when a vector or a colour, its value or a keyframe\'s, is '
        'not as many numbers as the type has parts', () {
      // The recorded property is a vec3, and so are its keyframes.
      final PropertyState recordedOne = parse(read, line);
      expect(recordedOne.value, <double>[10, 5, 0]);
      final List<List<Object>> values = <List<Object>>[
        <Object>['value'],
        for (int at = 0; at < recordedOne.keys.length; at++)
          <Object>['keys', at, 'value'],
      ];
      for (final (String type, int count, String words)
          in <(String, int, String)>[
            ('vec2', 2, 'two'),
            ('vec3', 3, 'three'),
            ('color', 4, 'four'),
          ]) {
        final List<Object?> numbers = List<Object?>.filled(count, 0.5);
        String given = withField(line, <Object>['type'], type);
        for (final List<Object> path in values) {
          given = withField(given, path, numbers);
        }
        expect(parse(read, given).value, numbers, reason: type);
        expectNumbers(read, given, count, words, values);
      }
    });

    test('a warning holding a number JSON cannot write is told as Dart writes '
        'it, and never fails the read it is about', () {
      // A reply the engine's transport decodes never holds such a number, but the
      // advice is told whatever it holds: telling it must not turn what the
      // engine did into a failure.
      for (final (Object given, String told) in <(Object, String)>[
        (double.nan, 'NaN'),
        (<String, Object?>{'at': double.infinity}, '{at: Infinity}'),
      ]) {
        expect(
          readKeyframeWarning(
            ReplyValue('get_property', <String, Object?>{'warning': given}),
          ),
          'The engine gave a warning this package does not read: $told',
          reason: '$given',
        );
      }
    });

    test('stands when a keyframe\'s warning is of any shape, the reader told '
        'what came when it is not the words the engine answers it with', () {
      // The warning is the engine's advice about what it did, not the read's own
      // answer: none of its shapes turns the reply into a refusal. The engine's
      // words when it gives words; JSON's null says nothing, as the absent key
      // does; a shape this package does not read is told in this package's own
      // words, with the value as it came, so nothing is dropped and the read
      // holds what the engine did as it ever did.
      final PropertyState recordedOne = parse(read, line);
      expect(recordedOne.keys.first.warning, isNull);
      for (final (Object? given, String? told) in <(Object?, String?)>[
        ('out of range, kept', 'out of range, kept'),
        (null, null),
        (90, 'The engine gave a warning this package does not read: 90'),
        (
          <String, Object?>{'where': -1},
          'The engine gave a warning this package does not read: {"where":-1}',
        ),
      ]) {
        final PropertyState parsedOne = parse(
          read,
          withField(line, <Object>['keys', 0, 'warning'], given),
        );
        expect(parsedOne.keys.first.warning, told, reason: '$given');
        // What the engine did stands beside the advice, read as it ever was.
        expect(parsedOne.uid, recordedOne.uid);
        expect(parsedOne.keys.length, recordedOne.keys.length);
        expect(parsedOne.keys.first.value, recordedOne.keys.first.value);
        expect(
          parsedOne.keys.first.layerTime,
          recordedOne.keys.first.layerTime,
        );
      }
    });

    test('reads every field by its name', () {
      expectReadByName(read, line, <List<Object>, String>{
        <Object>['uid']: 'a whole number',
        <Object>['time']: 'a number',
        <Object>['type']: 'text',
        <Object>['value']: 'a value',
        <Object>['animated']: 'a bool',
        <Object>['keys']: 'a list',
        <Object>['keys', 0, 'time']: 'a number',
        <Object>['keys', 0, 'compTime']: 'a number',
        <Object>['keys', 0, 'layerTime']: 'a number',
        <Object>['keys', 0, 'value']: 'a value',
        <Object>['keys', 0, 'in']: 'text',
        <Object>['keys', 0, 'out']: 'text',
        <Object>['expression']: 'text',
      });
    });

    test('says whose it is by its layer\'s id, read by name', () {
      ReplyValue reply(String line) =>
          ReplyValue(read.tool, jsonDecode(textOf(line)));
      expect(read.answersAnotherLayer(reply(line)), isFalse);
      expect(
        const ReadProperty(
          1,
          4,
          'transform/position',
        ).answersAnotherLayer(reply(line)),
        isTrue,
      );
      expect(
        () => read.answersAnotherLayer(reply(renamed(line, <Object>['layer']))),
        throwsA(
          internalError(
            '`get_property`: the engine replied with nothing for `layer` '
            'where a whole number was expected',
          ),
        ),
      );
    });

    test('a read of what no layer holds is never another layer\'s', () {
      const ReplyValue anything = ReplyValue('a.tool', <String, Object?>{});
      for (final DocumentRead<Object> other in const <DocumentRead<Object>>[
        ReadJobs(),
        ReadState(),
        ReadHistory(),
        ReadProject(),
        ReadComposition(1),
      ]) {
        expect(other.answersAnotherLayer(anything), isFalse);
      }
    });

    test('holds an expression, which the recordings never hold', () {
      expect(
        parse(
          read,
          withField(line, <Object>['expression'], 'time*90'),
        ).expression,
        'time*90',
      );
    });

    group('with an expression holds what the engine answers beside it, which '
        'the recordings never hold:', () {
      // The words the engine itself answered, run at the pin, for an expression that names a layer
      // that is not there and for one it cannot read.
      const String noSuchLayer =
          'Error at line 1: Layer named "nobody" does not exist';
      const String unreadable =
          "Error at line 1: SyntaxError: unexpected token '}', primary "
          'expression';
      const List<double> own = <double>[10, 5, 0];
      final String works = withExpression(
        line,
        text: '[time*90 + 100, 540]',
        evaluated: <double>[100, 540, 0],
      );
      final String fails = withExpression(
        line,
        text: 'thisComp.layer("nobody").transform.position',
        evaluated: own,
        error: noSuchLayer,
      );

      test('one that works: what it gives, beside the property\'s own value, '
          'and no error', () {
        final PropertyState state = parse(read, works);
        expect(state.expression, '[time*90 + 100, 540]');
        expect(state.evaluated, <double>[100, 540, 0]);
        expect(state.expressionError, isNull);
        expect(state.value, own);
      });

      test(
        'one that fails as it is evaluated, and one the engine cannot '
        'read: the property\'s own value, and why in the engine\'s words',
        () {
          final PropertyState failed = parse(read, fails);
          expect(failed.evaluated, own);
          expect(failed.expressionError, noSuchLayer);
          final PropertyState unread = parse(
            read,
            withExpression(
              line,
              text: '1 +',
              evaluated: own,
              error: unreadable,
            ),
          );
          expect(unread.expression, '1 +');
          expect(unread.evaluated, own);
          expect(unread.expressionError, unreadable);
        },
      );

      test('one a command switched off: the property\'s own value and no '
          'error, which is all the engine answers of it', () {
        final PropertyState off = parse(
          read,
          withExpression(line, text: '[10, 20]', evaluated: own),
        );
        expect(off.expression, '[10, 20]');
        expect(off.evaluated, own);
        expect(off.expressionError, isNull);
      });

      test('the recorded property, which has none, holds neither', () {
        final PropertyState recordedState = parse(read, line);
        expect(recordedState.expression, isNull);
        expect(recordedState.evaluated, isNull);
        expect(recordedState.expressionError, isNull);
      });

      test('each read by its name, when the reply holds it', () {
        expectReadWhenPresent(read, fails, <List<Object>>[
          <Object>['evaluated'],
          <Object>['expressionError'],
        ], (PropertyState state) => state);
      });

      test(
        'what an expression gives is JSON of any kind, as a value is: '
        'null too, which a reference to a layer that names none is given',
        () {
          for (final Object? given in <Object?>[
            null,
            2,
            50.0,
            true,
            'text',
            <double>[1, 2],
            <String, Object?>{'closed': true},
          ]) {
            expect(
              parse(
                read,
                withExpression(line, text: 'value', evaluated: given),
              ).evaluated,
              given,
              reason: '$given',
            );
          }
        },
      );

      test('why it failed is refused by name when it is not text', () {
        final Map<Object?, String> wrong = <Object?, String>{
          3: 'a number',
          null: 'null',
          <String>[noSuchLayer]: 'a list',
        };
        wrong.forEach((Object? given, String kind) {
          expect(
            () => parse(
              read,
              withField(fails, <Object>['expressionError'], given),
            ),
            throwsA(
              internalError(
                '`get_property`: the engine replied with $kind for '
                '`expressionError` where text was expected',
              ),
            ),
            reason: kind,
          );
        });
      });
    });
  });

  group('the history and the jobs', () {
    test('the history holds how many states it lists, read by name', () {
      const ReadHistory read = ReadHistory();
      expect(parse(read, recorded('facts.fields.3.history')).states, 33);
      expect(parse(read, recorded('facts.reopen.4.history')).states, 1);
      expectReadByName(
        read,
        recorded('facts.fields.3.history'),
        <List<Object>, String>{
          <Object>['states']: 'a list',
        },
      );
    });

    test('the history holds the id of the state it stands at and of the one '
        'that was made from, each found by its index, read by name', () {
      const ReadHistory read = ReadHistory();
      final String line = recorded('facts.fields.3.history');
      final HistoryAnswer answer = parse(read, line);
      expect((answer.current, answer.previous), historyStates(line));
      expect(answer.previous, isNotNull);
      final String reopened = recorded('facts.reopen.4.history');
      final HistoryAnswer first = parse(read, reopened);
      expect((first.current, first.previous), historyStates(reopened));
      expect(first.previous, isNull);
      expectReadByName(read, line, <List<Object>, String>{
        <Object>['current']: 'a whole number',
        <Object>['states', 32, 'id']: 'text',
        <Object>['states', 32, 'parent']: 'a whole number',
        <Object>['states', 31, 'id']: 'text',
        <Object>['states', 0, 'index']: 'a whole number',
      });
      for (final List<Object> path in <List<Object>>[
        <Object>['current'],
        <Object>['states', 32, 'parent'],
      ]) {
        expect(
          () => parse(read, withField(line, path, 99)),
          throwsA(
            internalError(
              '`history`: the engine replied with a number for `${named(path)}` '
              'where the index of a state the history lists was expected',
            ),
          ),
          reason: named(path),
        );
      }
    });

    test('the history holds each state\'s label, depth, place and what lies '
        'ahead, with the state it stands at and the branches it keeps, read '
        'by name', () {
      const ReadHistory read = ReadHistory();
      final String line = recorded('facts.fields.3.history');
      final HistoryState state = parse(read, line).state;
      expect(state.steps, hasLength(33));
      expect(state.current, 32);
      expect(state.branches, 0);
      expect(state.steps.first.label, 'Original');
      expect(state.steps[1].label, 'Add Keyframe');
      expect(state.steps.last.isCurrent, isTrue);
      expect(state.canUndo, isTrue);
      expect(state.canRedo, isFalse);
      final HistoryState first = parse(
        read,
        recorded('facts.reopen.4.history'),
      ).state;
      expect(first.steps, hasLength(1));
      expect((first.canUndo, first.canRedo), (false, false));

      // What a branch and a state ahead look like, as the engine wrote them.
      final String undone = recordedAnswerOfCase(
        'st35.history',
        'an edit, an undo, and an edit that starts a branch',
        nth: 3,
      );
      final HistoryState branched = parse(read, undone).state;
      expect(branched.branches, 1);
      expect(branched.steps.map((HistoryStep step) => step.depth), <int>[
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
      ]);
      final HistoryState ahead = parse(
        read,
        recordedAnswerOfCase(
          'st35.history',
          'an edit, its undo and its redo',
          nth: 2,
        ),
      ).state;
      expect(ahead.canRedo, isTrue);
      expect(ahead.steps.last.isFuture, isTrue);

      expectReadByName(read, line, <List<Object>, String>{
        <Object>['branches']: 'a whole number',
        <Object>['states', 0, 'label']: 'text',
        <Object>['states', 0, 'depth']: 'a whole number',
        <Object>['states', 0, 'current']: 'a bool',
        <Object>['states', 0, 'future']: 'a bool',
      });
    });

    test('the jobs hold each field of a task that runs and of one that ended, '
        'as the engine answered them', () {
      const ReadJobs read = ReadJobs();
      final String running = recordedJobs(
        'st35.jobs',
        'a background import starts',
        1,
      );
      final String landed = recordedJobs('st35.jobs', 'the import has landed');
      // How far a task has got differs in every run, so it is read here from the reply itself; a
      // task that has not counted its work has no fraction, and one that has holds three numbers
      // that are not each other.
      EngineTask taskOf(String line) {
        final Map<String, Object?> task =
            (jsonOf(line)['running']! as List<Object?>).single!
                as Map<String, Object?>;
        return EngineTask(
          id: task['id']! as String,
          kind: task['kind']! as String,
          label: task['label']! as String,
          done: task['done']! as int,
          total: task['total']! as int,
          fraction: (task['fraction'] as num?)?.toDouble(),
          cancellable: task['cancellable']! as bool,
          message: task['message']! as String,
        );
      }

      final EngineTask importing = parse(read, running).running.single;
      expect(importing, taskOf(running));
      expect(
        (importing.id, importing.kind, importing.label, importing.cancellable),
        ('task:1', 'import', 'Importing tiny.png', true),
      );
      final String uncounted = recorded('progress.unknown.1.exec-jobs.list');
      final EngineTask unknown = parse(read, uncounted).running.single;
      expect(unknown, taskOf(uncounted));
      expect((unknown.done, unknown.total, unknown.fraction), (0, 0, null));
      final String counted = recorded('progress.known.0.exec-jobs.list');
      final EngineTask known = parse(read, counted).running.single;
      expect(known, taskOf(counted));
      expect(known.kind, 'sceneDetect');
      expect(known.done, greaterThan(1));
      expect(known.total, greaterThan(known.done));
      expect(known.fraction, closeTo(known.done / known.total, 1e-9));
      final FinishedTask finished = parse(read, landed).finished.single;
      expect(
        (
          finished.id,
          finished.kind,
          finished.label,
          finished.status,
          finished.message,
        ),
        ('task:1', 'import', 'Importing tiny.png', 'done', 'Imported 1 item'),
      );
      expect(finished.seconds, greaterThan(0));
      expect((finished.result! as Map<Object?, Object?>)['items'], <Object?>[
        2,
      ], reason: 'the items the import made');
      expect(parse(read, landed).running, isEmpty);
      expectReadByName(read, running, <List<Object>, String>{
        <Object>['running', 0, 'id']: 'text',
        <Object>['running', 0, 'kind']: 'text',
        <Object>['running', 0, 'label']: 'text',
        <Object>['running', 0, 'done']: 'a whole number',
        <Object>['running', 0, 'total']: 'a whole number',
        <Object>['running', 0, 'fraction']: 'a number',
        <Object>['running', 0, 'cancellable']: 'a bool',
        <Object>['running', 0, 'message']: 'text',
      });
      expectReadByName(read, landed, <List<Object>, String>{
        <Object>['finished', 0, 'id']: 'text',
        <Object>['finished', 0, 'kind']: 'text',
        <Object>['finished', 0, 'label']: 'text',
        <Object>['finished', 0, 'status']: 'text',
        <Object>['finished', 0, 'message']: 'text',
        <Object>['finished', 0, 'seconds']: 'a number',
        <Object>['finished', 0, 'result']: 'a value',
      });
    });

    test('an import of a file that is not there ends as the engine says: done, '
        'and the failure in its words', () {
      final FinishedTask failed = parse(
        const ReadJobs(),
        recordedJobs('st35.jobs', 'the failed import has landed'),
      ).finished.last;
      expect(failed.id, 'task:2');
      expect(failed.status, 'done');
      // The engine names the file by the path it was sent, which the recording writes as the recipe
      // does.
      expect(
        failed.message,
        'Imported 0 items. $containerMarker/missing.png: I/O error: '
        '$containerMarker/missing.png: No such file or directory (os error 2)',
      );
      expect((failed.result! as Map<Object?, Object?>)['items'], isEmpty);
    });

    test(
      'the jobs hold which tasks run and which have finished, read by name',
      () {
        const ReadJobs read = ReadJobs();
        final String idle = recorded('facts.job_list.0.exec-jobs.list');
        final String running = recorded('facts.job_list.6.exec-jobs.list');
        final String finished = entryOf(
          recorded('jobline.line_first.2.batch'),
          0,
        );
        expect(parse(read, idle).running, isEmpty);
        expect(parse(read, idle).finished, isEmpty);
        expect(parse(read, running).runningIds, <String>['task:1']);
        expect(parse(read, finished).finishedIds, <String>['task:1']);
        expectReadByName(read, running, <List<Object>, String>{
          <Object>['running']: 'a list',
          <Object>['running', 0, 'id']: 'text',
        });
        expectReadByName(read, finished, <List<Object>, String>{
          <Object>['finished']: 'a list',
          <Object>['finished', 0, 'id']: 'text',
        });
      },
    );
  });

  test('a field of the wrong kind is refused by the name of the read, of the '
      'field and of what came instead', () {
    String words(String came, String field, String expected) =>
        '`get_comp`: the engine replied with $came for `$field` where '
        '$expected was expected';
    final String line = recorded('facts.fields.2.get_comp');
    final Map<(List<Object>, Object?), String>
    wrong = <(List<Object>, Object?), String>{
      (<Object>['width'], '1920'): words('text', 'width', 'a whole number'),
      (<Object>['width'], 1920.5): words('a number', 'width', 'a whole number'),
      (<Object>['frameRate'], true): words('a bool', 'frameRate', 'a number'),
      (<Object>['resolution'], null): words('null', 'resolution', 'text'),
      (<Object>['layers'], <String, Object?>{}): words(
        'an object',
        'layers',
        'a list',
      ),
      (<Object>['layers', 3, 'switches'], <Object?>[]): words(
        'a list',
        'layers[3].switches',
        'an object',
      ),
      (<Object>['layers', 3, 'switches', 'solo'], 1): words(
        'a number',
        'layers[3].switches.solo',
        'a bool',
      ),
    };
    wrong.forEach(((List<Object>, Object?) change, String expected) {
      expect(
        () => parse(
          const ReadComposition(1),
          withField(line, change.$1, change.$2),
        ),
        throwsA(internalError(expected)),
        reason: expected,
      );
    });
    expect(
      () => const ReadState().parse(const ReplyValue('get_state', 7)),
      throwsA(
        internalError(
          '`get_state`: the engine replied with a number where an object was '
          'expected',
        ),
      ),
    );
    expect(
      () => const ReadState().parse(
        ReplyValue(
          'get_state',
          jsonDecode(
            textOf(
              withField(
                recorded('facts.fields.0.get_state'),
                <Object>['state', 'times'],
                <String, Object?>{'first': 1},
              ),
            ),
          ),
        ),
      ),
      throwsA(
        internalError(
          '`get_state`: the engine replied with text for `state.times` where '
          'a whole number as each key was expected',
        ),
      ),
    );
  });
}
