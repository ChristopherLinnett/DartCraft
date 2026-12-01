// The text layers of the composition that is active: one field each, holding the text the engine
// answers for it, and the button that adds one. What the composition holds is taken from the
// document's own slices, so a row stands where the engine lists its layer and goes when it does not.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/project_session.dart';
import 'apply_field.dart';
import 'failure_words.dart';
import 'refusal_slot.dart';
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

  /// Counted again whenever the pane is handed another document: an answer owed the document
  /// before belongs to it and says nothing on this one's pane.
  int _generation = 0;

  @override
  void didUpdateWidget(TextLayers oldWidget) {
    super.didUpdateWidget(oldWidget);
    // An add belongs to the document it was sent in. Whatever it answers of that one is no
    // answer of this one, whose project the add never touched.
    if (widget.session.document != oldWidget.session.document) {
      _generation++;
      _answer = null;
      _busy = false;
    }
  }

  /// Adds a text layer, and says what the engine answered if it answered nothing.
  Future<void> _add() async {
    if (_busy) return;
    final int generation = _generation;
    setState(() {
      _busy = true;
      _answer = null;
    });
    try {
      await addTextLayer(widget.session);
      if (!mounted || generation != _generation) return;
      setState(() => _answer = null);
    } on Object catch (failure) {
      if (!mounted || generation != _generation) return;
      setState(() => _answer = wordsOf(failure));
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: <Widget>[
      FilledButton.icon(
        onPressed: _busy ? null : () => unawaited(_add()),
        icon: const Icon(Icons.title),
        label: const Text('Add text'),
      ),
      // The answer in its own slot, and the list in its own, so that what a call answered
      // never moves the fields that are standing to be written in.
      RefusalSlot(words: _answer),
      _TextLayerList(session: widget.session, busy: _busy),
    ],
  );
}

/// The text layers of the composition the document says is active, as its slice lists them.
class _TextLayerList extends StatelessWidget {
  const _TextLayerList({required this.session, required this.busy});

  final ProjectSession session;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final EffectsDocument document = session.document;
    final DocumentSlice<ActiveCompositionState> active =
        document.activeComposition;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[active, active.error]),
      builder: (_, _) {
        final int? comp = active.value?.active;
        if (comp == null) {
          return switch (active.error.value) {
            final CraftException failure => Text(wordsOf(failure)),
            null => const Text('Nothing is open to write in'),
          };
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Where the read of what is active failed, the composition this slice last had
            // stands on as the answer it is, beside the refusal of the read that failed, each
            // in the slot it keeps whether or not there is anything to tell.
            RefusalSlot(
              words: switch (active.error.value) {
                final CraftException failure => wordsOf(failure),
                null => null,
              },
            ),
            _CompositionText(
              session: session,
              composition: document.composition(comp),
              busy: busy,
            ),
          ],
        );
      },
    );
  }
}

/// The text layers of one composition, as its own slice lists them.
class _CompositionText extends StatelessWidget {
  const _CompositionText({
    required this.session,
    required this.composition,
    required this.busy,
  });

  final ProjectSession session;
  final CompositionSlices composition;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final DocumentSlice<CompositionLayers> layers = composition.layers;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[layers, layers.error]),
      builder: (_, _) {
        final CompositionLayers? listed = layers.value;
        if (listed == null) {
          return switch (layers.error.value) {
            final CraftException failure => Text(wordsOf(failure)),
            null => const Padding(
              padding: EdgeInsets.all(8),
              child: CircularProgressIndicator(),
            ),
          };
        }
        final List<LayerState> text = <LayerState>[
          for (final LayerState layer in listed.layers)
            if (layer.type == textLayerType) layer,
        ];
        final Widget kept = text.isEmpty
            ? const Text('No text has been written yet')
            : Column(
                children: <Widget>[
                  for (final LayerState layer in text)
                    TextRow(
                      // The row is the field's home: keyed by the layer, a reorder of the
                      // list moves the row with what it holds, instead of leaving it behind
                      // mid edit.
                      key: ValueKey<int>(layer.id),
                      session: session,
                      composition: composition,
                      layer: layer,
                      busy: busy,
                    ),
                ],
              );
        // The listing the engine last answered stands on beside the refusal of the one that
        // failed: what it holds is what the engine was last asked and answered. Both hold their
        // slots, so a listing that fails in the middle of an edit leaves the edit where it was.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            RefusalSlot(
              words: switch (layers.error.value) {
                final CraftException failure => wordsOf(failure),
                null => null,
              },
            ),
            kept,
          ],
        );
      },
    );
  }
}

/// One text layer of the composition: its text in the pane's own field, and what the engine answers
/// about it where it answers nothing.
class TextRow extends StatelessWidget {
  /// The row of [layer], in [composition], of the project [session] holds open.
  const TextRow({
    super.key,
    required this.session,
    required this.composition,
    required this.layer,
    this.busy = false,
  });

  /// The project whose text this is.
  final ProjectSession session;

  /// The slices of the composition the layer is in.
  final CompositionSlices composition;

  /// The layer, as its composition lists it.
  final LayerState layer;

  /// Whether a write is already under way.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final DocumentSlice<LayerPropertiesState> tree = composition
        .layer(layer.id)
        .properties(depth: textTreeDepth);
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[tree, tree.error]),
      builder: (_, _) {
        final PropertyNode? node = switch (tree.value) {
          final LayerPropertiesState state => textNodeOf(state),
          null => null,
        };
        if (node == null) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: switch (tree.error.value) {
              final CraftException failure => Text(
                '${layer.name}: ${wordsOf(failure)}',
              ),
              null => const CircularProgressIndicator(),
            },
          );
        }
        final String? text = textOf(node.value);
        final Widget kept = text == null
            // What the engine answers where it answers no text is shown as it answers it.
            ? Text('${layer.name}: ${valueWords(node.value)}')
            : ApplyField(
                key: ValueKey<int>(layer.id),
                label: layer.name,
                engineText: text,
                busy: busy,
                multiline: true,
                finish: (String written) => writeText(
                  session,
                  layer: layer.id,
                  text: written,
                  over: text,
                ),
              );
        // The text the engine last answered stands in the field beside the refusal of the
        // read that failed, as a failed read stands wherever it is shown: the field is not
        // moved out of its place, so what was written into it and the focus it holds stay.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            RefusalSlot(
              words: switch (tree.error.value) {
                final CraftException failure =>
                  '${layer.name}: ${wordsOf(failure)}',
                null => null,
              },
            ),
            kept,
          ],
        );
      },
    );
  }
}
