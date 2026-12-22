// The keys of the engine's commands are the generated constants, wherever hand-written Dart names
// one: the controllers write a command's keys, the example and its stand-ins read and write them,
// and the tests write the steps they expect, each through the constant the facade's call and step
// write the key through. A key the engine renames moves the constant with the pin, so what names it
// follows or stops compiling.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:craft_gate/craft_gate.dart';
import 'package:effects_dart/effects_dart.dart'
    show EffectsEngine, EngineCommandIds;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../tool/generate.dart' show facadeModelFile, surfaceFile;
import '../tool/generator/emit.dart' show keysFile;
import '../tool/generator/plan.dart' show keyType;
import 'support/built_parent.dart';
import 'support/hand_written_keys.dart';
import 'support/workbench.dart';

/// How long one resolution of the held files, or one run of the generator, may take.
const Timeout analysisBound = Timeout(Duration(minutes: 10));

/// A key of a command named by hand: in the probe a test resolves, the line that names it.
typedef Probe = ({String source, String text});

/// Resolves the probe [text] as the file [source], from the package's root, which no file of the
/// tree is, and answers what the check finds in it.
Future<List<String>> findIn(String source, String text) =>
    handWrittenKeys(<String>[source], overlays: <String, String>{source: text});

/// The lines of [text] that hold [mark], from one.
List<int> linesMarked(String text, String mark) => <int>[
  for (final (int at, String line) in text.split('\n').indexed)
    if (line.contains(mark)) at + 1,
];

/// A read of what a command was sent by anything but a typed key, each line that must not compile
/// marked `// refused`, and the reads by a typed key beside them, which compile.
const String readsProbe = r'''
import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';

import '../../test/support/sent_params.dart';

const String start = 'start';

Object? reads(SentParams sent) => <Object?>[
  sent['start'], // refused
  sent[start], // refused
  sent['st' 'art'], // refused
  sent['$start'], // refused
  sent.containsKey('delta'), // refused
  sent.remove('delta'), // refused
  sent.putIfAbsent('delta', () => 1), // refused
  sent.update('delta', (Object? value) => value), // refused
  sent[EffectsEngine.compositionKey], // refused
  sent[LayerTimingKeys.start],
  sent.containsKey(LayerTimingKeys.delta),
  sent.composition,
  sent.namesComposition,
];

void writes(SentParams sent) {
  sent['start'] = 1; // refused
  sent[LayerTimingKeys.start] = 1;
}
''';

