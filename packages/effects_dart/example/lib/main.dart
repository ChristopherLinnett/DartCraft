import 'dart:async';

import 'package:effects_dart/effects_dart.dart';
import 'package:material_ui/material_ui.dart';

import 'tour.dart';

void main() => runApp(const ExampleApp());

/// A minimal app that starts an EffectCraft engine through `effects_dart`,
/// holds its document, calls it and ends it. The widgets are the app's own:
/// the library ships none.
class ExampleApp extends StatelessWidget {
  /// The example app.
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) =>
      const MaterialApp(title: 'effects_dart example', home: TourScreen());
}

/// Starts a document, walks its engine through the tour, and shows what the
/// tour said beside what the document's state holds.
class TourScreen extends StatefulWidget {
  /// The screen.
  const TourScreen({super.key});

  @override
  State<TourScreen> createState() => _TourScreenState();
}

class _TourScreenState extends State<TourScreen> {
  final List<String> _lines = <String>[];
  EffectsDocument? _document;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      // The document starts its engine, and is the one way to it: every call
      // made through `document.engine` that can change the document is
      // followed by a read, which is what keeps the state below true. A hot
      // restart leaves the engine running, so the app takes up its document
      // rather than start a second engine beside it.
      final List<EffectsDocument> found = await EffectsDocument.running();
      final EffectsDocument document = found.isNotEmpty
          ? found.first
          : await EffectsDocument.start();
      _document = document;
      if (mounted) setState(() {});
      // The slice below is read only while it is listened to, and its builder
      // listens when the next frame draws. A tour that ended before that
      // frame, as one does on an engine that starts and answers quickly, would
      // end the document with nothing ever read.
      await WidgetsBinding.instance.endOfFrame;
      try {
        await tour(document.engine, _say);
        // The state is read again after every call. An app that wants to
        // know when that is done waits for it.
        await document.refresh();
      } finally {
        // The document holds its engine, so it ends both.
        await document.dispose();
      }
      _say(finished);
    } on CraftException catch (refusal) {
      _say('refused: ${refusal.message}');
    }
  }

  // A screen that goes away before the tour ends takes the document and its
  // engine with it. The tour's own end disposes of the document too, and
  // whichever comes second asks the engine for nothing more.
  @override
  void dispose() {
    unawaited(_document?.dispose());
    super.dispose();
  }

  /// Shows [line], and prints it, so a build with no screen to read, such as
  /// a release build on a phone across the room, still says what it did.
  void _say(String line) {
    debugPrint('effects_dart example: $line');
    if (mounted) setState(() => _lines.add(line));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('effects_dart')),
    body: ListView(
      children: <Widget>[
        if (_document case final EffectsDocument document)
          // A slice of the document's state is a listenable of Flutter's own:
          // it is read while it is listened to, and tells its listeners only
          // when its value changed.
          ValueListenableBuilder<CompositionsState?>(
            valueListenable: document.compositions,
            builder: (_, CompositionsState? state, _) =>
                ListTile(title: Text(describeCompositions(state))),
          ),
        for (final String line in _lines) ListTile(title: Text(line)),
      ],
    ),
  );
}

/// What the app says of the project's compositions, as the document's state
/// holds them: nothing read yet, none, or each by its name, size and layers.
String describeCompositions(CompositionsState? state) {
  if (state == null) {
    return 'the document holds: nothing read yet';
  }
  if (state.compositions.isEmpty) {
    return 'the document holds: no composition';
  }
  return 'the document holds: ${state.compositions.map(_describe).join('; ')}';
}

String _describe(CompositionSummary composition) =>
    '"${composition.name}", ${composition.size.width} by '
    '${composition.size.height}, layers: ${composition.layerCount}';

/// What the app says last, once the engine has started, answered every step
/// of the tour and shut down.
const String finished = 'the engine started, answered and shut down';
