import 'dart:io';

import 'package:effects_dart/effects_dart.dart';

import '../common/last_name.dart';
import '../common/media_source.dart';
import '../common/project_session.dart';

/// The engine declined a file: [reasons] are its own words, one for each.
final class MediaRefused implements Exception {
  /// A refusal of the file called [name] for [reasons].
  const MediaRefused(this.name, this.reasons);

  /// The file's name.
  final String name;

  /// Why the engine took nothing from it.
  final List<String> reasons;

  @override
  String toString() => '$name was not imported: ${reasons.join('; ')}';
}

/// Imports [offer] into the project of [session]: the editor's copy of the file goes in the
/// project's media folder, and the engine imports that copy, so the saved project keeps finding it.
///
/// A file the engine does not take is not a failed call: its reasons come in the reply, and are
/// thrown as a [MediaRefused], with the copy removed. What the engine refuses the call with, as a
/// [CraftException], and what the copy fails with are thrown as they are, and remove it too. The
/// copy of a file the engine made anything of stays, since the project names it.
Future<void> importMedia(ProjectSession session, MediaOffer offer) async {
  final Directory folder = session.folder.mediaDirectory;
  await folder.create(recursive: true);
  final File copy = await _freshFile(folder, offer.name);
  var imported = false;
  try {
    await offer.copyTo(copy);
    _requireTaken(
      offer.name,
      await session.document.engine.file.import_(paths: <String>[copy.path]),
    );
    imported = true;
  } finally {
    if (!imported && await copy.exists()) await copy.delete();
  }
}

/// Throws a [MediaRefused] unless [reply], the engine's to the import of the file called [name],
/// says that it made something of it: an item for a file of media, and no item but a project for
/// a file that is one, which the engine merges into the project.
void _requireTaken(String name, Object? reply) {
  if (reply case {
    'items': final List<Object?> items,
    'errors': final List<Object?> errors,
  }) {
    final bool merged = switch (reply['projects']) {
      final List<Object?> projects => projects.isNotEmpty,
      _ => false,
    };
    if (items.isNotEmpty || merged) return;
    throw MediaRefused(name, <String>[
      if (errors.isEmpty) 'the engine made nothing of it',
      for (final Object? error in errors) '$error',
    ]);
  }
  throw MediaRefused(name, <String>[
    'file.import answered $reply, which holds no items and no errors',
  ]);
}

/// A file in [folder] that takes the last name of [name], which a source may give as any text, or
/// that name with a number before its extension when it is taken.
Future<File> _freshFile(Directory folder, String name) async {
  final String own = switch (lastNameOf(name)) {
    '' || '.' || '..' => 'media',
    final String last => last,
  };
  final int dot = own.lastIndexOf('.');
  final String stem = dot > 0 ? own.substring(0, dot) : own;
  final String extension = dot > 0 ? own.substring(dot) : '';
  var candidate = File('${folder.path}/$own');
  for (var n = 2; await candidate.exists(); n++) {
    candidate = File('${folder.path}/$stem-$n$extension');
  }
  return candidate;
}
