// The state layer against a real engine, on a device: every slice of a document that started its
// engine through the plugin equals what the engine answers when it is asked another way, after an
// edit, an undo, a redo, a save and a reopen; every field a read of the state layer reads is in the
// replies of the engine at the pin, as the recordings the gate's stand-ins answer with hold it;
// the bridge's own reads change nothing; and the engine refuses, changing nothing, a jump and a
// cancel's undo that name a state its history has moved on from, and the document's reads and the
// controllers' edits of a layer by an id no layer has any more. Nothing in this file asks which
// platform it runs on, so it is, with `engine_test.dart` and `state_jobs_test.dart`, the test of
// every platform the package starts an engine on.
//
// What the comparison can and cannot tell is said once, in `every_slice.dart`.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show Size;

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/core_transport.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:effects_dart/src/engine_platforms.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/round_line.dart';
import 'package:effects_dart/src/state/reply_value.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'engine_questions.dart';
import 'every_slice.dart';
import 'generated/recorded_reads.dart';
import 'refusal_kind.dart';
import 'reply_shapes.dart';
import 'support.dart';

/// The depth the tree of the scene's edited layer is read at, which reaches inside its mask and
/// its effect.
const int deepTree = 3;

/// The depth of the tree of the layer of the other composition.
const int shallowTree = 2;

/// The ids of what the recorded scene made, read back from the engine by name.
final class Scene {
  const Scene({
    required this.alpha,
    required this.beta,
    required this.front,
    required this.betaFill,
  });

  /// The composition that is active.
  final int alpha;

  /// The other composition, nested in [alpha] at another time, so with a playhead of its own.
  final int beta;

  /// The layer of [alpha] that holds a parent, a matte, a mask, an effect and expressions.
  final int front;

  /// The layer of [beta].
  final int betaFill;

  /// What the test holds slices of: both compositions, the edited layer's row, a tree of a layer
  /// of each composition, and four properties.
  Held get held => Held(
    compositions: <int>{alpha, beta},
    rows: <HeldRow>{(comp: alpha, layer: front)},
    trees: <HeldTree>{
      (comp: alpha, layer: front, depth: deepTree),
      (comp: beta, layer: betaFill, depth: shallowTree),
    },
    properties: <HeldProperty>{
      (comp: alpha, layer: front, path: opacity),
      (comp: alpha, layer: front, path: rotation),
      (comp: alpha, layer: front, path: scale),
      (comp: beta, layer: betaFill, path: opacity),
    },
  );

  /// What the engine's project and compositions call the scene's parts, by their names.
  static Future<Scene> read(CraftEngine core) async {
    final EffectsEngine engine = pastTheDoor(core);
    final List<Object?> items = asList(
      asMap(
        await answered(
          engine.project.summary(),
          'the project, asked of the engine',
        ),
      )['items'],
    );
    int item(String name) => asInt(
      asMap(items.singleWhere((Object? i) => asMap(i)['name'] == name))['id'],
    );
    Future<int> layer(int comp, String name) async {
      final List<Object?> layers = asList(
        asMap(
          await answered(
            engine.comp.info(comp: ItemReference.number(comp)),
            'composition $comp, asked of the engine',
          ),
        )['layers'],
      );
      return asInt(
        asMap(
          layers.singleWhere((Object? l) => asMap(l)['name'] == name),
        )['id'],
      );
    }

    final int alpha = item('Alpha');
    final int beta = item('Beta');
    return Scene(
      alpha: alpha,
      beta: beta,
      front: await layer(alpha, 'Front'),
      betaFill: await layer(beta, 'Beta fill'),
    );
  }
}

/// The reply of the command [id], asked of the core's engine: past the document's door, so that
/// asking is followed by no round.
Future<Object?> command(
  CraftEngine core,
  String id, [
  Map<String, Object?> params = const <String, Object?>{},
]) => answered(
  core.request(EngineMethods.exec, RunStep(id, params: params).toJson()),
  'command $id, asked of the engine',
);

