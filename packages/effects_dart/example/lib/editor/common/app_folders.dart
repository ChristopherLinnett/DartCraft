import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/services.dart';

/// The folders the system gives this app, as the app's own native code answers them
/// (`MainActivity.kt` and `AppDelegate.swift`): Dart knows no folder of an app that the system
/// keeps. The editor puts its projects in them and tells the engine which they are, so the folder
/// a project is in is one the engine may read and write, and neither is worked out from the other.
final class AppFolders {
  /// The folders named.
  const AppFolders({
    required this.container,
    required this.kept,
    required this.cache,
  });

  /// The folder that holds the two others, and everything else the app may write.
  final String container;

  /// Where the system keeps what the app puts there for as long as the app is installed.
  final String kept;

  /// Where the app puts what it can make again, which the system may empty.
  final String cache;

  /// The channel the app's native code answers on.
  static const MethodChannel channel = MethodChannel(
    'effects_dart_example/folders',
  );

  /// Asks the app's native code for its folders.
  ///
  /// Throws a [MissingPluginException] where the app has no native code that answers, as on a
  /// platform its project does not hold, and a [StateError] that names the folder when the answer
  /// lacks one.
  static Future<AppFolders> ask() async {
    final Map<String, Object?> answer =
        await channel.invokeMapMethod<String, Object?>('folders') ??
        const <String, Object?>{};
    String folder(String name) => switch (answer[name]) {
      final String path when path.isNotEmpty => path,
      final Object? other => throw StateError(
        'the app answers $other for its folder "$name"',
      ),
    };
    return AppFolders(
      container: folder('container'),
      kept: folder('kept'),
      cache: folder('cache'),
    );
  }

  /// The folder of the editor's projects.
  String get projects => '$kept/effects_editor/projects';

  /// The folders the editor's engines start in: what the engine must find again is in [kept], and
  /// what it can make again in [cache].
  Folders get engine => Folders(
    container: container,
    config: '$kept/effects_editor/engine/config',
    models: '$kept/effects_editor/engine/models',
    staged: '$kept/effects_editor/engine/staged',
    cache: '$cache/effects_editor',
    fonts: const <String>[],
  );
}
