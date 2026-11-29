import 'package:material_ui/material_ui.dart';

import 'common/editor_environment.dart';
import 'common/project_store.dart';
import 'projects/projects_screen.dart';
import 'shell/workspace_screen.dart';

export 'common/editor_environment.dart' show EditorEnvironment;

/// The example video editor. It is built on `effects_dart` and Flutter's own widgets alone: the
/// widgets are the app's, and the library ships none.
class EditorApp extends StatelessWidget {
  /// The editor over [environment], which it waits for: a device is asked for what one is made of.
  const EditorApp({super.key, required this.environment});

  /// What the editor is made of.
  final Future<EditorEnvironment> environment;

  @override
  Widget build(BuildContext context) => FutureBuilder<EditorEnvironment>(
    future: environment,
    builder: (_, AsyncSnapshot<EditorEnvironment> snapshot) =>
        switch (snapshot.data) {
          null => _app(
            Scaffold(
              body: Center(
                child: snapshot.hasError
                    ? Text('${snapshot.error}')
                    : const CircularProgressIndicator(),
              ),
            ),
          ),
          final EditorEnvironment made => EditorScope(
            environment: made,
            child: _app(
              Builder(
                builder: (BuildContext context) => ProjectsScreen(
                  onOpen: (ProjectFolder folder) => Navigator.of(context)
                      .push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => WorkspaceScreen(folder: folder),
                        ),
                      ),
                ),
              ),
            ),
          ),
        },
  );

  Widget _app(Widget home) =>
      MaterialApp(title: 'effects_dart editor', home: home);
}
