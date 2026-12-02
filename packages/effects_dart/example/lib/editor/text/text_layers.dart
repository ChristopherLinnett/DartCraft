// The text layers of the composition that is active: one field each, holding the text the engine
// answers for it, and the button that adds one. What the composition holds is taken from the
// document's own slices, so a row stands where the engine lists its layer and goes when it does not.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/failure_words.dart';
import '../common/project_session.dart';
import 'apply_field.dart';
import 'slice_view.dart';
import 'text_calls.dart';
import 'value_words.dart';

/// The text layers of the active composition, and the way to add one.
class TextLayers extends StatefulWidget {
  /// The text of the project [session] holds open.
  const TextLayers({super.key, required this.session});

  /// The project whose text this is.
  final ProjectSession session;

  @override
  State<TextLayers> createState() => _TextLayersState();
}

class _TextLayersState extends State<TextLayers> {
  bool _busy = false;
  String? _answer;

  /// Adds a text layer, and says what the engine refused it with.
  Future<void> _add() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _answer = null;
    });
    String? answer;
    try {
      await addTextLayer(widget.session.document);
    } on Object catch (failure) {
      answer = wordsOf(failure);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _answer = answer;
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      FilledButton.icon(
        onPressed: _busy ? null : () => unawaited(_add()),
        icon: const Icon(Icons.title),
        label: const Text(addTextWords),
      ),
      RefusalSlot(words: _answer),
      _ActiveText(document: widget.session.document, busy: _busy),
    ],
  );
}

/// The text layers of the composition the document says is active.
class _ActiveText extends StatelessWidget {
  const _ActiveText({required this.document, required this.busy});

  final EffectsDocument document;
  final bool busy;

  @override
  Widget build(BuildContext context) => SliceView<ActiveCompositionState>(
    slice: () => document.activeComposition,
    takes: (ActiveCompositionState state) => <Object?>[state.active],
    builder: (_, ActiveCompositionState state) => switch (state.active) {
      final int comp => _CompositionText(
        key: ValueKey<int>(comp),
        document: document,
        comp: comp,
        busy: busy,
      ),
      null => const Text('Nothing is open to write in'),
    },
  );
}

/// The text layers of one composition, as its own slice lists them.
class _CompositionText extends StatelessWidget {
  const _CompositionText({
    super.key,
    required this.document,
    required this.comp,
    required this.busy,
  });

  final EffectsDocument document;
  final int comp;
  final bool busy;

  List<int> _textLayersOf(CompositionLayers listed) => <int>[
    for (final LayerState layer in listed.layers)
      if (layer.type == textLayerType) layer.id,
  ];

  @override
  Widget build(BuildContext context) => SliceView<CompositionLayers>(
    slice: () => document.composition(comp).layers,
    takes: _textLayersOf,
    builder: (_, CompositionLayers listed) => switch (_textLayersOf(listed)) {
      <int>[] => const Text('No text has been written yet'),
      final List<int> layers => Column(
        children: <Widget>[
          for (final int layer in layers)
            TextRow(
              // Keyed by the layer, a reorder of the list moves the row with what it holds,
              // instead of leaving it behind in the middle of an edit.
              key: ValueKey<int>(layer),
              document: document,
              comp: comp,
              layer: layer,
              busy: busy,
            ),
        ],
      ),
    },
  );
}

/// One text layer of the composition: its text in the pane's own field, and what the engine answers
/// about it where it answers none.
class TextRow extends StatelessWidget {
  /// The row of [layer], in the composition [comp] of [document].
  const TextRow({
    super.key,
    required this.document,
    required this.comp,
    required this.layer,
    this.busy = false,
  });

  /// The document whose text this is.
  final EffectsDocument document;

  /// The composition the layer is in.
  final int comp;

  /// The layer.
  final int layer;

  /// Whether the pane is making a call of its own.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    // The one handle of the read the row shows its text of, held for twice: the slice itself, and
    // the refusal of its read, which the field is told by. It is one object, as the state hands it
    // out, and its identity is what is listened to.
    final DocumentSlice<LayerPropertiesState> tree = treeOf(
      document,
      comp: comp,
      layer: layer,
    );
    return SliceView<LayerState>(
      slice: () => document.composition(comp).layer(layer).row,
      // The row is of its composition's read, whose refusal the list of them tells.
      tells: false,
      takes: (LayerState state) => <Object?>[state.name],
      builder: (_, LayerState state) => SliceView<LayerPropertiesState>(
        slice: () => tree,
        about: state.name,
        takes: (LayerPropertiesState tree) => <Object?>[
          textNodeOf(tree)?.value,
        ],
        builder: (_, LayerPropertiesState read) => switch (textOfTree(read)) {
          final String text => ApplyField(
            label: state.name,
            engineText: text,
            refused: tree.error,
            busy: busy,
            multiline: true,
            finish: (String written) =>
                writeText(document, comp: comp, layer: layer, text: written),
          ),
          // What the engine answers where it answers no text is shown as it answers it.
          null => Text('${state.name}: ${valueWords(textNodeOf(read)?.value)}'),
        },
      ),
    );
  }
}
