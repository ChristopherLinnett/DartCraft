import 'dart:convert';
import 'dart:io';

import 'last_name.dart';

/// The name of the file a project's engine document is saved in, inside the project's folder.
const String projectFileName = 'project.ecproj';

/// The name of the file that holds what the editor itself knows of a project, beside the engine's
/// document: its name and when it was made.
const String projectInfoName = 'project.json';

/// One project of the editor: a folder of its own that holds the engine's document, the copies of
/// the media the project imported, and the editor's note of its name.
///
/// A project is its folder. Nothing outside the folder is needed to open it, so a project can be
/// found again after the app restarts by looking at the folders.
final class ProjectFolder {
  /// The project in [directory], called [name], made at [created].
  const ProjectFolder({
    required this.name,
    required this.created,
    required this.directory,
  });

  /// What the person who made the project called it.
  final String name;

  /// When the project was made.
  final DateTime created;

  /// The project's folder.
  final Directory directory;

  /// The file the engine saves the project's document in.
  File get projectFile => File('${directory.path}/$projectFileName');

  /// The folder of the copies of the media the project imported. The project's own copies, so that
  /// the document keeps finding its media whatever the person does with the original.
  Directory get mediaDirectory => Directory('${directory.path}/media');

  File get _info => File('${directory.path}/$projectInfoName');

  /// Reads the project in [directory].
  ///
  /// Throws a [FormatException] that says what is wrong when the folder holds no readable note of
  /// a project, and a [FileSystemException] when it cannot be read.
  static Future<ProjectFolder> read(Directory directory) async {
    final File info = File('${directory.path}/$projectInfoName');
    if (!await info.exists()) {
      throw FormatException('the folder holds no $projectInfoName');
    }
    final Object? note = jsonDecode(await info.readAsString());
    if (note case {
      'name': final String name,
      'created': final String created,
    }) {
      return ProjectFolder(
        name: name,
        created: DateTime.parse(created),
        directory: directory,
      );
    }
    throw FormatException('$projectInfoName holds no name and no time: $note');
  }
}

/// A folder that is in the editor's projects folder and is no project that can be read, with why.
final class UnreadableProject {
  /// The folder called [folder], which cannot be read for [reason].
  const UnreadableProject(this.folder, this.reason);

  /// The folder's name.
  final String folder;

  /// Why it is no project.
  final String reason;
}

/// What a look at the projects folder found.
final class ProjectListing {
  /// A listing of [projects] and the folders that [unreadable] found.
  const ProjectListing({required this.projects, required this.unreadable});

  /// The projects, the newest first.
  final List<ProjectFolder> projects;

  /// The folders that are no project, which the editor tells the person of and never hides.
  final List<UnreadableProject> unreadable;
}

/// The editor's projects: a folder, [root], with one folder inside it for each project.
final class ProjectStore {
  /// The projects in [root].
  const ProjectStore(this.root);

  /// The folder every project's folder is in.
  final Directory root;

  /// Every project in the store.
  Future<ProjectListing> list() async {
    final List<ProjectFolder> projects = <ProjectFolder>[];
    final List<UnreadableProject> unreadable = <UnreadableProject>[];
    if (await root.exists()) {
      await for (final FileSystemEntity entity in root.list()) {
        if (entity is! Directory) continue;
        try {
          projects.add(await ProjectFolder.read(entity));
        } on FormatException catch (fault) {
          unreadable.add(
            UnreadableProject(lastNameOf(entity.path), fault.message),
          );
        } on FileSystemException catch (fault) {
          unreadable.add(
            UnreadableProject(lastNameOf(entity.path), fault.message),
          );
        }
      }
    }
    projects.sort(
      (ProjectFolder a, ProjectFolder b) => b.created.compareTo(a.created),
    );
    return ProjectListing(projects: projects, unreadable: unreadable);
  }

  /// Makes a project called [name] with a folder of its own.
  ///
  /// Throws an [ArgumentError] when [name] is empty, which is no name.
  Future<ProjectFolder> create(String name) async {
    final String trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', 'a project needs a name');
    }
    await root.create(recursive: true);
    final ProjectFolder project = ProjectFolder(
      name: trimmed,
      created: DateTime.now().toUtc(),
      // The system names the folder, so it is never one that is there.
      directory: await root.createTemp('project-'),
    );
    await project.mediaDirectory.create(recursive: true);
    // The note comes last: a folder the note does not name is one this made half and the listing
    // tells of, and never a project that opens with nothing in it.
    await project._info.writeAsString(
      jsonEncode(<String, Object?>{
        'name': trimmed,
        'created': project.created.toIso8601String(),
      }),
      flush: true,
    );
    return project;
  }
}