/// What a stand-in and a test may do with a command's keys, each line that the check must find
/// marked `// found`.
const String standInProbe = r'''
import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../test/support/sent_params.dart';

const String start = 'start';

Future<Object?> probe(
  SentParams sent,
  Map<String, Object?> reply,
  EffectsEngine engine,
) async {
  final List<Object?> read = <Object?>[
    sent[LayerTimingKeys.start],
    sent.containsKey(LayerTimingKeys.delta),
    sent.composition,
    // A map pattern reads through `Map`'s own members, which take any key.
    switch (sent) {
      {'in': final Object? value} => value, // found
      {LayerTimingKeys.in_: final Object? value} => value,
      _ => null,
    },
    // A reply, a tool's arguments and the fields of a JSON value are no command's keys.
    reply['start'],
    <String, Object?>{'start': 1},
  ];
  final List<RunStep> steps = <RunStep>[
    RunStep(
      EngineCommandIds.layerTiming,
      params: <String, Object?>{
        'delta': 1, // found
        LayerTimingKeys.layers: <int>[1],
        'no.such.key': 2,
      },
    ),
    // A key of another command, and any key of a command of a test's own, are none of its keys.
    RunStep(EngineCommandIds.timeSet, params: <String, Object?>{'delta': 1}),
    RunStep('a.command', params: <String, Object?>{'delta': 1}),
    RunStep(
      EngineCommandIds.timeSet,
      params: <String, Object?>{'comp': 1}, // found
    ),
    LayerCommands.timingStep(
      extra: <String, Object?>{
        if (read.isEmpty) 'in': 2, // found
        EffectsEngine.compositionKey: 1, // found
      },
    ),
    // A command whose typed call takes no composition is given it among its extra keys.
    LayerCommands.arrangeStep(
      to: LayerArrangeTo.front,
      extra: <String, Object?>{EffectsEngine.compositionKey: 1},
    ),
    KeysCommands.selectStep(
      keys: <Object?>[
        <String, Object?>{'layer': 1, 'path': 'a/b', 'time': 0},
      ],
    ),
  ];
  await engine.exec(
    EngineCommandIds.layerTiming,
    params: <String, Object?>{'layers': <int>[1]}, // found
  );
  await engine.exec(
    'time.set',
    params: <String, Object?>{'time': 1}, // found
  );
  await engine.layer.timing(extra: <String, Object?>{'comp': 1}); // found
  final Map<String, Object?> expected = <String, Object?>{
    'command': EngineCommandIds.fileImport,
    'params': <String, Object?>{
      'paths': <String>['a.png'], // found
      'no.such.key': true,
    },
  };
  // The same envelope, its two keys named by their constants as `commandEnvelope` writes them.
  final Map<String, Object?> named = <String, Object?>{
    ExecMethodKeys.command: EngineCommandIds.fileImport,
    ExecMethodKeys.params: <String, Object?>{
      'paths': <String>['a.png'], // found
      'no.such.key': true,
    },
  };
  // A key kept in a String constant of the test's own is written by hand as much as a literal.
  await engine.exec(
    EngineCommandIds.layerTiming,
    params: <String, Object?>{start: 1}, // found
  );
  final SentParams made = SentParams(<String, Object?>{
    'merge': 'x', // found
    for (final int each in <int>[1]) 'out': each, // found
  });
  return <Object?>[read, steps, made, expected, named];
}

/// What a test may hold what a command was sent to.
void expectations(SentParams sent, List<SentParams> all) {
  expect(sent, <String, Object?>{
    'time': 1, // found
    LayerTimingKeys.delta: <String, Object?>{'start': 1},
  });
  expect(all, <Object?>[
    <String, Object?>{'layers': <int>[1]}, // found
  ]);
  expect(sent, containsPair('merge', 'a')); // found
  expect(sent, containsPair(start, 1)); // found
  expect(sent, allOf(isNot(contains('inDelta')), hasLength(1))); // found
  expect(sent, containsPair(LayerTimingKeys.out, <String, Object?>{'in': 1}));
  // A map the test holds its expectation in, rather than writing in place.
  final Map<String, Object?> inMind = <String, Object?>{'start': 1}; // found
  expect(sent, inMind);
  expect(<String, Object?>{'start': 1}, <String, Object?>{'start': 1});
}

/// What was sent held as a plain map, where its keys would be read unseen.
Object? held(SentParams sent, List<SentParams> all) {
  final Map<String, Object?> plain = sent; // found
  final List<Map<String, Object?>> plains = all; // found
  for (final Map<String, Object?> each in all) { // found
    plain[each.keys.first] = 1;
  }
  final Iterable<Object?> mapped = all.map(
    (Map<String, Object?> each) => each, // found
  );
  final SentParams kept = sent;
  final Object? opaque = sent;
  readsPlain(sent); // found
  readsNothing(sent);
  return <Object?>[
    plains,
    mapped,
    kept,
    opaque,
    all.map((SentParams one) => one),
    RunStep(EngineCommandIds.layerTiming, params: sent),
  ];
}

void readsPlain(Map<String, Object?> plain) {}

void readsNothing(Object? sent) {}

/// What was sent answered as a plain map, now or later.
Map<String, Object?> answered(SentParams sent) => sent; // found

Future<List<Map<String, Object?>>> later(List<SentParams> all) async {
  return all; // found
}

Future<List<SentParams>> kept(List<SentParams> all) async => all;
''';

