// The comparison of every slice with the engine (`every_slice.dart`) held to its own rules, on a
// real engine: each thing a test holds is told apart by all of what names it, so two depths of one
// layer's tree are two; a held property is asked for itself, whichever trees are held; and a tree
// or a property is known by the uid of the answer its slice was first found to agree with, so a
// path that comes to name another property is gone, and one that did so before its slice was
// first read is not. Nothing in this file asks which platform it runs on.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'every_slice.dart';
import 'support.dart';

/// The path of the first blur's blurriness, which names the second blur's once the first is
/// removed.
const String blurriness = 'effects/#1/blurriness';

/// The effect [started] applies twice, by its name, which the engine gives the first of the two it
/// makes.
const ItemReference gaussianBlur = ItemReference.name('Gaussian Blur');

/// The name the engine gives the second blur [started] applies.
const ItemReference secondBlur = ItemReference.name('Gaussian Blur 2');

/// A started document, which ends its engine as the test ends, the core's own engine, the one the
/// document started, and a made composition's id with that of its one layer, which holds two
/// blurs.
Future<({EffectsDocument document, CraftEngine core, int comp, int layer})>
started() async {
  final Directory scratch = Directory.systemTemp.createTempSync('slices-');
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
  final EffectsEngine engine = document.engine;
  final int comp = asInt(
    asMap(
      await answered(
        engine.comp.new_(
          name: 'Held',
          width: 640,
          height: 360,
          frameRate: 30,
          duration: 4,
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
  for (int blur = 1; blur <= 2; blur++) {
    await answered(
      engine.effect.apply(effect: gaussianBlur, layers: <int>[layer]),
      'blur $blur, applied',
    );
  }
  return (document: document, core: core, comp: comp, layer: layer);
}

/// Waits until every slice of [slices] equals what the engine answers of what they hold, naming
/// [moment], and answers those answers.
Future<EngineAnswers> agreeing(
  Slices slices,
  CraftEngine core,
  String moment, {
  Listing? everything,
}) async {
  late EngineAnswers answers;
  await eventually(() async {
    answers = await EngineAnswers.ask(
      core,
      slices.held,
      everything: everything,
    );
    expectEverySliceEquals(slices, answers, moment);
  });
  return answers;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  boundedTest('two depths of one layer\'s tree are two held things: both '
      'close when the layer goes, both are let go of, and both are held '
      'again when it returns', () async {
    final (:document, :core, :comp, :layer) = await started();
    final Held both = Held(
      trees: <HeldTree>{
        (comp: comp, layer: layer, depth: 2),
        (comp: comp, layer: layer, depth: 3),
      },
    );
    final Slices slices = Slices(document, both);
    await agreeing(slices, core, 'both depths held');

    await answered(
      document.engine.edit.clear(layers: <int>[layer]),
      'the layer, deleted',
    );
    final EngineAnswers gone = await agreeing(
      slices,
      core,
      'the layer deleted',
    );
    slices.holdEverything(gone);
    expect(
      slices.trees.keys,
      isEmpty,
      reason: 'a tree of the deleted layer is still held',
    );

    await answered(document.undo(), 'the deletion, undone');
    expect(slices.hold(both), isTrue, reason: 'nothing was held again');
    for (final HeldTree tree in both.trees) {
      expect(
        slices.trees[tree]?.isClosed,
        isFalse,
        reason: 'the tree $tree, asked for again as its layer returned',
      );
    }
    await agreeing(slices, core, 'the layer back');
  }, timeout: testLimit);

  boundedTest('a held property whose path comes to name another property is '
      'gone, and its slice closed, and one the engine no longer holds at all '
      'is gone too', () async {
    final (:document, :core, :comp, :layer) = await started();
    final HeldProperty first = (comp: comp, layer: layer, path: blurriness);
    // A tree of the layer that lists the path is held beside it, so the property is there by
    // either rule of its existence, and only its uid can tell it gone.
    final Slices slices = Slices(
      document,
      Held(
        trees: <HeldTree>{(comp: comp, layer: layer, depth: 3)},
        properties: <HeldProperty>{first},
      ),
    );
    await agreeing(slices, core, 'both blurs');

    await answered(
      document.engine.effect.remove(
        layer: ItemReference.id(layer),
        effect: gaussianBlur,
      ),
      'the first blur, removed',
    );
    final EngineAnswers moved = await agreeing(
      slices,
      core,
      'the first blur removed',
    );
    expect(
      moved.properties[first],
      isNotNull,
      reason: 'the engine holds no property at $blurriness',
    );
    expect(
      slices.isGone(first, moved),
      isTrue,
      reason: '$blurriness names the second blur\'s, of another uid',
    );

    await answered(
      document.engine.effect.remove(
        layer: ItemReference.id(layer),
        effect: secondBlur,
      ),
      'the second blur, removed',
    );
    final EngineAnswers none = await agreeing(slices, core, 'no blur left');
    expect(
      none.properties.keys,
      isNot(contains(first)),
      reason: 'the engine still answers a property at $blurriness',
    );
  }, timeout: testLimit);

  boundedTest('a held property is asked for itself: one held with no tree of '
      'its layer equals what the engine answers while the engine holds '
      'it', () async {
    final (:document, :core, :comp, :layer) = await started();
    final Slices slices = Slices(
      document,
      Held(
        properties: <HeldProperty>{(comp: comp, layer: layer, path: opacity)},
      ),
    );
    await agreeing(slices, core, 'the opacity held with no tree');
  }, timeout: testLimit);

  boundedTest('a property a listing finds is known by the uid its slice is '
      'first found to agree with, and not by the uid the listing found it '
      'with', () async {
    final (:document, :core, :comp, :layer) = await started();
    final Slices slices = Slices(document);
    final EngineAnswers listed = await agreeing(
      slices,
      core,
      'the document\'s own slices',
      everything: (depth: 3, holds: (String path) => path == blurriness),
    );
    final HeldProperty first = (comp: comp, layer: layer, path: blurriness);
    expect(listed.properties.keys, contains(first));

    // The path comes to name the second blur's blurriness before a slice of it is held, so the
    // slice's first read is of the second blur's.
    await answered(
      document.engine.effect.remove(
        layer: ItemReference.id(layer),
        effect: gaussianBlur,
      ),
      'the first blur, removed',
    );
    expect(slices.holdEverything(listed), isTrue);
    await agreeing(slices, core, 'the property held after its path moved on');
    expect(slices.properties[first]?.isClosed, isFalse);
  }, timeout: testLimit);
}
