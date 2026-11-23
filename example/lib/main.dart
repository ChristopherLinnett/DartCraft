import 'package:dart_craft/dart_craft.dart';
import 'package:material_ui/material_ui.dart';

/// The noun the example's native side registers its stand-in engine under: the example drives no Craft app.
const standInNoun = 'stand-in';

void main() => runApp(const ExampleApp());

/// A minimal app that starts an engine through `dart_craft` and calls it. The widgets are the app's own: the
/// library ships none.
class ExampleApp extends StatelessWidget {
  /// The example app.
  const ExampleApp({super.key});

  @override
  Widget build(BuildContext context) =>
      const MaterialApp(title: 'dart_craft example', home: EngineScreen());
}

/// Starts the stand-in engine and shows what it answers.
class EngineScreen extends StatefulWidget {
  /// The screen.
  const EngineScreen({super.key});

  @override
  State<EngineScreen> createState() => _EngineScreenState();
}

class _EngineScreenState extends State<EngineScreen> {
  String _status = 'starting';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      final engine = await CraftEngine.start(standInNoun);
      final reply = await engine.request('echo', {'hello': 'engine'});
      await engine.shutDown();
      setState(() => _status = 'started: $reply');
    } on CraftException catch (error) {
      setState(() => _status = 'refused: ${error.message}');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('dart_craft')),
    body: Center(child: Text(_status, key: const Key('status'))),
  );
}