/// What the package's library may do with a command's keys, each line that the check must find
/// marked `// found`: a map a call is given that a function, a method, a getter or a final variable
/// answers, wherever it stands in the library.
const String libraryProbe = r'''
import 'controllers/controller_replies.dart';
import 'effects_engine.dart';
import 'generated/facade.dart';

Map<String, Object?> inComposition(int composition) =>
    <String, Object?>{'comp': composition}; // found

Map<String, Object?> named(int composition) {
  return <String, Object?>{'layers': <int>[composition]}; // found
}

Map<String, Object?> get place => <String, Object?>{'comp': 1}; // found

Map<String, Object?> constant(int composition) => <String, Object?>{
  EffectsEngine.compositionKey: composition,
};

Map<String, Object?> typed(int composition) => <String, Object?>{
  EffectsEngine.compositionKey: composition, // found
};

const Map<String, Object?> moved = <String, Object?>{'delta': 1}; // found

// A key of a map spread into the one a call is given, or of a map that spreads one, is a key of
// the map the call is given, whether the spread stands on a name or asks for a value that may be
// none. A map that spreads itself is read once.
const Map<String, Object?> also = <String, Object?>{'start': 1}; // found

const Map<String, Object?>? maybe = <String, Object?>{'in': 3}; // found

Map<String, Object?> spreadInto(int composition) =>
    <String, Object?>{...also, ...inComposition(composition)};

Map<String, Object?> loops(int composition) =>
    <String, Object?>{...loops(composition), 'delta': 2}; // found

// A map no call is given is no command's keys: a request of the method table, a reply.
Map<String, Object?> request(int composition) => <String, Object?>{
  'comp': composition,
  'layers': <int>[composition],
};

void arguments(Object? to) =>
    requireExactlyOne('move', <String, Object?>{'to': to, 'by': null});

Future<void> sends(EffectsEngine engine) async {
  await engine.layer.timing(extra: inComposition(1));
  await engine.layer.timing(extra: named(1));
  await engine.layer.timing(extra: place);
  await engine.layer.arrange(to: LayerArrangeTo.front, extra: constant(1));
  await engine.layer.timing(extra: typed(1));
  await engine.exec(EngineCommandIds.layerTiming, params: moved);
  await engine.request('props', request(1));
  await engine.layer.timing(extra: spreadInto(1));
  await engine.layer.timing(extra: loops(1));
  await engine.layer.timing(extra: <String, Object?>{...moved, 'out': 2}); // found
  await engine.layer.timing(extra: <String, Object?>{...?maybe});
  await engine.layer.timing(extra: {...also});
}
''';

/// The maps one held file answers, in the example's library, each line the check must find marked
/// `// found`, wherever the call that is given one stands.
const String answersProbe = r'''
Map<String, Object?> place(int composition) =>
    <String, Object?>{'comp': composition}; // found

const Map<String, Object?> moved = <String, Object?>{'delta': 1}; // found

Map<String, Object?> get aside => <String, Object?>{'start': 2}; // found

class Places {
  Map<String, Object?> get place => <String, Object?>{'out': 3}; // found
}

// A map only another file's spread reaches.
Map<String, Object?> spreadOn() =>
    <String, Object?>{...moved, 'merge': 'a'}; // found

// A map written in place inside one this file answers is named in this file.
Map<String, Object?> nested() => <String, Object?>{...<String, Object?>{'start': 5}}; // found

// A map no call is given, in either file, is no command's keys.
Map<String, Object?> nobody() => <String, Object?>{'op': 'x'};
''';

/// The calls another held file writes, given the maps above: each line the check must find marked
/// `// found`, and the key of every answered map it is given found in the file that answers it.
const String callsProbe = r'''
import 'package:effects_dart/effects_dart.dart';

import '../lib/keys_across.dart';

Future<void> calls(EffectsEngine engine) async {
  await engine.layer.timing(extra: place(1));
  await engine.layer.timing(extra: moved);
  await engine.layer.timing(extra: aside);
  await engine.layer.timing(extra: Places().place);
  await engine.layer.timing(extra: spreadOn());
  await engine.layer.timing(extra: nested());
  await engine.layer.timing(
    extra: <String, Object?>{...aside, 'inDelta': 4}, // found
  );
}
''';