/// The engine's history as the test reads its listing, [reply], an answer of
/// `edit.history.list`: the id of each state in its order, the one the document is in, and the one
/// that was made from, `null` for the first.
({List<String> ids, String current, String? previous}) historyOf(
  Object? reply,
) {
  final Map<String, Object?> listing = asMap(reply);
  final List<Object?> states = asList(listing['states']);
  final List<String> ids = <String>[
    for (final Object? state in states) asMap(state)['id']! as String,
  ];
  final Map<String, Object?> current = asMap(states[asInt(listing['current'])]);
  final Object? parent = current['parent'];
  return (
    ids: ids,
    current: current['id']! as String,
    previous: parent == null ? null : ids[asInt(parent)],
  );
}

/// The engine's transport, which hands on everything as it is but the first undo it is sent:
/// before that it makes [_another] past the document, as another holder of the engine whose call
/// lands between a read of the history and the undo does.
final class _MovesBeforeUndo implements EngineTransport {
  _MovesBeforeUndo(this._core, this._another) : _engine = CoreTransport(_core);

  final CraftEngine _core;
  final CoreTransport _engine;
  final RunStep _another;
  bool _moved = false;

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    if (!_moved &&
        method == EngineMethods.exec &&
        params[ExecMethodKeys.command] == EngineCommandIds.editUndo) {
      _moved = true;
      await command(_core, _another.command, _another.params);
    }
    return _engine.request(method, params);
  }

  @override
  Future<String?> mcp(String line) => _engine.mcp(line);

  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) => _engine.mcpJson(message, thenParse: thenParse);

  @override
  Future<EngineJob> startJob(String method, Map<String, Object?> params) =>
      _engine.startJob(method, params);

  @override
  Future<FrameData> frame(Map<String, Object?> params, FrameLayout layout) =>
      _engine.frame(params, layout);

  @override
  Future<ui.Image> frameImage(Map<String, Object?> params) =>
      _engine.frameImage(params);

  @override
  Future<Recovery> recovery() => _engine.recovery();

  @override
  Future<void> shutDown() => _engine.shutDown();
}

