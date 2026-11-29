import 'dart:io';

import 'package:effects_dart/effects_dart.dart';

import 'last_name.dart';

/// The kinds of media the editor tells apart, each by the word the engine gives an item of it in
/// the project.
enum MediaKind {
  /// Moving pictures, with sound or without.
  video('Video'),

  /// A still picture.
  image('Image'),

  /// Sound alone.
  audio('Audio');

  const MediaKind(this.engineType);

  /// The engine's word for a project item of this kind.
  final String engineType;

  /// The kind of a project item the engine calls [type], or `null` for another, such as a file of
  /// data.
  static MediaKind? ofEngineType(String type) {
    for (final MediaKind kind in values) {
      if (kind.engineType == type) return kind;
    }
    return null;
  }
}

/// The engine's words for the items of a project that stand for no file. Every other item is
/// media, one of a kind this editor does not know among them, so that what a file was imported as
/// is never hidden.
const Set<String> _madeOfNoFile = <String>{'Composition', 'Folder', 'Solid'};

/// Whether [item] is media: an item that stands for a file.
bool isMedia(ProjectItem item) => !_madeOfNoFile.contains(item.type);

/// One file an editor can offer to import: what it is called, what it is when that is known, and
/// how its bytes are put in a file of the project.
final class MediaOffer {
  /// An offer called [name], whose bytes [copyTo] writes into the file it is given.
  const MediaOffer({required this.name, this.kind, required this.copyTo});

  /// An offer of the file at [path], which is called as the file is.
  factory MediaOffer.file(String path) => MediaOffer(
    name: lastNameOf(path),
    copyTo: (File destination) async {
      await File(path).copy(destination.path);
    },
  );

  /// What the file is called. The copy in the project is called by its last name, and by a number
  /// too where the project holds a file of that name.
  final String name;

  /// What the offer says the file is, or `null` when only the engine can tell.
  final MediaKind? kind;

  /// Writes the file's bytes into [destination], which lies in the project's own folder.
  final Future<void> Function(File destination) copyTo;
}

/// Where the editor takes media from. A device's file picker is a platform plugin, which an app
/// built on `effects_dart` brings of its own; the editor takes its media from whatever sources
/// its environment holds.
abstract interface class MediaSource {
  /// What the source offers now.
  Future<List<MediaOffer>> offers();
}