/// The composition given by hand to a command whose typed call takes `comp`, each such line marked
/// `// typed`; to one the parent's model marks as acting in the active composition whatever `comp`
/// names, each marked `// marked`; and to one whose typed call takes none and that is not marked,
/// which may be given it.
const String compositionProbe = r'''
import 'package:effects_dart/effects_dart.dart';

Future<List<RunStep>> calls(EffectsEngine engine) async {
  await engine.layer.timing(
    extra: <String, Object?>{EffectsEngine.compositionKey: 1}, // typed
  );
  await engine.exec(
    EngineCommandIds.propAddKey,
    params: <String, Object?>{EffectsEngine.compositionKey: 1}, // typed
  );
  await engine.keys.move(
    delta: 1,
    extra: <String, Object?>{EffectsEngine.compositionKey: 1}, // marked
  );
  await engine.layer.arrange(
    to: LayerArrangeTo.front,
    extra: <String, Object?>{EffectsEngine.compositionKey: 1},
  );
  return <RunStep>[
    PropCommands.setExpressionStep(
      extra: <String, Object?>{EffectsEngine.compositionKey: 1}, // typed
    ),
    KeysCommands.moveStep(
      delta: 1,
      extra: <String, Object?>{EffectsEngine.compositionKey: 1}, // marked
    ),
    RunStep(
      EngineCommandIds.timeStart,
      params: <String, Object?>{EffectsEngine.compositionKey: 1}, // marked
    ),
    LayerCommands.arrangeStep(
      to: LayerArrangeTo.front,
      extra: <String, Object?>{EffectsEngine.compositionKey: 1},
    ),
  ];
}
''';

/// The parent's facade model, as the built parent of the pin holds it.
Map<String, Object?> parentModel() =>
    jsonDecode(
          File(p.join(builtParent().path, facadeModelFile)).readAsStringSync(),
        )!
        as Map<String, Object?>;

/// The held sources that name a key in [renamed], by its class and constant, or that hand a
/// facade's call or step the parameter that sends it, by the class and method that take it and the
/// parameter's name; each with its lines.
Future<Map<String, Set<int>>> namingIn(
  List<String> sources, {
  required Set<(String, String)> constants,
  required Set<(String, String, String)> parameters,
}) async {
  final (Map<String, ResolvedUnitResult> units, _) = await resolve(sources);
  final Map<String, Set<int>> found = <String, Set<int>>{};
  for (final MapEntry<String, ResolvedUnitResult> unit in units.entries) {
    final _Naming naming = _Naming(constants, parameters);
    unit.value.unit.accept(naming);
    if (naming.offsets.isNotEmpty) {
      found[unit.key] = <int>{
        for (final int offset in naming.offsets)
          unit.value.lineInfo.getLocation(offset).lineNumber,
      };
    }
  }
  return found;
}

final class _Naming extends RecursiveAstVisitor<void> {
  _Naming(this._constants, this._parameters);

  final Set<(String, String)> _constants;
  final Set<(String, String, String)> _parameters;
  final List<int> offsets = <int>[];

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final Element? element = node.element;
    if (element != null &&
        _constants.contains((
          element.enclosingElement?.name ?? '',
          element.name ?? '',
        ))) {
      offsets.add(node.offset);
    }
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitNamedArgument(NamedArgument node) {
    final FormalParameterElement? parameter = node.correspondingParameter;
    final Element? method = parameter?.enclosingElement;
    if (parameter != null &&
        method != null &&
        _parameters.contains((
          method.enclosingElement?.name ?? '',
          method.name ?? '',
          parameter.name ?? '',
        ))) {
      offsets.add(node.offset);
    }
    super.visitNamedArgument(node);
  }
}

/// The value of the constant [name] of the class [holder] as the analyzer evaluates it where
/// [source] names it, the tree laid over by [overlays].
Future<Object?> valueNamedIn(
  String source,
  String holder,
  String name, {
  required Map<String, String> overlays,
}) async {
  final (Map<String, ResolvedUnitResult> units, _) = await resolve(<String>[
    source,
  ], overlays: overlays);
  final _Valued valued = _Valued(holder, name);
  units[source]!.unit.accept(valued);
  return valued.value;
}