/// Sends the recorded scene's lines to [engine], through the document's door as an app's calls go,
/// and fails on a line the engine refuses.
Future<void> makeScene(EffectsEngine engine) async {
  for (final String line in const LineSplitter().convert(sceneStepsText)) {
    final Object? reply = jsonDecode(
      (await answered(engine.mcp(line), 'the mcp line reply'))!,
    );
    if (reply case {'result': {'isError': true}} || {'error': Object()}) {
      fail('the engine refused a line of the scene: $line\n$reply');
    }
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  boundedTest('every slice of a document equals what the engine answers when it is '
      'asked another way, after an edit, an undo, a redo, a save and a '
      'reopen, and every field the state layer reads is in the engine\'s '
      'replies, as the recordings hold it', () async {
    final Directory scratch = Directory.systemTemp.createTempSync('st4-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final String container = '${scratch.path}/container';
    final EffectsDocument document = await made(
      EffectsDocument.start(folders: foldersIn(container)),
      'the started document',
      end: (held) => held.dispose(),
    );
    final EffectsEngine engine = document.engine;
    final CraftEngine core = (await answered(
      CraftEngine.running(noun: effectsNoun),
      'the running engines',
    )).single;

    await makeScene(engine);
    // A background task that ends, so that the jobs list a finished one.
    await answered(
      engine.file.import_(
        paths: <String>['$container/missing.png'],
        background: true,
      ),
      'the imported file',
    );
    await eventually(() async {
      expect(
        asList(
          asMap(await command(core, EngineCommandIds.jobsList))['finished'],
        ),
        isNotEmpty,
      );
    });

    final Scene scene = await Scene.read(core);
    final Map<String, Map<String, ReadField>> recorded = parseReadFields(
      recordedReadsText,
    );
    final Map<String, Set<String>> seen = <String, Set<String>>{};

    // Every field a read reads is in a reply of the engine, as the recordings hold it, and each
    // read's own parser reads the reply: a field the engine renamed is refused by its name.
    Future<void> everyReplyIsAsRecorded(String moment) async {
      for (final DocumentRead<Object> read in <DocumentRead<Object>>[
        ...everyRead(
          comp: scene.alpha,
          layer: scene.front,
          depth: deepTree,
          properties: <String>[opacity, rotation, scale],
        ),
        ...everyRead(
          comp: scene.beta,
          layer: scene.betaFill,
          depth: shallowTree,
          properties: <String>[opacity],
        ),
      ]) {
        final String name = readName(read);
        final Object? reply = await askTool(
          core.mcp,
          read.tool,
          read.arguments,
        );
        final ReplyValue value = ReplyValue(read.tool, reply);
        expect(
          () => read.parse(value),
          returnsNormally,
          reason: '$moment: $name',
        );
        final Map<String, Set<String>> shape = shapeOf(reply);
        seen.putIfAbsent(name, () => <String>{}).addAll(shape.keys);
        expect(
          shapeDifferences(shape, recorded[name]!),
          isEmpty,
          reason:
              '$moment: the engine\'s reply to $name differs from the recordings',
        );
      }
    }

    Future<void> slicesEqualTheEngine(Slices slices, String moment) async {
      final EngineAnswers answers = await agreeing(slices, core, moment);
      // The comparison ties the project's time to whichever composition is active, so the
      // scene's own checkpoint, Alpha active at 3 s, is held here, on the answers the slices were
      // just found to equal.
      expect(
        answers.state['active_comp'],
        scene.alpha,
        reason: '$moment: the active composition is Alpha',
      );
      expect(
        slices.document.playhead.value!.times[scene.alpha],
        ticksInThreeSeconds,
        reason: '$moment: the tick: ticks of 3 s',
      );
      await everyReplyIsAsRecorded(moment);
    }

    // The engine replaces the project when it opens a file, and the round that finds the new
    // identity closes every slice that holds an id: the slices of what follows are asked for once
    // that round has closed the ones before.
    Future<Slices> slicesAfterReplacement(Slices before) async {
      await eventually(() async {
        expect(
          <String>[
            for (final HeldSlice held in before.holdingAnId)
              if (!held.slice.isClosed) held.name,
          ],
          isEmpty,
          reason: 'a round found another project and left these open',
        );
      });
      return Slices(document, scene.held);
    }

    // After an edit: the whole scene, every selection and a keyframe, a mask and expressions.
    Slices slices = Slices(document, scene.held);
    await slicesEqualTheEngine(slices, 'after an edit');
    expect(
      slices.document.selection.value!.active.vertices.single.mask,
      asInt(
        _maskUid(
          asMap(
            (await EngineAnswers.ask(core, scene.held)).trees[(
              comp: scene.alpha,
              layer: scene.front,
              depth: deepTree,
            )],
          ),
        ),
      ),
      reason: 'the recipe names the mask by a uid this engine gave another',
    );

    // After an undo of the last step, and after its redo, on the slices already held.
    await answered(document.undo(), 'the undo');
    await slicesEqualTheEngine(slices, 'after an undo');
    await answered(document.redo(), 'the redo');
    await slicesEqualTheEngine(slices, 'after a redo');

    // After a save, which names the document, and after it is opened again.
    final String file = '$container/Alpha.ecproj';
    await answered(engine.file.saveAs(path: file), 'the saved document');
    await answered(document.refresh(), 'the round after the save');
    // A save is the same project under a name, so the engine keeps its identity and no id changed.
    expect(
      <String>[
        for (final HeldSlice held in slices.holdingAnId)
          if (held.slice.isClosed) held.name,
      ],
      isEmpty,
      reason: 'a save closed slices of the project it saved',
    );
    await slicesEqualTheEngine(slices, 'after a save');
    await answered(engine.file.open(path: file), 'the opened document');
    slices = await slicesAfterReplacement(slices);
    await slicesEqualTheEngine(slices, 'after a reopen');

    expect(
      seen.keys.toSet(),
      recorded.keys.toSet(),
      reason: 'a read the recordings hold that no moment above made, or the reverse',
    );
    recorded.forEach((String read, Map<String, ReadField> fields) {
      expect(
        sceneFieldsNotSeen(seen[read]!, fields),
        isEmpty,
        reason:
            '$read: the recording of the scene holds these fields, and no '
            'reply of this engine to the same lines did',
      );
    });
  }, timeout: testLimit);

  boundedTest(
    'the engine tells a replaced project by the identity it answers: opening '
    'the project that is open, in a row, closes every slice that holds an id, '
    'and a save under another name closes none',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('lr13-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final String container = '${scratch.path}/container';
      final EffectsDocument document = await made(
        EffectsDocument.start(folders: foldersIn(container)),
        'the started document',
        end: (held) => held.dispose(),
      );
      final EffectsEngine engine = document.engine;
      Future<int> makeComposition(String what) async => asInt(
        asMap(
          await answered(
            engine.comp.new_(
              name: 'Held',
              width: 640,
              height: 360,
              frameRate: 30,
              duration: 2,
            ),
            what,
          ),
        )['comp'],
      );
      int comp = await makeComposition('the made composition');

      /// The slice of the composition's figures, listened to and read once.
      Future<DocumentSlice<CompositionState>> held() async {
        final DocumentSlice<CompositionState> slice = document
            .composition(comp)
            .settings;
        slice.addListener(() {});
        await answered(document.refresh(), 'the round that reads the slice');
        expect(slice.isClosed, isFalse);
        expect(slice.value, isNotNull);
        return slice;
      }

      DocumentSlice<CompositionState> slice = await held();
      final String file = '$container/Held.ecproj';
      await answered(engine.file.saveAs(path: file), 'the saved project');
      await answered(document.refresh(), 'the round after the save');
      expect(slice.isClosed, isFalse, reason: 'a save keeps the identity');
      await answered(
        engine.file.saveAs(path: '$container/Renamed.ecproj'),
        'the project saved under another name',
      );
      await answered(document.refresh(), 'the round after the second save');
      expect(
        slice.isClosed,
        isFalse,
        reason: 'so does a save under another name',
      );

      // The same file opened again and again: each opening is a new project, whose history, path
      // and compositions are the last one's.
      for (int opening = 1; opening <= 2; opening++) {
        await answered(engine.file.open(path: file), 'the opening $opening');
        await answered(document.refresh(), 'the round after opening $opening');
        expect(slice.isClosed, isTrue, reason: 'opening $opening replaced it');
        slice = await held();
      }
      for (int starting = 1; starting <= 2; starting++) {
        await answered(engine.file.newProject(), 'the new project $starting');
        await answered(
          document.refresh(),
          'the round after new project $starting',
        );
        expect(slice.isClosed, isTrue, reason: 'new project $starting');
        comp = await makeComposition(
          'the composition of new project $starting',
        );
        slice = await held();
      }

      // Two new projects in a row, with nothing made in either: the engine alone tells them
      // apart, by the identity it answers, and not a composition that is gone.
      final CraftEngine core = (await answered(
        CraftEngine.running(noun: effectsNoun),
        'the running engines',
      )).single;
      Future<int> epoch() async => asInt(
        asMap(await askTool(core.mcp, EngineTools.getState))['projectEpoch'],
      );
      final List<int> epochs = <int>[await epoch()];
      for (int starting = 1; starting <= 2; starting++) {
        await answered(engine.file.newProject(), 'the empty project $starting');
        epochs.add(await epoch());
      }
      expect(epochs.toSet(), hasLength(3), reason: 'epochs $epochs');
      await answered(
        engine.file.saveAs(path: '$container/Empty.ecproj'),
        'a save',
      );
      expect(await epoch(), epochs.last, reason: 'a save keeps the identity');
    },
    timeout: testLimit,
  );

  boundedTest(
    'the bridge\'s own reads, props, get, frame, timings, commands and '
    'recovery, a preview shown, resized, refused, played and disposed of as it '
    'draws, and the end of one, each leave the history and the editor\'s state '
    'as they were',
    () async {
      final Directory scratch = Directory.systemTemp.createTempSync('st4-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final EffectsDocument document = await made(
        EffectsDocument.start(folders: foldersIn('${scratch.path}/container')),
        'the started document',
        end: (held) => held.dispose(),
      );
      final EffectsEngine engine = document.engine;
      final ItemReference previewed = await makeSolidComposition(
        engine,
        2,
        name: 'Previewed',
        width: 1080,
        height: 1920,
      );
      final int comp = asInt(
        asMap(
          await answered(
            engine.comp.new_(
              name: 'Read',
              width: 640,
              height: 360,
              frameRate: 30,
              duration: 2,
            ),
            'the made composition',
          ),
        )['comp'],
      );
      final int layer = asInt(
        asMap(
          await answered(
            engine.layer.newSolid(name: 'Fill'),
            'the added solid layer',
          ),
        )['layer'],
      );
      await answered(
        engine.set(
          path: opacity,
          layer: ItemReference.number(layer),
          value: 50,
        ),
        'the value set',
      );
      await answered(engine.time.set_(time: 1), 'the time set');
      // A slice is read while it is listened to: what a play takes of the composition is the document's.
      final DocumentSlice<CompositionState> figures = document
          .composition(previewed.toJson() as int)
          .settings;
      void listener() {}
      figures.addListener(listener);
      addTearDown(() => figures.removeListener(listener));
      await answered(document.refresh(), 'the refreshed document');

      // The core's own engine, the one the document started: the reads below that the effects
      // engine has no call for are the core's.
      final CraftEngine core = (await answered(
        CraftEngine.running(noun: effectsNoun),
        'the running engines',
      )).single;

      PreviewController? preview;
      final disposePreview = endsOnce(
        (PreviewController late) => late.dispose(),
      );
      addTearDown(() async {
        if (preview case final controller?) {
          await answered(controller.dispose(), 'the preview, left to close');
        }
      });
      await expectReadsChangeNothing(
        reads: <String, Future<void> Function()>{
          'props': () async {
            final Map<String, Object?> tree = await answered(
              engine.props(
                layer: ItemReference.number(layer),
                comp: ItemReference.number(comp),
              ),
              'the layer tree',
            );
            expect(tree['properties'], isA<Map<String, Object?>>());
          },
          'get': () async {
            final Map<String, Object?> property = await answered(
              engine.get(
                path: opacity,
                layer: ItemReference.number(layer),
                comp: ItemReference.number(comp),
              ),
              'the property read',
            );
            expect(property['value'], 50);
          },
          'timings': () async {
            expect(
              await answered(
                engine.timings(comp: ItemReference.number(comp), runs: 1),
                'the timings',
              ),
              isNotEmpty,
            );
          },
          'commands': () async {
            expect(
              await answered(
                core.request(EngineMethods.commands, <String, Object?>{}),
                'the command list',
              ),
              isNotEmpty,
            );
          },
          'frame': () async {
            final FrameData frame = await answered(
              core.frameBytes(<String, Object?>{'comp': comp, 'maxSide': 64}),
              'the rendered frame',
            );
            expect(frame.width, greaterThan(0));
            expect(frame.height, greaterThan(0));
            expect(frame.bytes, isNotEmpty);
          },
          // Every preview below is at a time that is not a playhead, and all but one of a composition that is not the
          // active one: a preview that opened what it draws, or moved a playhead to it, would show in the state.
          'preview': () async {
            preview = await made<PreviewController>(
              engine.startPreview(pixelSize: const Size(64, 36)),
              'the started preview',
              end: disposePreview,
            );
            final PreviewShown? shown = await answered(
              preview!.showComp(comp: previewed, seconds: 0.5),
              'the frame shown of the previewed composition',
            );
            expect(shown?.seconds, 0.5);
          },
          'a preview of the active composition': () async {
            expect(
              (await answered(
                preview!.showComp(seconds: 0.5),
                'the frame shown of the active composition',
              ))?.seconds,
              0.5,
            );
          },
          'a preview resized': () async {
            await answered(
              preview!.setPixelSize(const Size(128, 72)),
              'the resized preview',
            );
            expect(
              (await answered(
                preview!.showComp(comp: previewed, seconds: 0.5),
                'the frame shown at the new size',
              ))?.seconds,
              0.5,
            );
            expect(preview!.handle.pixelSize.value, const Size(128, 72));
          },
          'a preview that fails': () async {
            await expectLater(
              answered(
                preview!.showComp(
                  comp: const ItemReference.number(9999),
                  seconds: 0.5,
                ),
                'a preview of no composition',
              ),
              throwsA(isA<NotFoundException>()),
            );
          },
          'a preview played and stopped': () async {
            final Future<void> told = nextChangeOf(
              preview!.handle.shown,
              what: 'the preview\'s shown frame, told next',
            );
            // Joined at once: a shown frame that fails to arrive while the
            // play is under way fails this await, not the zone beside it.
            await Future.wait(<Future<Object?>>[
              told.then((_) => null),
              answered(
                preview!.playComp(
                  figures.value!,
                  comp: previewed,
                  from: 0.5,
                  loop: true,
                ),
                'the play started',
              ).then((_) => null),
            ]);
            expect(
              await answered(preview!.stop(), 'the stopped preview'),
              isNotNull,
            );
          },
          'a preview disposed in the middle of a draw': () async {
            final dispose = endsOnce(
              (PreviewController late) => late.dispose(),
            );
            final PreviewController drawing = await made(
              engine.startPreview(pixelSize: const Size(1080, 1920)),
              'the started preview',
              end: dispose,
            );
            // The draw is asked first and the dispose while it draws, both joined as they are
            // made: a failure of either reaches this await.
            final List<Object?> shownAndEnded = await Future.wait(
              <Future<Object?>>[
                answered(
                  drawing.showComp(comp: previewed, seconds: 0.5),
                  'the preview, shown while it is ended',
                ),
                answered(
                  dispose(drawing),
                  'the deallocation of the preview disposed mid-draw',
                ),
              ],
            );
            expect(shownAndEnded.first, isNull);
          },
          'endPreview': () async {
            await answered(
              disposePreview(preview!),
              'the deallocation of the preview',
            );
            expect(preview!.handle.status.value.state, PreviewState.disposed);
          },
          'recovery': () async {
            expect(
              await answered(engine.recovery(), 'the recovery'),
              isA<Recovery>(),
            );
          },
        },
        history: () => askTool(core.mcp, EngineTools.history),
        state: () => askTool(core.mcp, EngineTools.getState),
      );
    },
    timeout: testLimit,
  );

  /// A started document, which ends its engine as the test ends, the core's own engine, the one
  /// the document started, and the made composition's id with its one layer's.
  Future<({EffectsDocument document, CraftEngine core, int comp, int layer})>
  started() async {
    final Directory scratch = Directory.systemTemp.createTempSync('moved-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final EffectsDocument document = await made(
      EffectsDocument.start(folders: foldersIn('${scratch.path}/container')),
      'the started document',
      end: (held) => held.dispose(),
    );
    final CraftEngine core = (await answered(
      CraftEngine.running(noun: effectsNoun),
      'the running engines',
    )).single;
    final int comp = asInt(
      asMap(
        await command(core, EngineCommandIds.compNew, <String, Object?>{
          CompNewKeys.name: 'Moved',
          CompNewKeys.width: 640,
          CompNewKeys.height: 360,
          CompNewKeys.frameRate: 30,
          CompNewKeys.duration: 4,
        }),
      )['comp'],
    );
    final int layer = asInt(
      asMap(
        await command(core, EngineCommandIds.layerNewSolid, <String, Object?>{
          LayerNewSolidKeys.name: 'Fill',
        }),
      )['layer'],
    );
    return (document: document, core: core, comp: comp, layer: layer);
  }

  group('the engine refuses, changing nothing, a call that names a state its '
      'history has moved on from', () {
    /// An edit made past the document, which no round of it reads.
    const RunStep another = RunStep(
      EngineCommandIds.layerNewSolid,
      params: <String, Object?>{LayerNewSolidKeys.name: 'Past the document'},
    );

    boundedTest('a jump to a step of the history slice\'s value, after an edit '
        'no round read', () async {
      final (:document, :core, comp: _, layer: _) = await started();
      final DocumentSlice<HistoryState> history = document.history;
      void listener() {}
      history.addListener(listener);
      addTearDown(() => history.removeListener(listener));
      await answered(document.refresh(), 'the refreshed document');
      final HistoryState shown = history.value!;
      final ({List<String> ids, String current, String? previous}) read =
          historyOf(await command(core, EngineCommandIds.editHistoryList));
      expect(read.ids, hasLength(shown.steps.length));

      await command(core, another.command, another.params);
      final Object? moved = await command(
        core,
        EngineCommandIds.editHistoryList,
      );
      expect(history.value, same(shown), reason: 'no round read the edit');

      final CommandFailedException refusal =
          await refusalOf<CommandFailedException>(
            document.goTo(shown.steps.first),
            'the jump to the first state',
          );
      expect(refusal.command, EngineCommandIds.editHistoryGoto);
      // The engine's own words for a jump to that state that expects the one the value shows.
      expect(
        refusal.message,
        (await refusalOf<CommandFailedException>(
          command(core, EngineCommandIds.editHistoryGoto, <String, Object?>{
            EditHistoryGotoKeys.id: read.ids.first,
            EditHistoryGotoKeys.expect: read.current,
          }),
          'the same jump, asked of the engine',
        )).message,
      );
      expect(
        await command(core, EngineCommandIds.editHistoryList),
        moved,
        reason: 'the refused jump changed nothing',
      );
    }, timeout: testLimit);

    boundedTestWidgets('a cancel\'s undo of a drag\'s step, after an edit '
        'that reached the engine between the cancel\'s read of the history '
        'and its undo', (WidgetTester tester) async {
      final (document: _, :core, :comp, :layer) = await started();
      final EffectsDocument moving = EffectsDocument(
        _MovesBeforeUndo(core, another),
      );
      addTearDown(
        () => answered(moving.dispose(), 'the document over the hook, ended'),
      );
      final TimelineController timeline = TimelineController(moving);
      addTearDown(timeline.dispose);
      final DocumentGesture<double> drag = timeline.beginMove(
        composition: comp,
        layers: <int>[layer],
        frameRate: 30,
      )..update(1);
      await pumpUntil(
        tester,
        () => drag.answered == 1,
        'the drag\'s call, answered',
      );
      final ({List<String> ids, String current, String? previous}) dragged =
          historyOf(await command(core, EngineCommandIds.editHistoryList));

      final CommandFailedException refusal =
          await refusalOf<CommandFailedException>(
            drag.cancel(),
            'the cancel of the drag',
          );
      expect(refusal.command, EngineCommandIds.editUndo);
      expect(drag.error.value, same(refusal));
      // The engine's own words for the undo that expects the state the drag's step made.
      expect(
        refusal.message,
        (await refusalOf<CommandFailedException>(
          command(core, EngineCommandIds.editUndo, <String, Object?>{
            EditUndoKeys.expect: dragged.current,
          }),
          'the same undo, asked of the engine',
        )).message,
      );
      // The drag's step stands, and the edit made past the document on it: nothing was undone.
      final ({List<String> ids, String current, String? previous}) after =
          historyOf(await command(core, EngineCommandIds.editHistoryList));
      expect(after.previous, dragged.current);
      expect(after.ids, hasLength(dragged.ids.length + 1));
    }, timeout: testLimit);
  });

  boundedTest('the document\'s reads and the controllers\' edits of a layer '
      'that is gone, by its id, are each the engine\'s refusal in its own '
      'words, though the id is the place of a layer that stands, and change '
      'nothing', () async {
    final (:document, :core, :comp, layer: gone) = await started();
    // Layers above the first, until one stands at the place its id would be read as.
    expect(gone, lessThan(32), reason: 'a fresh project gives small ids');
    final List<int> standing = <int>[
      for (int made = 0; made < gone; made++)
        asInt(
          asMap(
            await command(
              core,
              EngineCommandIds.layerNewSolid,
              <String, Object?>{LayerNewSolidKeys.name: 'Stands $made'},
            ),
          )['layer'],
        ),
    ];
    await command(core, EngineCommandIds.editClear, <String, Object?>{
      EditClearKeys.layers: <ItemReference>[ItemReference.id(gone)],
    });
    Future<Object?> composition() =>
        askTool(core.mcp, EngineTools.getComp, ReadComposition(comp).arguments);
    final List<Map<String, Object?>> rows = <Map<String, Object?>>[
      for (final Object? row in asList(asMap(await composition())['layers']))
        asMap(row),
    ];
    expect(
      rows.map((Map<String, Object?> row) => row['id']),
      unorderedEquals(standing),
    );
    // So the id written as a number, which the engine reads as a place where no layer has the
    // id, names another layer, and this test cannot pass by finding none.
    final Object? atItsPlace = rows.singleWhere(
      (Map<String, Object?> row) => row['index'] == gone,
    )['id'];
    expect(
      asMap(
        await askTool(core.mcp, EngineTools.getLayer, <String, Object?>{
          'comp': comp,
          'layer': gone,
          'depth': 0,
        }),
      )['id'],
      atItsPlace,
      reason: 'the engine reads the number as a place',
    );

    // What the engine holds, asked past the document, which every refusal below must leave.
    Future<Object?> held() async => <String, Object?>{
      'comp': await composition(),
      'history': await askTool(core.mcp, EngineTools.history),
      for (final int layer in standing)
        '$layer': await askTool(
          core.mcp,
          EngineTools.getLayer,
          ReadLayerProperties(comp, layer, deepTree).arguments,
        ),
    };
    final Object? before = await held();

    // The document's own reads of the layer, as a round's line sends and reads them.
    for (final DocumentRead<Object> read in <DocumentRead<Object>>[
      ReadLayerProperties(comp, gone, deepTree),
      ReadProperty(comp, gone, opacity),
    ]) {
      final List<ToolCall> line = <ToolCall>[read.call];
      final Object? outcomes = await answered(
        core.mcpJson(
          roundMessage(line),
          thenParse: roundParser(<RoundRead>[RoundRead(read)]),
        ),
        'the round\'s read ${read.tool}',
      );
      // The engine's words, asked past the round's reader.
      final Object? asked = jsonDecode(
        (await answered(
          core.mcp(jsonEncode(roundMessage(line).single)),
          'the same read, asked of the engine',
        ))!,
      );
      final String words = switch (asked) {
        {
          'result': {
            'isError': true,
            'content': [{'text': final String text}, ...],
          },
        } =>
          text,
        _ => fail('the engine did not refuse ${read.tool}: $asked'),
      };
      expect(words, contains(jsonEncode(ItemReference.id(gone))));
      expect(outcomes, <Matcher>[
        isA<ReadFailed>()
            .having((ReadFailed failed) => failed.gone, 'gone', isTrue)
            .having(
              (ReadFailed failed) => failed.failure,
              'failure',
              isA<CommandFailedException>()
                  .having(
                    (CommandFailedException e) => e.command,
                    'command',
                    read.tool,
                  )
                  .having(
                    (CommandFailedException e) => e.detail,
                    'detail',
                    words,
                  ),
            ),
      ]);
    }

    // The controllers' edits of the layer, each refused as the same command asked of the engine.
    final InspectorController inspector = InspectorController(document);
    addTearDown(inspector.dispose);
    final TimelineController timeline = TimelineController(document);
    addTearDown(timeline.dispose);
    final CraftException valueRefused = await refusalOf<CraftException>(
      inspector.setValue(
        composition: comp,
        layer: gone,
        path: opacity,
        value: 50,
      ),
      'a value set',
    );
    final CraftException moveRefused = await refusalOf<CraftException>(
      timeline.move(composition: comp, layers: <int>[gone], by: 1),
      'a move',
    );
    for (final (
          String what,
          CraftException refusal,
          String id,
          Map<String, Object?> params,
        )
        in <(String, CraftException, String, Map<String, Object?>)>[
          (
            'a value set',
            valueRefused,
            EngineCommandIds.propSet,
            <String, Object?>{
              PropSetKeys.layer: ItemReference.id(gone),
              PropSetKeys.path: opacity,
              PropSetKeys.value: 50,
              EffectsEngine.compositionKey: comp,
            },
          ),
          (
            'a move',
            moveRefused,
            EngineCommandIds.layerTiming,
            <String, Object?>{
              LayerTimingKeys.layers: <ItemReference>[ItemReference.id(gone)],
              LayerTimingKeys.delta: 1,
              LayerTimingKeys.comp: comp,
            },
          ),
        ]) {
      expect(refusal.message, contains(jsonEncode(ItemReference.id(gone))));
      expect(
        asRefusal(refusal).toJson(),
        asRefusal(
          await refusalOf<CraftException>(
            command(core, id, params),
            'the same $id, asked of the engine',
          ),
        ).toJson(),
        reason: what,
      );
    }
    expect(await held(), before, reason: 'nothing changed');
  }, timeout: testLimit);
}

/// The uid of the mask in the property tree of [answer]: the one group the engine marks as a mask.
Object? _maskUid(Map<String, Object?> answer) {
  Object? found(Map<String, Object?> node) {
    if (node['mask'] != null) {
      return node['uid'];
    }
    for (final Object? child
        in (node['children'] as List<Object?>?) ?? const <Object?>[]) {
      final Object? uid = found(asMap(child));
      if (uid != null) {
        return uid;
      }
    }
    return null;
  }

  return found(asMap(answer['properties']));
}
