// The text layers of the composition that is active: one field each, holding the text the engine
// answers for it, and the button that adds one. What the composition holds is taken from the
// document's own slices, so a row stands where the engine lists its layer and goes when it does not.

import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import '../common/project_session.dart';
import 'apply_field.dart';
import 'failure_words.dart';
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

  /// Adds a text layer, and says what the engine answered if it answered nothing.
  Future<void> _add() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _answer = null;
    });
    try {
      await addTextLayer(widget.session);
      if (!mounted) return;
      setState(() => _answer = null);
    } on Object catch (failure) {
      if (!mounted) return;
      setState(() => _answer = wordsOf(failure));
    } finally {
      if (mounted) setState(() => _busy = false);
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
      if (_answer case final String words)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(
            words,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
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
        return _CompositionText(
          session: session,
          composition: document.composition(comp),
          busy: busy,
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
        if (text.isEmpty) return const Text('No text has been written yet');
        return Column(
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
        if (text == null) {
          // What the engine answers where it answers no text is shown as it answers it.
          return Text('${layer.name}: ${valueWords(node.value)}');
        }
        return ApplyField(
          key: ValueKey<int>(layer.id),
          label: layer.name,
          engineText: text,
          busy: busy,
          multiline: true,
          finish: (String written) =>
              writeText(session, layer: layer.id, text: written, over: text),
        );
      },
    );
  }
}