final class _Valued extends RecursiveAstVisitor<void> {
  _Valued(this._holder, this._name);

  final String _holder;
  final String _name;
  Object? value;

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    final Element? element = node.element;
    if (node.prefix.name == _holder &&
        node.identifier.name == _name &&
        element is PropertyAccessorElement) {
      value = element.variable.computeConstantValue()?.toStringValue();
    }
    super.visitPrefixedIdentifier(node);
  }
}

/// The facade generated from [model], a copy of the parent's model, beside the parent's surface:
/// every file the generator writes, by its name.
Future<Map<String, String>> generatedFrom(Map<String, Object?> model) async {
  final Directory scratch = Directory.systemTemp.createTempSync('gen4-keys-');
  addTearDown(() => scratch.deleteSync(recursive: true));
  final Directory parent = Directory(p.join(scratch.path, 'parent'));
  final Directory place = Directory(p.join(scratch.path, 'generated'));
  File(p.join(parent.path, facadeModelFile))
    ..createSync(recursive: true)
    ..writeAsStringSync(jsonEncode(model));
  File(p.join(builtParent().path, surfaceFile))
      .copySync(p.join(parent.path, surfaceFile));
  final Process generator = await Process.start('dart', <String>[
    'run',
    'tool/generate.dart',
    parent.path,
    place.path,
  ], workingDirectory: repositoryRoot.path);
  addTearDown(generator.kill);
  final (String _, String said, int code) = await (
    generator.stdout.transform(utf8.decoder).join(),
    generator.stderr.transform(utf8.decoder).join(),
    generator.exitCode,
  ).wait;
  expect(code, 0, reason: said);
  return <String, String>{
    for (final FileSystemEntity entity in place.listSync())
      if (entity is File) p.basename(entity.path): entity.readAsStringSync(),
  };
}

/// The parent's facade model with the key [key] of the command [command] spelled [spelled] by the
/// engine and named [named] in Dart, as a parent that renames it writes it.
Map<String, Object?> renamed(
  String command,
  String key, {
  required String spelled,
  required String named,
}) {
  final Map<String, Object?> model = parentModel();
  int renamedKeys = 0;
  for (final Object? namespace in model['namespaces']! as List<Object?>) {
    for (final Object? method
        in (namespace! as Map<String, Object?>)['methods']! as List<Object?>) {
      final Map<String, Object?> one = method! as Map<String, Object?>;
      if (one['id'] != command) continue;
      for (final Object? param in one['params']! as List<Object?>) {
        final Map<String, Object?> each = param! as Map<String, Object?>;
        if (each['key'] == key) {
          each['key'] = spelled;
          each['name'] = named;
          renamedKeys++;
        }
      }
    }
  }
  expect(renamedKeys, 1, reason: '$command takes $key');
  return model;
}

/// The generated files laid over the tree's, by their paths from the package's root.
Map<String, String> overGenerated(Map<String, String> files) =>
    <String, String>{
      for (final MapEntry<String, String> file in files.entries)
        p.join('lib', 'src', 'generated', file.key): file.value,
    };

