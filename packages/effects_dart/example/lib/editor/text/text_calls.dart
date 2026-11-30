// The calls this part makes of the text of the project, and the words the engine uses for the
// property a text layer's text is kept in. Every one of them goes through the document, so every
// one of them is followed by a read of what it changed.

import 'package:effects_dart/effects_dart.dart';

import '../common/project_session.dart';

/// The engine's word for a layer that is text, as its composition lists it.
const String textLayerType = 'Text';

/// The type the engine gives the property a text layer's text is kept in, as its layer answers its
/// property tree.
const String textPropertyType = 'text';

/// What a composition is called when this part makes the first one a project has, which it only
/// does because a text layer needs a composition to be in and a project that was just made has
/// none.
const String firstCompositionName = 'Composition 1';

/// How many groups deep a layer's tree is read to find its text: the engine answers the text of a
/// text layer in a group of its own, one below the layer's own group.
const int textTreeDepth = 2;

/// Adds a text layer to the composition the document says is active, making that composition
/// first when the project has none.
///
/// Each step is the engine's own, so each is one step of its undo history: `comp.new` for the
/// composition and `layer.newText` for the layer, which the engine fills with the text and the
/// name it gives a new text layer by default.
///
/// Throws what the engine refuses either call with, as a [CraftException].
Future<void> addTextLayer(ProjectSession session) async {
  final EffectsDocument document = session.document;
  // Which composition is active is only true once a round has read it, so the round is asked for
  // rather than an answer that has not come yet taken for a project with no composition.
  await document.refresh();
  if (document.activeComposition.value?.active == null) {
    await document.engine.comp.new_(name: firstCompositionName);
  }
  await document.engine.layer.newText();
}

/// Makes [text] the whole text of the layer [layer], over what it held before, which is [over].
///
/// It is one call of the engine's own text editing, over the whole text rather than what differs
/// between the two, so that one finished edit is one step of its undo history whatever was typed
/// in between. A text the engine takes back is put back by whoever called this, since nothing
/// here was changed then.
///
/// Throws what the engine refuses the edit with, as a [CraftException]: what the layer will not
/// take, and the layer or the composition that is no longer there.
Future<void> writeText(
  ProjectSession session, {
  required int layer,
  required String text,
  required String over,
}) => session.document.engine.text.insert(
  layer: layer,
  text: text,
  // The engine counts a text by its characters, and takes a place past its end for its end, so
  // the whole of what the layer holds is named by these two.
  range: <int>[0, over.length],
);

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
