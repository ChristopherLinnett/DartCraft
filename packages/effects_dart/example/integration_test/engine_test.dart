// The package on a device, against a running EffectCraft engine: every call
// here crosses the real bridge to the engine the plugin registered natively.
// Nothing in this file asks which platform it runs on, so it is, with the
// exports of `state_jobs_test.dart`, the test of every platform the package
// starts an engine on.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:effects_dart_example/main.dart';
import 'package:effects_dart_example/tour.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'engine_questions.dart';
import 'support.dart';

/// The names of the compositions [engine]'s document holds, as the engine
/// lists its project's items.
Future<List<String>> compositionsOf(EffectsEngine engine) async => <String>[
  for (final Object? item in valueIn<List<Object?>>(
    await answered(engine.project.summary(), 'the project summary'),
    'items',
  ))
    if (valueIn<String>(item, 'type') == 'Composition')
      valueIn<String>(item, 'name'),
];

/// Makes a composition called [name] in [engine]'s document.
Future<void> makeComposition(EffectsEngine engine, String name) =>
    answered(engine.comp.new_(name: name), 'the composition "$name", made');

/// The message of an MCP transport that calls [tool] with no arguments.
Map<String, Object?> toolCall(
  String tool, {
  required int id,
}) => <String, Object?>{
  'jsonrpc': '2.0',
  'id': id,
  'method': 'tools/call',
  'params': <String, Object?>{'name': tool, 'arguments': <String, Object?>{}},
};

/// The JSON a tool answered, which its reply carries as text inside the
/// envelope of the MCP transport: the second parse of such a reply. It is a
/// function of the library, which holds nothing, so that it can be sent to the
/// isolate a long reply is decoded on.
Object? toolAnswer(Object? reply) => jsonDecode(
  valueIn<String>(
    valueIn<List<Object?>>(valueIn<Object>(reply, 'result'), 'content').single,
    'text',
  ),
);

/// The name of the isolate a second parse runs on, as what the parse answers:
/// the second parse of a reply runs where the first does, so this says where
/// the reply was decoded.
Object? isolateOfParse(Object? reply) => Isolate.current.debugName;

/// Matches the failure of a call made of an engine that was shut down: the
/// kind the parent answers such a call with, in the words of the core, which
/// no longer holds the engine to ask. Two calls are not such: a second shut
/// down, which succeeds and ends nothing, and `recovery`, which answers what
/// it answered before the end — the two the parent's own SDK answers after an
/// engine's end, held by [expectRecoveryAgain] and by the second shut down
/// each end test waits.
final Matcher failsAsShutDown = throwsA(
  isA<InternalErrorException>().having(
    (InternalErrorException e) => e.message,
    'message',
    startsWith('not-started: no engine is running under handle '),
  ),
);

