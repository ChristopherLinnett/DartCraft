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

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/core_transport.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:effects_dart/src/engine_platforms.dart';
import 'package:effects_dart/src/generated/read_replies.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_parsers.dart';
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
    final ProjectAnswer project = await askRead(core.mcp, const ReadProject());
    int composition(String name) => project.compositions.compositions
        .singleWhere((CompositionSummary each) => each.name == name)
        .id;
    Future<int> layer(int comp, String name) async => (await askRead(
      core.mcp,
      ReadComposition(comp),
    )).layers.layers.singleWhere((LayerState each) => each.name == name).id;

    final int alpha = composition('Alpha');
    final int beta = composition('Beta');
    return Scene(
      alpha: alpha,
      beta: beta,
      front: await layer(alpha, 'Front'),
      betaFill: await layer(beta, 'Beta fill'),
    );
  }
}

/// Adds a layer to the active composition of the core's engine, past the document's door: an edit
/// no round of a document reads.
Future<void> editPastTheDocument(CraftEngine core) => answered(
  pastTheDoor(core).layer.newSolid(name: 'Past the document'),
  'the edit made past the document',
);

/// The engine's transport, which hands on everything as it is but the first undo it is sent:
/// before that it makes an edit past the document, as another holder of the engine whose call
/// lands between a read of the history and the undo does.
final class _MovesBeforeUndo implements EngineTransport {
  _MovesBeforeUndo(this._core) : _engine = CoreTransport(_core);

