import 'package:flutter/widgets.dart';

import 'editor/editor_app.dart';
import 'editor/media/bundled_samples.dart';

/// The editor's entry point, beside the one that shows the package's first use
/// (`main.dart`): `flutter run -t lib/editor_main.dart`.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    EditorApp(
      environment: EditorEnvironment.onDevice(
        mediaSources: const <BundledSamples>[BundledSamples()],
      ),
    ),
  );
}