void main() {
  test('no held file writes or reads a command\'s key as anything but its '
      'constant', () async {
    final List<String> sources = heldSources(heldPlaces);
    expect(
      sources,
      containsAll(<String>[
        'lib/src/controllers/document_controller.dart',
        'lib/src/templates.dart',
        'test/support/recorded_session.dart',
        'lib/src/controllers/timeline_controller.dart',
        'example/lib/tour.dart',
        'example/test/timeline_fake.dart',
        'example/test/inspector_scene.dart',
        'example/test/stand_in_engine.dart',
        'example/test/text_test.dart',
        'example/integration_test/timeline_test.dart',
        'test/controllers/recorded_session_test.dart',
        'test/support/preview_rig.dart',
        'test/state/document_history_test.dart',
      ]),
      reason: 'the check reads the files that write and read keys most',
    );
    expect(await handWrittenKeys(sources), isEmpty);
  }, timeout: analysisBound);

  test(
    'no held file gives the composition to a command the parent\'s model marks '
    'as acting in the active composition whatever comp names',
    () async {
      final Set<String> marked = commandsIgnoringComp(parentModel());
      expect(
        marked,
        containsAll(<String>[
          EngineCommandIds.keysMove,
          EngineCommandIds.timeStart,
        ]),
      );
      // Nor does the facade give one a typed `comp`.
      final Map<String, Set<String>> keys = generatedCommands().keys;
      expect(<String>[
        for (final String id in marked)
          if (keys[id]?.contains(EffectsEngine.compositionKey) ?? false) id,
      ], isEmpty);
      expect(
        await handWrittenKeys(heldSources(heldPlaces), ignoringComp: marked),
        isEmpty,
      );
    },
    timeout: analysisBound,
    skip: runWithoutParent(),
  );

  test('what was sent takes a typed key alone: a read of it, or a write into '
      'it, by a string written by hand or a String constant, the '
      'composition\'s among them, does not compile, and one by a key\'s '
      'constant, or of the composition by its own reader, does', () async {
    const String source = 'example/test/reads_probe.dart';
    final (_, Map<String, List<String>> errors) = await resolve(
      <String>[source],
      overlays: <String, String>{source: readsProbe},
    );
    final List<String> refused = errors[source]!;
    expect(
      <int>{for (final String each in refused) int.parse(each.split(':')[0])},
      linesMarked(readsProbe, '// refused').toSet(),
      reason: refused.join('\n'),
    );
    expect(
      refused,
      everyElement(
        contains("can't be assigned to the parameter type 'CommandKey'"),
      ),
    );
  }, timeout: analysisBound);

  group('the check', () {
    test('finds a key a map pattern matches against what was sent, or a test '
        'writes into what a command is sent or what it expects sent, in every '
        'form, and what was sent held as a plain map; and no key of a reply, of a '
        'JSON value, of a map that no command is sent, that the command it is '
        'sent with does not take, or of a test\'s own command', () async {
      const String source = 'example/test/keys_probe.dart';
      final List<String> found = await findIn(source, standInProbe);
      expect(
        <int>[for (final String each in found) int.parse(each.split(':')[1])],
        linesMarked(standInProbe, '// found'),
        reason: found.join('\n'),
      );
      expect(found, everyElement(startsWith('$source:')));
    }, timeout: analysisBound);

    test('finds a key written into a map a function, a method, a getter or a '
        'final variable of the library answers and a call is given, or spread '
        'into a map it is given, and none in a map no call is given or that names '
        'a method\'s own arguments', () async {
      const String source = 'lib/src/keys_probe.dart';
      final List<String> found = await findIn(source, libraryProbe);
      // A map reached through a spread is read where the call names it, so the lines come in the
      // order the calls do; only which lines are found is held.
      expect(
        <int>[for (final String each in found) int.parse(each.split(':')[1])]
          ..sort(),
        linesMarked(libraryProbe, '// found')..sort(),
        reason: found.join('\n'),
      );
    }, timeout: analysisBound);

    test(
      'follows a map a call is given to the function, method, getter or final '
      'variable that answers it in another held file, and one spread into it, '
      'naming the key where it stands',
      () async {
        const String answering = 'example/lib/keys_across.dart';
        const String calling = 'example/test/keys_call.dart';
        final List<String> found = await handWrittenKeys(
          <String>[answering, calling],
          overlays: <String, String>{
            answering: answersProbe,
            calling: callsProbe,
          },
        );
        List<int> linesOf(String source) => <int>[
          for (final String each in found)
            if (each.startsWith('$source:')) int.parse(each.split(':')[1]),
        ]..sort();
        expect(
          linesOf(answering),
          linesMarked(answersProbe, '// found')..sort(),
          reason: found.join('\n'),
        );
        expect(
          linesOf(calling),
          linesMarked(callsProbe, '// found')..sort(),
          reason: found.join('\n'),
        );
      },
      timeout: analysisBound,
    );

    test('finds the composition written by hand for a command whose typed '
        'call takes comp, in a call, an exec and a step, and not for one whose '
        'call takes none', () async {
      const String source = 'test/composition_probe.dart';
      final List<String> found = await findIn(source, compositionProbe);
      expect(
        <int>[for (final String each in found) int.parse(each.split(':')[1])],
        linesMarked(compositionProbe, '// typed'),
        reason: found.join('\n'),
      );
      expect(
        found,
        everyElement(endsWith('where its typed call takes `comp`')),
      );
    }, timeout: analysisBound);

    test(
      'given the parent\'s marks, finds the composition written for a command '
      'marked as acting in the active composition whatever comp names too',
      () async {
        const String source = 'test/composition_probe.dart';
        final List<String> found = await handWrittenKeys(
          <String>[source],
          overlays: <String, String>{source: compositionProbe},
          ignoringComp: commandsIgnoringComp(parentModel()),
        );
        List<int> linesSaying(String why) => <int>[
          for (final String each in found)
            if (each.endsWith(why)) int.parse(each.split(':')[1]),
        ];
        expect(
          found,
          hasLength(
            linesMarked(compositionProbe, '// typed').length +
                linesMarked(compositionProbe, '// marked').length,
          ),
          reason: found.join('\n'),
        );
        expect(
          linesSaying('where its typed call takes `comp`'),
          linesMarked(compositionProbe, '// typed'),
          reason: found.join('\n'),
        );
        expect(
          linesSaying('which it ignores: it acts in the active composition'),
          linesMarked(compositionProbe, '// marked'),
          reason: found.join('\n'),
        );
      },
      timeout: analysisBound,
      skip: runWithoutParent(),
    );

    test('holds every key the generated constants hold, and none beside', () {
      final Set<String> keys = generatedKeys();
      expect(keys, containsAll(<String>['start', 'in', 'layers', 'comp']));
      expect(keys, isNot(contains('no.such.key')));
    });
  });

  group('a key the parent renames', () {
    test(
      'with its name changes the generated code, and every held file that '
      'names the key, a stand-in, a batch step or a call, no longer compiles',
      () async {
        // The key of the issue's evidence, which the timeline's stand-in reads, and one a batch
        // step of the timeline's controller sends.
        final Map<String, Object?> model = renamed(
          'layer.timing',
          'start',
          spelled: 'startAt',
          named: 'startAt',
        );
        final Map<String, String> files = await generatedFrom(model);
        final String held = File(p.join(repositoryRoot.path, keysSource))
            .readAsStringSync();
        expect(files[keysFile], isNot(held));
        final List<(String, String)> timing = keysDeclared(
          files[keysFile]!,
        )['LayerTimingKeys']!;
        expect(timing, contains(('startAt', 'startAt')));
        expect(timing, isNot(contains(('start', 'start'))));
        expect(
          files['layer_commands.dart'],
          contains('LayerTimingKeys.startAt: startAt'),
        );

        final List<String> sources = heldSources(heldPlaces);
        final Map<String, Set<int>> naming = await namingIn(
          sources,
          constants: <(String, String)>{('LayerTimingKeys', 'start')},
          parameters: <(String, String, String)>{
            ('LayerCommands', 'timing', 'start'),
            ('LayerCommands', 'timingStep', 'start'),
          },
        );
        expect(
          naming.keys,
          containsAll(<String>[
            'example/test/timeline_fake.dart',
            'lib/src/controllers/timeline_controller.dart',
          ]),
        );
        final (_, Map<String, List<String>> errors) = await resolve(
          sources,
          overlays: overGenerated(files),
        );
        // Every file that names the key fails where it names it, and no other file fails.
        expect(<String, Set<int>>{
          for (final MapEntry<String, List<String>> each in errors.entries)
            if (each.value.isNotEmpty)
              each.key: <int>{
                for (final String error in each.value)
                  int.parse(error.split(':').first),
              },
        }, naming);
      },
      timeout: analysisBound,
      skip: runWithoutParent(),
    );

    test(
      'with a batch step\'s key changes the step, and the controller that '
      'makes the step no longer compiles',
      () async {
        final Map<String, String> files = await generatedFrom(
          renamed(
            'edit.splitLayer',
            'layers',
            spelled: 'layerIds',
            named: 'layerIds',
          ),
        );
        expect(
          files['edit_commands.dart'],
          contains('EditSplitLayerKeys.layerIds: layerIds'),
        );
        const String controller =
            'lib/src/controllers/timeline_controller.dart';
        final (_, Map<String, List<String>> errors) = await resolve(<String>[
          controller,
          'example/test/timeline_fake.dart',
        ], overlays: overGenerated(files));
        expect(
          errors[controller],
          contains(contains("The named parameter 'layers' isn't defined")),
        );
        expect(
          errors['example/test/timeline_fake.dart'],
          isNotEmpty,
          reason: 'the stand-in reads the key a split is sent',
        );
      },
      timeout: analysisBound,
      skip: runWithoutParent(),
    );

    test(
      'with the same name in Dart changes the constant\'s text, which the '
      'stand-in reads and the generated call and step write, so both follow',
      () async {
        final Map<String, String> files = await generatedFrom(
          renamed('layer.timing', 'start', spelled: 'startAt', named: 'start'),
        );
        expect(
          keysDeclared(files[keysFile]!)['LayerTimingKeys'],
          contains(('start', 'startAt')),
        );
        expect(
          files['layer_commands.dart'],
          contains('LayerTimingKeys.start: start'),
        );
        final Map<String, String> overlays = overGenerated(files);
        final (_, Map<String, List<String>> errors) = await resolve(
          heldSources(heldPlaces),
          overlays: overlays,
        );
        expect(<String, List<String>>{
          for (final MapEntry<String, List<String>> each in errors.entries)
            if (each.value.isNotEmpty) each.key: each.value,
        }, isEmpty);
        expect(
          await valueNamedIn(
            'example/test/timeline_fake.dart',
            'LayerTimingKeys',
            'start',
            overlays: overlays,
          ),
          'startAt',
        );
      },
      timeout: analysisBound,
      skip: runWithoutParent(),
    );
  });

  test('the keys stand in a library of their own: '
      'package:effects_dart/command_keys.dart exports every class of them and '
      'their type, and nothing else, and neither the package\'s library an app '
      'imports nor the facade\'s barrel exports one', () async {
    final String root = repositoryRoot.absolute.path;
    final AnalysisContextCollection collection = AnalysisContextCollection(
      includedPaths: <String>[p.join(root, 'lib')],
      sdkPath: dartSdkPath,
    );
    Future<Set<String>> exported(String library) async {
      final String path = p.join(root, library);
      final SomeLibraryElementResult result = await collection
          .contextFor(path)
          .currentSession
          .getLibraryByUri(Uri.file(path).toString());
      expect(result, isA<LibraryElementResult>(), reason: library);
      return (result as LibraryElementResult)
          .element
          .exportNamespace
          .definedNames2
          .keys
          .toSet();
    }

    final Set<String> keys = keysDeclared(
      File(p.join(root, keysSource)).readAsStringSync(),
    ).keys.toSet();
    expect(keys, isNotEmpty);
    expect(await exported('lib/command_keys.dart'), <String>{...keys, keyType});
    for (final String library in <String>[
      'lib/effects_dart.dart',
      'lib/src/generated/facade.dart',
    ]) {
      expect(
        (await exported(library)).intersection(<String>{...keys, keyType}),
        isEmpty,
        reason: library,
      );
    }
  }, timeout: analysisBound);

  test('the package\'s AGENTS.md names, in its section on the facade, the '
      'one key of a command written by hand as the one the check allows, and '
      'the library the keys stand in', () {
    final String agents = File(p.join(repositoryRoot.path, 'AGENTS.md'))
        .readAsStringSync();
    final String facade = agents.substring(
      agents.indexOf('## 4. The generated facade'),
      agents.indexOf('## 5.'),
    );
    expect(
      'one exception: '.allMatches(facade),
      hasLength(1),
      reason: 'the section states the exception for a key once',
    );
    expect(
      facade,
      contains('one exception: `${everyCommandKey.$1}.${everyCommandKey.$2}`'),
    );
    expect(facade, contains('`package:effects_dart/command_keys.dart`'));
  });
}