  final CraftEngine _core;
  final CoreTransport _engine;
  bool _moved = false;

  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    if (!_moved &&
        method == EngineMethods.exec &&
        params[ExecMethodKeys.command] == EngineCommandIds.editUndo) {
      _moved = true;
      await editPastTheDocument(_core);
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
  Future<EngineJob> startJob(
    String method,
    Map<String, Object?> params, {
    bool systemHeld = false,
  }) => _engine.startJob(method, params, systemHeld: systemHeld);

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

/// The id of the one layer of the composition [comp], asked of the core's engine.
Future<int> onlyLayerOf(CraftEngine core, int comp) async =>
    (await askRead(core.mcp, ReadComposition(comp))).layers.layers.single.id;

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
      expect((await askRead(core.mcp, const ReadJobs())).finished, isNotEmpty);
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
      await agreeing(slices, core, moment);
      // The comparison ties the project's time to whichever composition is active, so the
      // scene's own checkpoint, Alpha active at 3 s, is held here, on the slices just found to
      // equal the engine's answers.
      expect(
        slices.document.activeComposition.value!.active,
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
    // The tree is the slice's, which was just found to equal the engine's, its uids among it.
    final HeldTree front = (
      comp: scene.alpha,
      layer: scene.front,
      depth: deepTree,
    );
    expect(
      slices.document.selection.value!.active.vertices.single.mask,
      nodesUnder(slices.trees[front]!.value!.root)
          .singleWhere((PropertyNode node) => node.mask != null)
          .uid,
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
      Future<int> madeAnew() async =>
          (await makeComposition(engine, 2, name: 'Held')).toJson() as int;
      int comp = await madeAnew();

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
        comp = await madeAnew();
        slice = await held();
      }

      // Two new projects in a row, with nothing made in either: the engine alone tells them
      // apart, by the identity it answers, and not a composition that is gone.
      final CraftEngine core = (await answered(
        CraftEngine.running(noun: effectsNoun),
        'the running engines',
      )).single;
      Future<int> epoch() async =>
          (await askRead(core.mcp, const ReadState())).projectEpoch;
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
      final ItemReference read = await makeSolidComposition(
        engine,
        2,
        name: 'Read',
      );
      final int comp = read.toJson() as int;
      // The core's own engine, the one the document started, and the same engine past the
      // document's door, for the reads that are none of the document's.
      final CraftEngine core = (await answered(
        CraftEngine.running(noun: effectsNoun),
        'the running engines',
      )).single;
      final EffectsEngine past = pastTheDoor(core);
      final int layer = await onlyLayerOf(core, comp);
      await answered(
        engine.set(path: opacity, layer: ItemReference.id(layer), value: 50),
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
          EngineMethods.props: () async {
            final Map<String, Object?> tree = await answered(
              past.props(layer: ItemReference.id(layer), comp: read),
              'the layer tree',
            );
            expect(
              readLayerProperties(
                GetLayerReply(ReplyValue(EngineMethods.props, tree)),
              ).root.children,
              isNotEmpty,
            );
          },
          EngineMethods.get_: () async {
            final Map<String, Object?> property = await answered(
              past.get(
                path: opacity,
                layer: ItemReference.id(layer),
                comp: read,
              ),
              'the property read',
            );
            expect(
              readProperty(
                GetPropertyReply(ReplyValue(EngineMethods.get_, property)),
              ).value,
              50,
            );
          },
          EngineMethods.timings: () async {
            expect(
              await answered(past.timings(comp: read, runs: 1), 'the timings'),
              isNotEmpty,
            );
          },
          EngineMethods.commands: () async {
            expect(
              await answered(
                past.request(EngineMethods.commands),
                'the command list',
              ),
              isNotEmpty,
            );
          },
          'a frame': () async {
            final FrameData frame = await answered(
              past.frameBytes(comp: read, maxSide: 64),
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

  /// A document at rest over an engine of its own ([documentAtRest]), the core's own engine, the
  /// same engine past the document's door, and the made composition's id with its one layer's.
  Future<
    ({
      EffectsDocument document,
      CraftEngine core,
      EffectsEngine past,
      int comp,
      int layer,
    })
  >
  started() async {
    final Directory scratch = Directory.systemTemp.createTempSync('moved-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final (:EffectsDocument document, :CraftEngine core) = await documentAtRest(
      foldersIn('${scratch.path}/container'),
    );
    final EffectsEngine past = pastTheDoor(core);
    final int comp =
        (await makeSolidComposition(past, 4, name: 'Moved')).toJson() as int;
    return (
      document: document,
      core: core,
      past: past,
      comp: comp,
      layer: await onlyLayerOf(core, comp),
    );
  }

  group('the engine refuses, changing nothing, a call that names a state its '
      'history has moved on from', () {
    boundedTest('a jump to a step of the history slice\'s value, after an edit '
        'no round read', () async {
      final (:document, :core, :past, comp: _, layer: _) = await started();
      final DocumentSlice<HistoryState> history = document.history;
      void listener() {}
      history.addListener(listener);
      addTearDown(() => history.removeListener(listener));
      await answered(document.refresh(), 'the refreshed document');
      final HistoryState shown = history.value!;
      final HistoryAnswer read = await askRead(core.mcp, const ReadHistory());
      expect(read.state, shown);

      await editPastTheDocument(core);
      Future<Object?> listing() => askTool(core.mcp, EngineTools.history);
      final Object? moved = await listing();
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
          past.edit.history.goto(id: read.ids.first, expect: read.current),
          'the same jump, asked of the engine',
        )).message,
      );
      expect(
        await listing(),
        moved,
        reason: 'the refused jump changed nothing',
      );
    }, timeout: testLimit);

    boundedTestWidgets('a cancel\'s undo of a drag\'s step, after an edit '
        'that reached the engine between the cancel\'s read of the history '
        'and its undo', (WidgetTester tester) async {
      final (document: _, :core, :past, :comp, :layer) = await started();
      final EffectsDocument moving = EffectsDocument(_MovesBeforeUndo(core));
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
      final HistoryAnswer dragged = await askRead(
        core.mcp,
        const ReadHistory(),
      );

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
          past.edit.undo(expect: dragged.current),
          'the same undo, asked of the engine',
        )).message,
      );
      // The drag's step stands, and the edit made past the document on it: nothing was undone.
      final HistoryAnswer after = await askRead(core.mcp, const ReadHistory());
      expect(after.previous, dragged.current);
      expect(after.ids, hasLength(dragged.ids.length + 1));
    }, timeout: testLimit);
  });

  boundedTest('the document\'s reads and the controllers\' edits of a layer '
      'that is gone, by its id, are each the engine\'s refusal in its own '
      'words, though the id is the place of a layer that stands, and change '
      'nothing', () async {
    final (:document, :core, :past, :comp, layer: gone) = await started();
    // Layers above the first, until one stands at the place its id would be read as.
    expect(gone, lessThan(32), reason: 'a fresh project gives small ids');
    for (int made = 0; made < gone; made++) {
      await answered(
        past.layer.newSolid(name: 'Stands $made'),
        'the solid layer that stands, $made',
      );
    }
    await answered(
      past.edit.clear(layers: <ItemReference>[ItemReference.id(gone)]),
      'the layer cleared',
    );
    final List<LayerState> standing = (await askRead(
      core.mcp,
      ReadComposition(comp),
    )).layers.layers;
    expect(standing, hasLength(gone));
    expect(standing.map((LayerState layer) => layer.id), isNot(contains(gone)));
    // So the id written as a number, which the engine reads as a place where no layer has the
    // id, names another layer, and this test cannot pass by finding none.
    final int atItsPlace = standing
        .singleWhere((LayerState layer) => layer.index == gone)
        .id;
    Future<Object?> named(ItemReference layer) => answered(
      past.props(layer: layer, comp: ItemReference.number(comp), depth: 0),
      'the layer $layer names',
    );
    expect(
      await named(ItemReference.number(gone)),
      await named(ItemReference.id(atItsPlace)),
      reason: 'the engine reads the number as a place',
    );

    // What the engine holds, asked past the document, which every refusal below must leave.
    Future<List<Object?>> held() async => <Object?>[
      for (final DocumentRead<Object> read in <DocumentRead<Object>>[
        ReadComposition(comp),
        const ReadHistory(),
        for (final LayerState layer in standing)
          ReadLayerProperties(comp, layer.id, deepTree),
      ])
        await askTool(core.mcp, read.tool, read.arguments),
    ];
    final List<Object?> before = await held();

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
      final String words = await wordsRefusing(
        core.mcp,
        read.tool,
        read.arguments,
      );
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
                    'the call refused',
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
    void sameRefusal(String what, CraftException edit, CraftException asked) {
      expect(edit.message, contains(jsonEncode(ItemReference.id(gone))));
      expect(asRefusal(edit).toJson(), asRefusal(asked).toJson(), reason: what);
    }

    sameRefusal(
      'a value set',
      await refusalOf<CraftException>(
        inspector.setValue(
          composition: comp,
          layer: gone,
          path: opacity,
          value: 50,
        ),
        'a value set',
      ),
      await refusalOf<CraftException>(
        past.prop.set_(
          layer: ItemReference.id(gone),
          path: opacity,
          value: 50,
          comp: ItemReference.number(comp),
        ),
        'the same value set, asked of the engine',
      ),
    );
    sameRefusal(
      'a move',
      await refusalOf<CraftException>(
        timeline.move(composition: comp, layers: <int>[gone], by: 1),
        'a move',
      ),
      await refusalOf<CraftException>(
        past.layer.timing(
          layers: <ItemReference>[ItemReference.id(gone)],
          delta: 1,
          comp: ItemReference.number(comp),
        ),
        'the same move, asked of the engine',
      ),
    );
    expect(await held(), before, reason: 'nothing changed');
  }, timeout: testLimit);
}

/// [node] and everything under it, in the tree's order.
Iterable<PropertyNode> nodesUnder(PropertyNode node) => <PropertyNode>[
  node,
  for (final PropertyNode child in node.children ?? const <PropertyNode>[])
    ...nodesUnder(child),
];
