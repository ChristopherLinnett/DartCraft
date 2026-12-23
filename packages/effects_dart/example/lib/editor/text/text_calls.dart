// The calls this part makes of the text of the project, and the words the engine uses for the
// property a text layer's text is kept in. Every one of them goes through the document, so every
// one of them is followed by a read of what it changed.

import 'package:effects_dart/effects_dart.dart';

import '../common/edit_turn.dart';
import '../common/failure_words.dart';
import '../common/project_session.dart';
import 'gone.dart';
import 'value_words.dart';

/// The engine's word for a layer that is text, as its composition lists it.
const String textLayerType = 'Text';

/// The type the engine gives the property a text layer's text is kept in, as its layer answers its
/// property tree.
const String textPropertyType = 'text';

/// What a composition is called when this part makes one, which it only does because a text layer
/// is added to the composition that is active and none is.
const String firstCompositionName = 'Composition 1';

/// How many groups deep a layer's tree is read to find its text: the engine answers the text of a
/// text layer in a group of its own, one below the layer's own group.
const int textTreeDepth = 2;

/// One round of [document]'s state, told as a [Gone] where the round finds the document ended:
/// what an ended document answers is what it heard while it lived, and its engine, or the
/// transport it stood on, is owed nothing of a project that is closed.
Future<void> roundOrGone(EffectsDocument document) async {
  if (await document.refresh() == RefreshOutcome.disposed) throw projectClosed;
}

/// Makes [edit], a change of the project [session] holds, with the project's turn, which it keeps
/// until the document has read what came of it, and answers what there is to tell of it: what it
/// failed with, in its words, or [anotherEdit] where another edit had the turn and nothing was
/// made; `null` where it was made.
Future<String?> editInTurn(
  ProjectSession session,
  Future<void> Function() edit,
) async {
  try {
    final bool made = await session.edits.run(() async {
      try {
        await edit();
      } finally {
        await session.document.refresh();
      }
    });
    return made ? null : anotherEdit;
  } on Object catch (failure) {
    return wordsOf(failure);
  }
}

/// The words the engine's undo history names the step of adding a text layer, on the button that
/// asks for it and on the batch that makes a composition beside it.
const String addTextWords = 'Add text';

/// Adds a text layer to the composition [document] says is active, making one first when none is.
///
/// Where a composition has to be made, the two calls ride one `engine.batch`: the engine folds a
/// batch into one step of its undo history and, the batch being atomic, rolls the whole of it back
/// where a step is refused, so a composition never stands without its layer and one undo takes the
/// pair back together. The layer names the new composition by the engine's own reference to the
/// making step's answer, so it cannot land in another composition meanwhile become the active one.
///
/// Throws what the engine refuses the read of what is active with, and either call — or the batch,
/// refusal and roll-back told in its one line — as a [CraftException], and a [Gone] where the round
/// finds the document ended, with nothing asked of the engine.
Future<void> addTextLayer(EffectsDocument document) async {
  // Which composition is active is only true once a round has read it, and a read that failed says
  // nothing of it: either would else be taken for a project in which none is.
  await roundOrGone(document);
  if (document.activeComposition.error.value
      case final CraftException failure) {
    throw failure;
  }
  if (document.activeComposition.value?.active != null) {
    await document.engine.layer.newText();
    return;
  }
  await document.engine.engine.batch(
    steps: firstTextSteps,
    label: addTextWords,
  );
}

/// The steps of the one `engine.batch` that makes a composition and its first text layer, each the
/// typed step of its command: the composition, and the layer naming it by the engine's reference
/// to the first step's answer. `layer.newText` types no key for the composition, so the layer's
/// step takes it among its extra keys, as a call would.
final List<RunStep> firstTextSteps = <RunStep>[
  CompCommands.newStep(name: firstCompositionName),
  LayerCommands.newTextStep(
    extra: <String, Object?>{EffectsEngine.compositionKey: r'$1.comp'},
  ),
];

/// Makes [text] the whole text of the layer [layer] of the composition [comp], whatever it holds,
/// in one step of the engine's undo history, and answers what the engine answers the layer holds
/// then, or `null` where it was not read.
///
/// The composition is named because the engine reads a layer with none in the one that is active,
/// and takes a number that is no layer's id there for a place in it: a text written as another
/// composition becomes the active one would land in a layer of that one.
///
/// Nor is a layer named that a reading asked for here does not list, since the engine takes the
/// number of one that has gone for a place too. In the editor that reading is as new as the ask for
/// every layer: a write is made with the project's turn (`ApplyField` takes it), and a burst, the
/// one thing that holds a composition's read back ([RefreshOutcome.leftForBurst]), is opened there
/// only by a drag, which holds the turn until its gesture, and its burst with it, has ended. What
/// another part asks of the engine after that reading without the turn, no read can tell.
///
/// Throws what the engine refuses the reading or the edit with, as a [CraftException], and a
/// [Gone] for a layer the document no longer lists or for a project that has been closed, with
/// nothing written.
Future<String?> writeText(
  EffectsDocument document, {
  required int comp,
  required int layer,
  required String text,
}) async {
  final DocumentSlice<LayerState> row = document
      .composition(comp)
      .layer(layer)
      .row;
  await roundOrGone(document);
  if (row.error.value case final CraftException failure) throw failure;
  if (row.value == null) throw const Gone('its layer is not there any more');
  await document.engine.layer.setText(
    layer: ItemReference.number(layer),
    text: text,
    extra: <String, Object?>{
      EffectsEngine.compositionKey: ItemReference.number(comp),
    },
  );
  final DocumentSlice<LayerPropertiesState> tree = treeOf(
    document,
    comp: comp,
    layer: layer,
  );
  final bool read =
      await document.refresh() == RefreshOutcome.readEverything &&
      tree.error.value == null;
  return read ? textOfTree(tree.value) : null;
}

/// The tree the text of the layer [layer] of the composition [comp] is read from.
DocumentSlice<LayerPropertiesState> treeOf(
  EffectsDocument document, {
  required int comp,
  required int layer,
}) => document.composition(comp).layer(layer).properties(depth: textTreeDepth);

/// The text [tree] answers its layer holds, or `null` where it answers none.
String? textOfTree(LayerPropertiesState? tree) =>
    tree == null ? null : textOf(textNodeOf(tree)?.value);

/// The node of [tree] the engine keeps a layer's text in, or `null` when its tree answers none.
///
/// It is the one property of the tree whose type the engine gives as [textPropertyType], which is
/// where the engine keeps it whatever it is called and wherever in the tree it lies.
PropertyNode? textNodeOf(LayerPropertiesState tree) {
  final List<PropertyNode> waiting = <PropertyNode>[tree.root];
  while (waiting.isNotEmpty) {
    final PropertyNode node = waiting.removeAt(0);
    if (node.type == textPropertyType && node.children == null) return node;
    waiting.addAll(node.children ?? <PropertyNode>[]);
  }
  return null;
}