/// Holds that [later], a `recovery` read of an engine that has ended, is what [before], a read
/// made of the same engine while it ran, answered: the parent's own engine answers `recovery` at
/// any time, and the core hands back the report it read at the start, field for field, since
/// `Recovery` compares no further than its lists and their notes.
void expectRecoveryAgain(Recovery later, Recovery before) {
  expect(later.removed, before.removed);
  expect(later.untouched, before.untouched);
  expect(later.refused, before.refused);
  expect(later.failed, before.failed);
  expect(later.journal, before.journal);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  boundedTest(
    'an engine starts, runs comp.new through exec, reads it back and shuts '
    'down',
    () async {
      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(),
        'the started engine',
        end: shutDown,
      );
      final int comp = valueIn<int>(
        await answered(
          engine.exec(
            EngineCommandIds.compNew,
            params: <String, Object?>{
              CompNewKeys.name: 'First',
              CompNewKeys.width: 640,
              CompNewKeys.height: 360,
            },
          ),
          'the made composition',
        ),
        'comp',
      );
      final Object? read = await answered(
        engine.exec(
          EngineCommandIds.compInfo,
          params: <String, Object?>{CompInfoKeys.comp: comp},
        ),
        'the composition info',
      );
      expect(valueIn<int>(read, 'id'), comp);
      expect(valueIn<String>(read, 'name'), 'First');
      expect(valueIn<int>(read, 'width'), 640);
      expect(valueIn<int>(read, 'height'), 360);
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a method of the engine other than exec crosses under its own name: a '
    'run of two steps, and the properties of the layer they made',
    () async {
      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(),
        'the started engine',
        end: shutDown,
      );
      final List<Object?> answers = await answered(
        engine.run(const <RunStep>[
          RunStep(
            EngineCommandIds.compNew,
            params: <String, Object?>{CompNewKeys.name: 'Run'},
          ),
          RunStep(
            EngineCommandIds.layerNewSolid,
            params: <String, Object?>{LayerNewSolidKeys.name: 'Made by a run'},
          ),
        ]),
        'the run of steps',
      );
      expect(answers, hasLength(2));
      // A run answers each step as the command it ran and what the command
      // answered.
      final Map<String, Object?> properties = await answered(
        engine.props(
          layer: ItemReference.number(
            valueIn<int>(valueIn<Object>(answers.last, 'result'), 'layer'),
          ),
          flat: true,
        ),
        'the layer tree',
      );
      expect(properties['name'], 'Made by a run');
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a content fill started as a job fills the layer its id names',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('fill-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsEngine engine = await made(
        EffectsEngine.start(folders: foldersIn(container)),
        'the started engine',
        end: (EffectsEngine late) => late.shutDown(),
      );
      await answered(
        engine.comp.new_(width: 96, height: 64, frameRate: 10, duration: 0.2),
        'the made composition',
      );
      // Each with a hole for the fill to close. The last one made stands first.
      final List<int> layers = <int>[
        for (final String name in <String>['Lower', 'Upper'])
          valueIn<int>(
            await answered(
              engine.layer.newSolid(name: name),
              'the layer $name, made',
            ),
            'layer',
          ),
      ];
      for (final int layer in layers) {
        await answered(
          engine.layer.addMask(
            layer: ItemReference.id(layer),
            rect: <int>[30, 20, 20, 18],
            mode: 'subtract',
          ),
          'the hole in the layer $layer, made',
        );
      }
      final EngineJob fill = await answered(
        engine.job(EngineMethods.contentFillGenerate, <String, Object?>{
          ContentFillGenerateMethodKeys.layer: ItemReference.id(layers.first),
          ContentFillGenerateMethodKeys.outputDir: '$container/fill',
        }),
        'the fill, started',
      );
      expect(
        valueIn<String>(await answered(fill.result, 'the fill'), 'name'),
        contains('Lower'),
      );
    },
    timeout: testLimit,
  );

  boundedTest(
    'jsonNull crosses as JSON null: a property that names a layer is set '
    'to none, one undo gives the layer back, and a property that cannot '
    'hold none is the engine\'s typed refusal',
    () async {
      final dispose = endsOnce((EffectsDocument late) => late.dispose());
      final EffectsDocument document = await made(
        EffectsDocument.start(),
        'the started document',
        end: dispose,
      );
      final EffectsEngine engine = document.engine;
      final int comp = valueIn<int>(
        await answered(
          engine.comp.new_(name: 'Matte', width: 640, height: 360),
          'the made composition',
        ),
        'comp',
      );
      final int source = valueIn<int>(
        await answered(
          engine.layer.newSolid(name: 'Source'),
          'the added solid layer Source',
        ),
        'layer',
      );
      final int matted = valueIn<int>(
        await answered(
          engine.layer.newSolid(name: 'Matted'),
          'the added solid layer Matted',
        ),
        'layer',
      );
      final ItemReference compReference = ItemReference.number(comp);
      final ItemReference mattedReference = ItemReference.number(matted);
      // The effect holds a layer reference, which names no layer until it is
      // pointed at one.
      await answered(
        engine.effect.apply(
          effect: ItemReference.name('Set Matte'),
          layers: <int>[matted],
        ),
        'the effect applied',
      );
      const String matteLayer = 'effects/#1/takeMatteFromLayer';
      Future<Object?> matteValue() async => (await answered(
        engine.get(
          path: matteLayer,
          layer: mattedReference,
          comp: compReference,
        ),
        'the property read',
      ))['value'];
      expect(await matteValue(), isNull);

      await answered(
        engine.prop.set_(
          layer: ItemReference.number(matted),
          path: matteLayer,
          value: source,
        ),
        'the matte layer set to the source',
      );
      expect(await matteValue(), source);

      await answered(
        engine.prop.set_(
          layer: ItemReference.number(matted),
          path: matteLayer,
          value: jsonNull,
        ),
        'the matte layer set to none',
      );
      expect(await matteValue(), isNull);

      await answered(engine.edit.undo(), 'the undo');
      expect(await matteValue(), source);

      // A property that cannot hold none refuses it in the engine's words for
      // null. A call with no value is refused as a failed command too, as
      // missing `value`, so these words are what tell that the null arrived.
      await expectLater(
        answered(
          engine.prop.set_(
            layer: ItemReference.number(matted),
            path: 'transform/opacity',
            value: jsonNull,
          ),
          'the no-opacity the engine was to refuse',
        ),
        throwsA(
          isA<CommandFailedException>().having(
            (CommandFailedException e) => e.message,
            'message',
            contains("can't use null for a scalar property"),
          ),
        ),
      );
      await answered(dispose(document), 'the deallocation');
    },
    timeout: testLimit,
  );

  boundedTest(
    'the tour says what it says it does: a command as a method, an enum '
    'key, extra, ids read from replies, and a refusal caught by its '
    'type',
    () async {
      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(),
        'the started engine',
        end: shutDown,
      );
      final List<String> lines = <String>[];
      await answered(tour(engine, lines.add), 'the tour');
      await answered(shutDown(engine), 'the shut down');
      expect(lines.sublist(0, lines.length - 1), <String>[
        'made the composition "Title card", 1920 by 1080, with 1 layer in it',
        'a word the list does not hold is still a value: '
            'LayerAddMaskShape(heart)',
        'inverted 1 mask of the layer',
        'took back 2 steps: the mask and its inversion',
        'masked the layer again, naming its composition',
      ]);
      // The refusal is said in the engine's own words, which are EffectCraft's
      // to choose: the line is held to be the one the tour says only when the
      // refusal was of the kind it catches, and to name the layer asked for.
      expect(
        lines.last,
        allOf(startsWith('make the layer first: '), contains('$absentLayer')),
      );
    },
    timeout: testLimit,
  );

  group('a document over a started engine', () {
    boundedTest('holds the engine\'s state: a command made through the document '
        'changes a slice to the engine\'s own answer, with no read asked '
        'for', () async {
      final dispose = endsOnce((EffectsDocument late) => late.dispose());
      final EffectsDocument document = await made(
        EffectsDocument.start(),
        'the started document',
        end: dispose,
      );
      final DocumentSlice<CompositionsState> compositions =
          document.compositions;
      final List<CompositionsState?> told = <CompositionsState?>[];
      compositions.addListener(() => told.add(compositions.value));
      expect(
        await answered(document.refresh(), 'the refreshed document'),
        RefreshOutcome.readEverything,
      );
      expect(document.error.value, isNull);
      expect(
        compositions.value,
        const CompositionsState(<CompositionSummary>[]),
      );

      final Future<void> changed = nextChangeOf(
        compositions,
        what: 'the compositions slice, told next',
      );
      final Future<Object?> making = answered(
        document.engine.comp.new_(
          name: 'Through the document',
          width: 640,
          height: 360,
        ),
        'the made composition',
      );
      // Joined at once: whichever of the notice and the command fails first
      // reaches this await as the test's own failure, instead of going
      // unclaimed beside a call that is still under way.
      final List<Object?> toldAndMade = await Future.wait(<Future<Object?>>[
        changed.then((_) => null),
        making,
      ]);
      final int comp = valueIn<int>(
        toldAndMade[1]! as Map<String, Object?>,
        'comp',
      );

      // What the engine itself answers of the composition, asked directly.
      final Object? own = await answered(
        document.engine.comp.info(comp: ItemReference.number(comp)),
        'the composition info',
      );
      expect(
        compositions.value,
        CompositionsState(<CompositionSummary>[
          CompositionSummary(
            id: valueIn<int>(own, 'id'),
            name: valueIn<String>(own, 'name'),
            size: ItemSize(
              valueIn<int>(own, 'width'),
              valueIn<int>(own, 'height'),
            ),
            // The engine writes a duration and a rate as the numbers they are,
            // so they are read as a `num`.
            duration: valueIn<num>(own, 'duration').toDouble(),
            frameRate: valueIn<num>(own, 'frameRate').toDouble(),
            layerCount: valueIn<List<Object?>>(own, 'layers').length,
          ),
        ]),
      );
      expect(
        compositions.value!.compositions.single.name,
        'Through the document',
      );
      expect(compositions.value!.compositions.single.id, comp);
      expect(told.last, compositions.value);
      expect(compositions.error.value, isNull);
      expect(document.error.value, isNull);
      await answered(document.engine.shutDown(), 'the shut down');
    }, timeout: testLimit);

    boundedTest(
      'reads every slice from the engine\'s own replies: the project, the '
      'editor\'s state, a composition, a layer, its property tree and one '
      'property, which a call through the document changes',
      () async {
        final dispose = endsOnce((EffectsDocument late) => late.dispose());
        final EffectsDocument document = await made(
          EffectsDocument.start(),
          'the started document',
          end: dispose,
        );
        final EffectsEngine engine = document.engine;
        final int comp = valueIn<int>(
          await answered(
            engine.comp.new_(name: 'Read whole', width: 640, height: 360),
            'the made composition',
          ),
          'comp',
        );
        final int layer = valueIn<int>(
          await answered(
            engine.layer.newSolid(name: 'Backdrop'),
            'the added solid layer',
          ),
          'layer',
        );
        const String opacity = 'transform/opacity';

        final CompositionSlices composition = document.composition(comp);
        final LayerSlices ofLayer = composition.layer(layer);
        final DocumentSlice<PropertyState> property = ofLayer.property(opacity);
        final Map<String, DocumentSlice<Object>> slices =
            <String, DocumentSlice<Object>>{
              'project': document.project,
              'compositions': document.compositions,
              'activeComposition': document.activeComposition,
              'selection': document.selection,
              'playhead': document.playhead,
              'settings': composition.settings,
              'layers': composition.layers,
              'workArea': composition.workArea,
              'row': ofLayer.row,
              'properties': ofLayer.properties(),
              'property': property,
            };
        for (final DocumentSlice<Object> slice in slices.values) {
          slice.addListener(() {});
        }
        expect(
          await answered(document.refresh(), 'the refreshed document'),
          RefreshOutcome.readEverything,
        );
        expect(document.error.value, isNull);
        slices.forEach((String name, DocumentSlice<Object> slice) {
          expect(slice.error.value, isNull, reason: name);
          expect(slice.isClosed, isFalse, reason: name);
          expect(slice.value, isNotNull, reason: name);
        });

        // Each against what the engine answers when asked directly.
        final Object? own = await answered(
          engine.comp.info(comp: ItemReference.number(comp)),
          'the composition info',
        );
        expect(composition.settings.value!.width, valueIn<int>(own, 'width'));
        expect(composition.settings.value!.height, valueIn<int>(own, 'height'));
        expect(
          composition.settings.value!.duration,
          valueIn<num>(own, 'duration').toDouble(),
        );
        expect(composition.layers.value!.layers.single.id, layer);
        expect(composition.layers.value!.layers.single.name, 'Backdrop');
        expect(ofLayer.row.value, composition.layers.value!.layers.single);
        expect(document.activeComposition.value!.active, comp);
        expect(document.playhead.value!.composition, comp);
        expect(
          document.project.value!.items.map((ProjectItem item) => item.name),
          containsAll(<String>['Read whole', 'Backdrop']),
        );
        expect(
          ofLayer.properties().value!.root.children!.map(
            (PropertyNode node) => node.path,
          ),
          contains('transform'),
        );
        final Map<String, Object?> before = await answered(
          engine.get(path: opacity, layer: ItemReference.number(layer)),
          'the property read',
        );
        expect(property.value!.value, before['value']);
        expect(property.value!.animated, isFalse);

        // A call through the document changes the property, and the slice
        // follows it to what the engine answers now.
        final Future<void> changed = nextChangeOf(
          property,
          what: 'the property tree, read next',
        );
        // Joined at once, so that a failure of the notice before the set
        // answers — or of the set while the notice still waits — reaches
        // this await as the test's own failure.
        await Future.wait(<Future<Object?>>[
          changed.then((_) => null),
          answered(
            engine.set(
              path: opacity,
              layer: ItemReference.number(layer),
              value: 37,
            ),
            'the value set',
          ).then((_) => null),
        ]);
        final Map<String, Object?> after = await answered(
          engine.get(path: opacity, layer: ItemReference.number(layer)),
          'the property read',
        );
        expect(after['value'], isNot(before['value']));
        expect(property.value!.value, after['value']);
        expect(property.error.value, isNull);
        expect(document.error.value, isNull);
        await answered(engine.shutDown(), 'the shut down');
      },
      timeout: testLimit,
    );

    boundedTest(
      'ends as its engine is shut down through it: a refresh is answered '
      'that the document was disposed of, a call through it is the '
      'engine\'s typed failure, never a wait, and a dispose afterwards asks '
      'the engine for nothing more',
      () async {
        final int running = (await answered(
          CraftEngine.running(),
          'the running engines',
        )).length;
        final dispose = endsOnce((EffectsDocument late) => late.dispose());
        final EffectsDocument document = await made(
          EffectsDocument.start(),
          'the started document',
          end: dispose,
        );
        final DocumentSlice<CompositionsState> compositions =
            document.compositions..addListener(() {});
        await makeComposition(document.engine, 'Before the end');
        expect(
          await answered(document.refresh(), 'the refreshed document'),
          RefreshOutcome.readEverything,
        );
        final CompositionsState? last = compositions.value;
        expect(last!.compositions.single.name, 'Before the end');
        final Recovery atStart = await answered(
          document.engine.recovery(),
          'what recovery answers an engine that has ended, as at the start',
        );

        await answered(
          document.engine.shutDown(),
          'the end of the engine under a document still held',
        );
        expect(
          await answered(CraftEngine.running(), 'the running engines'),
          hasLength(running),
        );
        expect(
          await answered(
            document.refresh(),
            'a read asked of a document whose engine ended',
          ),
          RefreshOutcome.disposed,
        );
        await expectLater(
          makeComposition(document.engine, 'After the end'),
          failsAsShutDown,
        );
        // The two calls the parent's own engine answers after its end, through
        // the bridge: recovery tells the start's report back again, and this
        // dispose afterwards meets no error.
        expectRecoveryAgain(
          await answered(
            document.engine.recovery(),
            'what recovery answers an engine that has ended',
          ),
          atStart,
        );
        await answered(
          dispose(document),
          'the end of the document whose engine ended first',
        );
        // The state stays what the engine last answered, with no failure of a
        // read that was never made.
        expect(compositions.value, same(last));
        expect(compositions.error.value, isNull);
        expect(document.error.value, isNull);
      },
      timeout: testLimit,
    );

    boundedTest(
      'that is disposed of ends the engine it started, which the native '
      'side holds no more: a call through the document is the engine\'s '
      'typed failure, never a wait, a second dispose asks for nothing more, '
      'and a shut down afterwards is answered as the engine answers a '
      'second one',
      () async {
        final int running = (await answered(
          CraftEngine.running(),
          'the running engines',
        )).length;
        final dispose = endsOnce((EffectsDocument late) => late.dispose());
        final EffectsDocument document = await made(
          EffectsDocument.start(),
          'the started document',
          end: dispose,
        );
        final DocumentSlice<CompositionsState> compositions =
            document.compositions..addListener(() {});
        await makeComposition(document.engine, 'Before the dispose');
        expect(
          await answered(document.refresh(), 'the refreshed document'),
          RefreshOutcome.readEverything,
        );
        expect(
          await answered(CraftEngine.running(), 'the running engines'),
          hasLength(running + 1),
        );
        final CompositionsState? last = compositions.value;
        final Recovery atStart = await answered(
          document.engine.recovery(),
          'what recovery answers an engine that has ended, as at the start',
        );

        await answered(
          dispose(document),
          'the end of the document, taking its engine with it',
        );
        expect(
          await answered(CraftEngine.running(), 'the running engines'),
          hasLength(running),
        );
        expect(
          await answered(document.refresh(), 'the refreshed document'),
          RefreshOutcome.disposed,
        );
        await expectLater(compositionsOf(document.engine), failsAsShutDown);
        await answered(
          document.dispose(),
          'a second dispose, asked for nothing more',
        );
        // The parent's SDK answers a second shut down with nothing, and the
        // core keeps it: this shut down after the dispose succeeds and ends
        // nothing, and recovery tells the start's report back as it did.
        await answered(
          document.engine.shutDown(),
          'the second shut down, which the engine answers with nothing',
        );
        expectRecoveryAgain(
          await answered(
            document.engine.recovery(),
            'what recovery answers an engine that has ended',
          ),
          atStart,
        );
        expect(compositions.value, same(last));
        expect(document.error.value, isNull);
      },
      timeout: testLimit,
    );

    boundedTest(
      'starts its engine in the folders, with the GPU choice and with the '
      'length an app gives it',
      () async {
        final Directory scratch = Directory.systemTemp.createTempSync(
          'document-',
        );
        addTearDown(() => scratch.deleteSync(recursive: true));
        final String container = '${scratch.path}/container';
        final dispose = endsOnce((EffectsDocument late) => late.dispose());
        final EffectsDocument document = await made(
          EffectsDocument.start(
            folders: foldersIn(container),
            gpu: GpuChoice.cpuOnly,
            heavyReadLength: 7,
          ),
          'the started document',
          end: dispose,
        );
        expect(document.heavyReadLength, 7);
        expect(Directory('$container/config').existsSync(), isTrue);
        expect(
          valueIn<String>(
            valueIn<Object>(
              await answered(
                document.engine.project.summary(),
                'the project summary',
              ),
              'renderer',
            ),
            'active',
          ),
          'cpu',
        );
        final Recovery recovery = await answered(
          document.engine.recovery(),
          'the recovery',
        );
        expect(recovery.removed, isEmpty);
        await answered(document.engine.shutDown(), 'the shut down');
      },
      timeout: testLimit,
    );
  });

  group('folders', () {
    late Directory scratch;

    setUp(() => scratch = Directory.systemTemp.createTempSync('folders-'));
    tearDown(() => scratch.deleteSync(recursive: true));

    boundedTest('an engine starts in the folders an app names, and makes its '
        'working folders there', () async {
      final String container = '${scratch.path}/container';
      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(folders: foldersIn(container)),
        'the started engine',
        end: shutDown,
      );
      await makeComposition(engine, 'In named folders');
      expect(await compositionsOf(engine), <String>['In named folders']);
      await answered(shutDown(engine), 'the shut down');
      for (final String working in <String>[
        'config',
        'cache',
        'models',
        'staged',
      ]) {
        expect(
          Directory('$container/$working').existsSync(),
          isTrue,
          reason: working,
        );
      }
    }, timeout: testLimit);

    boundedTest(
      'a container that cannot be made is a typed failure that names it, '
      'and the next start still answers',
      () async {
        // A file stands where the container should be, which no platform lets
        // a folder be made over.
        final String blocked = '${scratch.path}/blocked';
        File(blocked).writeAsStringSync('a file where a folder should be');
        await expectLater(
          answered(
            EffectsEngine.start(folders: foldersIn(blocked)),
            'a start into a container that is no folder',
          ),
          throwsA(
            isA<IoException>().having(
              (IoException e) => e.message,
              'message',
              allOf(
                startsWith('cannot create the container folder '),
                contains('/blocked: '),
              ),
            ),
          ),
        );
        final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
        final EffectsEngine engine = await made(
          EffectsEngine.start(folders: foldersIn('${scratch.path}/container')),
          'the started engine',
          end: shutDown,
        );
        expect(await compositionsOf(engine), isEmpty);
        await answered(shutDown(engine), 'the shut down');
      },
      timeout: testLimit,
    );

    boundedTest(
      'a container where no app may write is a typed failure that names '
      'it',
      () async {
        // The root of the file system, which neither platform lets an app
        // make a folder in.
        const String container = '/effects-dart-may-not-write-here';
        await expectLater(
          answered(
            EffectsEngine.start(folders: foldersIn(container)),
            'a start whose folder could not be made',
          ),
          throwsA(
            isA<IoException>().having(
              (IoException e) => e.message,
              'message',
              startsWith('cannot create the container folder $container: '),
            ),
          ),
        );
      },
      timeout: testLimit,
    );

    boundedTest(
      'a working folder outside the container is a typed failure that '
      'names both',
      () async {
        final String container = '${scratch.path}/container';
        final String outside = '${scratch.path}/elsewhere/config';
        await expectLater(
          answered(
            EffectsEngine.start(folders: foldersIn(container, config: outside)),
            'a start whose config folder lies outside',
          ),
          throwsA(
            isA<IoException>().having(
              (IoException e) => e.message,
              'message',
              'the config folder $outside is outside the container $container: '
                  'the engine writes only inside its container',
            ),
          ),
        );
      },
      timeout: testLimit,
    );
  });

  group('the GPU choice reaches the engine, which reports how it renders', () {
    Future<Object> rendererOf(EffectsEngine engine) async => valueIn<Object>(
      await answered(engine.project.summary(), 'the project summary'),
      'renderer',
    );

    boundedTest('asked to render on the CPU, it says that it does', () async {
      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(gpu: GpuChoice.cpuOnly),
        'the started engine',
        end: shutDown,
      );
      expect(valueIn<String>(await rendererOf(engine), 'active'), 'cpu');
      await answered(shutDown(engine), 'the shut down');
    }, timeout: testLimit);

    boundedTest(
      'asked for a GPU, it names the device it renders on, or says why '
      'it has none',
      () async {
        final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
        final EffectsEngine engine = await made(
          EffectsEngine.start(),
          'the started engine',
          end: shutDown,
        );
        await infoOnceTheGpuStarted(engine);
        final Object renderer = await rendererOf(engine);
        // Which of the two a device answers is the device's own, so it is said
        // where a run on it is read.
        debugPrint('the engine renders on: $renderer');
        switch (valueIn<String>(renderer, 'active')) {
          case 'gpu':
            expect(valueIn<String>(renderer, 'adapter'), isNotEmpty);
          case 'cpu':
            expect(valueIn<String>(renderer, 'why'), isNotEmpty);
          case final String other:
            fail('the engine renders on neither a GPU nor the CPU: $other');
        }
        await answered(shutDown(engine), 'the shut down');
      },
      timeout: testLimit,
    );
  });

  boundedTest(
    'a second start is a second engine, with a thread and a document of '
    'its own',
    () async {
      final shutFirst = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine first = await made(
        EffectsEngine.start(),
        'the first engine, started',
        end: shutFirst,
      );
      final shutSecond = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine second = await made(
        EffectsEngine.start(),
        'the second engine, started',
        end: shutSecond,
      );
      await makeComposition(first, 'In the first');
      expect(await compositionsOf(first), <String>['In the first']);
      expect(await compositionsOf(second), isEmpty);
      await makeComposition(second, 'In the second');
      expect(await compositionsOf(first), <String>['In the first']);
      expect(await compositionsOf(second), <String>['In the second']);
      // Each answers while the other works, and the end of one is not the
      // other's.
      expect(
        await Future.wait(<Future<List<String>>>[
          compositionsOf(first),
          compositionsOf(second),
        ]),
        <List<String>>[
          <String>['In the first'],
          <String>['In the second'],
        ],
      );
      await answered(shutFirst(first), 'the first engine\'s shut down');
      expect(await compositionsOf(second), <String>['In the second']);
      await answered(shutSecond(second), 'the second engine\'s shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a start after a shut down is a new engine, and the one shut down '
    'answers no call but its report and a second shut down',
    () async {
      final shutEnded = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine ended = await made(
        EffectsEngine.start(),
        'the engine to be shut down, started',
        end: shutEnded,
      );
      await makeComposition(ended, 'Before the shut down');
      final Recovery atStart = await answered(ended.recovery(), 'the recovery');
      await answered(
        shutEnded(ended),
        'the first shut down of the engine to end',
      );

      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(),
        'the engine started after it',
        end: shutDown,
      );
      expect(await compositionsOf(engine), isEmpty);
      await makeComposition(engine, 'After the shut down');
      expect(await compositionsOf(engine), <String>['After the shut down']);

      await expectLater(compositionsOf(ended), failsAsShutDown);
      await expectLater(
        answered(ended.mcp('{}'), 'an empty line to the ended engine'),
        failsAsShutDown,
      );
      await expectLater(
        answered(
          ended.mcpJson(toolCall(EngineTools.getProject, id: 1)),
          'a read of the project from the ended engine',
        ),
        failsAsShutDown,
      );
      // The two calls the parent's own engine answers after its end, through
      // the bridge: recovery tells the start's report back again, and a second
      // shut down answers with nothing and ends nothing — after it, the engine
      // answers no other call any more than before, and the new start is none
      // the wiser.
      expectRecoveryAgain(
        await answered(ended.recovery(), 'the recovery'),
        atStart,
      );
      await answered(
        ended.shutDown(),
        'the second shut down of the ended engine',
      );
      await expectLater(compositionsOf(ended), failsAsShutDown);
      // Nothing the ended one was asked reached the new one.
      expect(await compositionsOf(engine), <String>['After the shut down']);
      await answered(
        shutDown(engine),
        'the shut down of the engine started after it',
      );
    },
    timeout: testLimit,
  );

  boundedTest(
    'a whole number reaches the engine whole, whatever holds it: steps '
    'held in a double are taken back',
    () async {
      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(),
        'the started engine',
        end: shutDown,
      );
      await makeComposition(engine, 'One');
      await makeComposition(engine, 'Two');
      await makeComposition(engine, 'Three');
      final Object? history = await answered(
        engine.edit.history(steps: 2.0),
        'the history read back two steps',
      );
      expect(valueIn<List<Object?>>(history, 'redo'), hasLength(2));
      expect(await compositionsOf(engine), <String>['One']);
      // The engine takes back two steps for `2.0` too, so the steps do not tell how the count was
      // written. A refusal does: it names the value as it was sent.
      expect(
        (await refusalOf<CommandFailedException>(
          engine.edit.history(steps: -1.0),
          'a count of steps below none',
        )).message,
        endsWith(' not -1'),
      );
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a value a command cannot read is refused in words that name its key, '
    'and changes nothing: a count with a fraction, and a `merge` that is no '
    'text',
    () async {
      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(),
        'the started engine',
        end: shutDown,
      );
      await makeComposition(engine, 'As it was');
      final int layer = valueIn<int>(
        await answered(
          engine.layer.newSolid(name: 'Backdrop'),
          'the added solid layer',
        ),
        'layer',
      );
      Future<List<Object?>> held() async => <Object?>[
        await answered(engine.edit.history.list(), 'the edit history'),
        await answered(engine.comp.info(), 'the composition info'),
      ];
      final List<Object?> before = await held();
      for (final (String what, RunStep call, String key)
          in <(String, RunStep, String)>[
            (
              'a count of steps with a fraction',
              EditCommands.historyStep(steps: 1.5),
              EditHistoryKeys.steps,
            ),
            (
              'a `merge` that is no text',
              LayerCommands.timingStep(
                layers: <ItemReference>[ItemReference.number(layer)],
                delta: 1,
                extra: <String, Object?>{LayerTimingKeys.merge: true},
              ),
              LayerTimingKeys.merge,
            ),
          ]) {
        final CommandFailedException refusal =
            await refusalOf<CommandFailedException>(
              engine.exec(call.command, params: call.params),
              what,
            );
        expect(refusal.message, contains('`$key` is '), reason: what);
        expect(await held(), before, reason: what);
      }
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest(
    'a reply reaches Dart as the engine wrote it: a number written with a '
    'point is a double, and the keys are in the engine\'s order',
    () async {
      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(),
        'the started engine',
        end: shutDown,
      );
      final int comp = valueIn<int>(
        await answered(
          engine.comp.new_(name: 'As written', width: 640, height: 360),
          'the made composition',
        ),
        'comp',
      );
      final Map<String, Object?> info =
          (await answered(
                engine.comp.info(comp: ItemReference.number(comp)),
                'the composition info',
              ))!
              as Map<String, Object?>;
      // The engine writes a new composition's background as `[0.0,0.0,0.0]` and
      // its work area as `[0.0,10.01]`, whole numbers among the fractions.
      expect(
        valueIn<List<Object?>>(info, 'background'),
        everyElement(isA<double>()),
      );
      expect(valueIn<List<Object?>>(info, 'workArea').first, isA<double>());
      // A whole number written without one stays an `int`.
      expect(valueIn<Object>(info, 'width'), isA<int>());
      // The engine writes an object's keys sorted, and Dart reads them in the
      // order they were written.
      expect(info.keys.toList(), orderedEquals(info.keys.toList()..sort()));
      expect(info.keys, containsAll(<String>['background', 'workArea']));
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest('a line of the MCP transport crosses as text and as JSON, and a '
      'message that needs no reply has none', () async {
    final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
    final EffectsEngine engine = await made(
      EffectsEngine.start(),
      'the started engine',
      end: shutDown,
    );
    await makeComposition(engine, 'Asked for over MCP');
    final Map<String, Object?> call = toolCall(EngineTools.getProject, id: 7);

    final String line = (await answered(
      engine.mcp(jsonEncode(call)),
      'the mcp line reply',
    ))!;
    final Object? asText = jsonDecode(line);
    expect(valueIn<int>(asText, 'id'), 7);

    final Object? asJson = await answered(
      engine.mcpJson(call),
      'the mcp json reply, as JSON',
    );
    expect(asJson, asText);

    final Object? answer = await answered(
      engine.mcpJson(call, thenParse: toolAnswer),
      'the mcp json reply, as the tool\'s answer',
    );
    expect(answer, toolAnswer(asText));
    expect(
      <String>[
        for (final Object? item in valueIn<List<Object?>>(answer, 'items'))
          valueIn<String>(item, 'name'),
      ],
      <String>['Asked for over MCP'],
    );

    expect(
      await answered(
        engine.mcpJson(<String, Object?>{
          'jsonrpc': '2.0',
          'method': 'notifications/initialized',
        }),
        'the mcp json reply to a notification',
      ),
      isNull,
    );
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  boundedTest(
    'a reply too long to decode in place is decoded, both parses of it, '
    'to what a short one is, on another isolate than the one that asked, '
    'where a short one is decoded in place',
    () async {
      final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
      final EffectsEngine engine = await made(
        EffectsEngine.start(),
        'the started engine',
        end: shutDown,
      );
      final Map<String, Object?> call = toolCall(
        EngineTools.listCommands,
        id: 8,
      );
      final String line = (await answered(
        engine.mcp(jsonEncode(call)),
        'the mcp line reply',
      ))!;
      expect(utf8.encode(line).length, greaterThan(mcpLineInlineLimit));
      expect(
        await answered(
          engine.mcpJson(call, thenParse: toolAnswer),
          'the large mcp json reply, as the tool\'s answer',
        ),
        toolAnswer(jsonDecode(line)),
      );
      expect(
        await answered(
          engine.mcpJson(call, thenParse: isolateOfParse),
          'the large mcp json reply, told where it was parsed',
        ),
        isNot(Isolate.current.debugName),
      );
      expect(
        await answered(
          engine.mcpJson(
            toolCall(EngineTools.getProject, id: 9),
            thenParse: isolateOfParse,
          ),
          'the small mcp json reply, told where it was parsed',
        ),
        Isolate.current.debugName,
      );
      await answered(shutDown(engine), 'the shut down');
    },
    timeout: testLimit,
  );

  boundedTest('a first start found nothing an export left behind', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('recovery-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final shutDown = endsOnce((EffectsEngine late) => late.shutDown());
    final EffectsEngine engine = await made(
      EffectsEngine.start(folders: foldersIn('${scratch.path}/container')),
      'the started engine',
      end: shutDown,
    );
    final Recovery recovery = await answered(engine.recovery(), 'the recovery');
    expect(recovery.removed, isEmpty);
    expect(recovery.untouched, isEmpty);
    expect(recovery.refused, isEmpty);
    expect(recovery.failed, isEmpty);
    expect(recovery.journal, isEmpty);
    await answered(shutDown(engine), 'the shut down');
  }, timeout: testLimit);

  group('the parent\'s door for a frame and a job, on a real engine', () {
    late Directory scratch;
    late EffectsEngine engine;
    late CraftEngine core;
    late int comp;

    setUp(() async {
      // The scratch made here, which this engine's exports write into, is removed by this
      // engine's own end once it has stopped, and never apart from it: an end that does not answer
      // in its bound leaves the scratch where it is, as its failure says, rather than removing it
      // under an engine still writing there, and an end that comes late removes this scratch and
      // never the one the next test made. One that starts only after its wait gave up is ended,
      // and its scratch removed, as it comes.
      final Directory own = Directory.systemTemp.createTempSync('calls-');
      scratch = own;
      engine = await made(
        EffectsEngine.start(gpu: GpuChoice.cpuOnly),
        'the started engine, whose scratch folder stays until it has ended',
        end: (held) =>
            held.shutDown().then<void>((_) => own.deleteSync(recursive: true)),
      );
      // The newest engine the core holds is the one just started.
      core = (await answered(
        CraftEngine.running(),
        'the running engines',
      )).last;
      comp = valueIn<int>(
        await answered(
          engine.comp.new_(
            name: 'Calls',
            width: 320,
            height: 180,
            frameRate: 30,
            duration: 3,
          ),
          'the made composition',
        ),
        'comp',
      );
      await answered(
        engine.layer.newSolid(name: 'Fill', color: const HexColor('#102030')),
        'the added solid layer',
      );
    });

    boundedTest(
      'a frame answers its size and its pixels, and a PNG its file',
      () async {
        final Map<String, Object?> request = <String, Object?>{'comp': comp};
        final FrameData frame = await answered(
          core.frameBytes(request),
          'the rendered frame',
        );
        expect((frame.width, frame.height), (320, 180));
        expect(frame.bytes.length, 320 * 180 * FrameData.bytesPerPixel);
        // The solid fills the frame: blue, green, red and alpha, in that order.
        final int middle = (90 * 320 + 160) * FrameData.bytesPerPixel;
        expect(frame.bytes[middle + 3], 255);
        expect(frame.bytes[middle], greaterThan(frame.bytes[middle + 2]));
        final List<int> png = await answered(
          core.framePng(request),
          'the PNG frame',
        );
        expect(png.take(4), <int>[0x89, 0x50, 0x4e, 0x47]);
      },
      timeout: testLimit,
    );

    boundedTest(
      'a job reports its progress and answers, and one that is cancelled '
      'fails as cancelled, however often, leaving no job held and the engine '
      'answering',
      () async {
        final String written = '${scratch.path}/whole.mp4';
        final CraftJob whole = await answered(
          core.startJob('export', <String, Object?>{
            'comp': comp,
            'output': written,
          }),
          'the whole movie export, started',
        );
        final List<Progress> heard = <Progress>[];
        final StreamSubscription<Progress> listening = whole.progress.listen(
          heard.add,
        );
        expect(
          await answered(whole.result, 'the whole movie export\'s own answer'),
          isA<Map<Object?, Object?>>(),
        );
        await answered(
          listening.cancel(),
          'the export\'s progress hearing, closed',
        );
        expect(heard, isNotEmpty);
        expect(File(written).existsSync(), isTrue);

        final CraftJob cancelled = await answered(
          core.startJob('export', <String, Object?>{
            'comp': comp,
            'output': '${scratch.path}/cancelled.mp4',
          }),
          'the export to be cancelled, started',
        );
        await Future.wait(<Future<void>>[
          answered(cancelled.cancel(), 'the cancel, asked of the export'),
          answered(
            cancelled.cancel(),
            'the same cancel, asked again beside it',
          ),
        ]);
        await expectLater(
          answered(cancelled.result, 'the cancelled movie export\'s end'),
          throwsA(isA<CancelledException>()),
        );
        await answered(cancelled.cancel(), 'the cancellation');
        expect(await answered(core.jobs(), 'the jobs list'), isEmpty);
        expect(await compositionsOf(engine), <String>['Calls']);
      },
      timeout: testLimit,
    );
  });

  // The app itself comes last: it is the whole path at once, so when a part
  // of the path fails, a test before this one has named it.
  boundedTestWidgets(
    'the example app starts a document, walks its engine through '
    'the tour, and shows the document\'s state and that the engine shut '
    'down',
    (WidgetTester tester) async {
      await mountFrame(
        tester,
        const ExampleApp(),
        'the example app laid out on the screen, its first frame drawn',
      );
      final Finder done = find.text(finished);
      // The tour is many calls of the engine one after another, each its own answer: it is given
      // the minute it always had, which is no one wait's patience.
      await pumpUntil(
        tester,
        () => done.evaluate().isNotEmpty,
        'the example app\'s tour, to its end',
        standsAt: () => <String?>[
          for (final Text text in tester.widgetList<Text>(find.byType(Text)))
            text.data,
        ],
        within: const Duration(seconds: 60),
      );
      expect(done, findsOneWidget);
      expect(find.textContaining('refused: '), findsNothing);
      // The app's own widget shows the document's state as the engine last
      // answered it: the composition the tour made, with the layer it kept.
      expect(
        find.text('the document holds: "Title card", 1920 by 1080, layers: 1'),
        findsOneWidget,
      );
    },
    timeout: testLimit,
  );
}
