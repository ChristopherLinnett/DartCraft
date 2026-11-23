import 'package:dart_craft/dart_craft.dart';
import 'package:material_ui/material_ui.dart';

import 'preview_box.dart';
import 'stand_in.dart';

/// The noun the example's native side registers its stand-in engine under: the example drives no Craft app.
const standInNoun = 'stand-in';

void main() => runApp(const ExampleApp());

/// A minimal app that starts an engine through `dart_craft`, calls it and previews it. The widgets are the app's
/// own: the library ships none.
class ExampleApp extends StatelessWidget {
  /// The example app.
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) =>
      const MaterialApp(title: 'dart_craft example', home: EngineScreen());
}

/// Starts the stand-in engine, shows what it answers, and shows a preview of it in a texture.
class EngineScreen extends StatefulWidget {
  /// The screen.
  const EngineScreen({super.key});

  @override
  State<EngineScreen> createState() => _EngineScreenState();
}

class _EngineScreenState extends State<EngineScreen> {
  String _status = 'starting';
  CraftEngine? _engine;
  PreviewController? _preview;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      final engine = _engine = await CraftEngine.start(standInNoun);
      final reply = await engine.request('echo', {'hello': 'engine'});
      // A quarter of the stand-in's own pixels: on a frame feed a smaller texture is a cheaper frame.
      final preview = await PreviewController.create(
        engine,
        pixelSize: const Size(standInWidth / 4, standInHeight / 4),
      );
      if (!mounted) {
        await preview.dispose();
        await engine.shutDown();
        return;
      }
      setState(() {
        _preview = preview;
        _status = 'started: $reply';
      });
      await preview.play(standInSource(), from: 0, framesPerSecond: 30);
    } on CraftException catch (error) {
      if (mounted) {
        setState(() => _status = 'refused: ${error.message}');
      }
    }
  }

  @override
  void dispose() {
    // Nothing waits for either: the screen is going, and a failure here has nobody to tell.
    _preview?.dispose().ignore();
    _engine?.shutDown().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('dart_craft')),
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_status, key: const Key('status')),
          if (_preview case final preview?)
            Padding(
              padding: const EdgeInsets.all(16),
              child: PreviewBox(
                handle: preview.handle,
                // The composition's background is the app's to paint.
                behind: const ColoredBox(color: Color(0xFF203A8F)),
              ),
            ),
        ],
      ),
    ),
  );
}
