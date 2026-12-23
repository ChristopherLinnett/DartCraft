import 'dart:io';

import 'package:effects_dart/effects_dart.dart';

import 'last_name.dart';
import 'media_source.dart';
import 'project_session.dart';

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

/// What the engine made of an imported file: the items it made of it, as it gave them, and whether
/// the file was instead a whole project the engine merged into this one and so made no item of at
/// all. A merged file has no items.
typedef ImportMade = ({List<Object?> items, bool merged});

/// What the engine's call is made through: it makes [call] and answers what [call] answers, or
/// throws why it was not made.
typedef CallGate = Future<Object?> Function(Future<Object?> Function() call);

/// Imports [offer] into the project of [session], and answers what the engine made of the file.
///
/// The editor's copy of the file goes in the project's media folder, and the engine imports that
/// copy, so the saved project keeps finding it. The import is made [through] a gate, asked once the
/// copy has ended, which makes the call or throws why it did not: what the project was while the
/// copy was written is not taken for what it is when the call is made. The media pane's import
/// takes no gate.
///
/// An import is an edit of the project, and takes no turn of its own: whoever calls this holds the
/// project's turn (`EditTurn`) around it, as the media sheet takes it for its import and a template
/// card's fill holds it already for the whole fill.
///
/// A file the engine does not take is not a failed call: its reasons come in the reply, and are
/// thrown as a [MediaRefused], with the copy removed. What the engine refuses the call with, as a
/// [CraftException], what the copy fails with and what the gate throws are thrown as they are, and
/// remove it too. The copy of a file the engine made anything of stays, since the project names it,
/// even where what the file was put to afterwards refused it.
Future<ImportMade> importMedia(
  ProjectSession session,
  MediaOffer offer, {
  CallGate through = _ungated,
}) async {
  final Directory folder = session.folder.mediaDirectory;
  await folder.create(recursive: true);
  final File copy = await _freshFile(folder, offer.name);
  var imported = false;
  try {
    await offer.copyTo(copy);
    final ImportMade made = _requireTaken(
      offer.name,
      await through(
        () => session.document.engine.file.import_(paths: <String>[copy.path]),
      ),
    );
    imported = true;
    return made;
  } finally {
    if (!imported && await copy.exists()) await copy.delete();
  }
}

/// The gate of an import nothing weighs: the call is made as it is asked.
Future<Object?> _ungated(Future<Object?> Function() call) => call();

/// What the engine made, as [reply] — its answer to the import of the file called [name] — says,
/// or throws a [MediaRefused] where it made nothing: items for a file of media, and no item but a
/// project for a file that is one, which the engine merges into the project.
ImportMade _requireTaken(String name, Object? reply) {
  if (reply case {
    'items': final List<Object?> items,
    'errors': final List<Object?> errors,
  }) {
    final bool merged = switch (reply['projects']) {
      final List<Object?> projects => projects.isNotEmpty,
      _ => false,
    };
    if (items.isNotEmpty || merged) return (items: items, merged: merged);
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
