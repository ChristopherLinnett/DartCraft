import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/widgets.dart';

import 'app_folders.dart';
import 'gallery.dart';
import 'media_source.dart';
import 'project_session.dart';
import 'project_store.dart';

/// What an editor is made of that an app chooses: where its projects are kept, how its engine
/// starts, where its media comes from, and which gallery its exported movies are taken to.
///
/// The seams are what lets an integration test run the whole editor on a device with files of its
/// own, and an app that has a file picker offer it as a [MediaSource].
final class EditorEnvironment {
  /// An environment with [store], which starts its documents with [startDocument], offering the
  /// media of [mediaSources] and taking finished movies to [gallery].
  const EditorEnvironment({
    required this.store,
    this.startDocument = startOnlyDocument,
    this.mediaSources = const <MediaSource>[],
    this.gallery = const ChannelGallery(),
  });

  /// The environment of the app on a device: its projects and its engine's folders are in the
  /// folders the system gives the app.
  static Future<EditorEnvironment> onDevice({
    List<MediaSource> mediaSources = const <MediaSource>[],
  }) async {
    final AppFolders app = await AppFolders.ask();
    return EditorEnvironment(
      store: ProjectStore(Directory(app.projects)),
      startDocument: () => startOnlyDocument(folders: app.engine),
      mediaSources: mediaSources,
    );
  }

  /// The projects.
  final ProjectStore store;

  /// Starts the document a project is opened in.
  final DocumentStarter startDocument;

  /// Where the editor takes media from.
  final List<MediaSource> mediaSources;

  /// Where the editor takes a movie once it has finished rendering.
  final Gallery gallery;
}

/// Starts a document and its engine, in [folders] or in the platform's own, as the only one the
/// editor has: it ends every document still running first.
///
/// One that runs is of the Dart a hot restart took away, or of a project that was left before it
/// had opened. A project opened in the engine of either would be open in an engine another holder
/// may still open its own project in, or end.
Future<EffectsDocument> startOnlyDocument({Folders? folders}) async {
  for (final EffectsDocument left in await EffectsDocument.running()) {
    await left.dispose();
  }
  return EffectsDocument.start(folders: folders);
}

/// Gives the editor's [EditorEnvironment] to every widget under it.
class EditorScope extends InheritedWidget {
  /// Gives [environment] to [child] and what is under it.
  const EditorScope({
    super.key,
    required this.environment,
    required super.child,
  });

  /// What the editor is made of.
  final EditorEnvironment environment;

  /// The environment of the nearest editor above [context].
  static EditorEnvironment of(BuildContext context) {
    final EditorScope? scope = context
        .dependOnInheritedWidgetOfExactType<EditorScope>();
    assert(scope != null, 'no EditorScope above this widget');
    return scope!.environment;
  }

  @override
  bool updateShouldNotify(EditorScope oldWidget) =>
      environment != oldWidget.environment;
}
