// The gallery the example puts its exported movies in, as its folders and its media sources are:
// a seam that comes with the editor's environment, so a test can hand the whole editor a gallery
// of its own the way it hands it folders and media of its own. Android answers the real one with
// `MediaStore`, iOS with `PHPhotoLibrary`: the app publishes a movie to the system's gallery and
// asks nothing else of it — adding is all the gallery is ever asked, on either platform, and what
// the gallery holds afterwards is the gallery's and the person's, never the example's to read
// back.

import 'dart:io';

import 'package:flutter/services.dart';

/// The channel of the example's gallery; `GalleryChannel.kt` and `GalleryChannel.swift` hold the
/// same name.
const MethodChannel galleryChannel = MethodChannel(
  'effects_dart_example/gallery',
);

/// Why the gallery would not take a movie, in its own words: a refused permission, or the system's
/// own refusal of the file. The editor shows these and keeps the movie it was refused.
final class GalleryRefusal implements Exception {
  /// A refusal saying [words].
  const GalleryRefusal(this.words);

  /// What the gallery said.
  final String words;

  @override
  String toString() => words;
}

/// Where a finished movie of the editor is taken: one asking to add, and the frame it gives back.
abstract interface class Gallery {
  /// Publishes [movie] to the gallery under its own name, and answers the movie's first frame as
  /// PNG bytes — the gallery reads the file it was handed, while it still stands there, so the
  /// example can show the frame of what it just saved without asking its engine, which has moved
  /// on to whatever the project is by then. `null` says there is no frame to show, which is not a
  /// refusal: the movie stands in the gallery all the same.
  ///
  /// Throws a [GalleryRefusal] for everything that keeps the movie out, in the gallery's own
  /// words: a refused permission on iOS, a file the gallery itself will not hold, a gallery whose
  /// platform answer never came at all. The example keeps whatever was refused.
  Future<Uint8List?> addMovie(File movie);
}

/// The gallery of the device the app runs on: the example's own channel, which
/// `GalleryChannel.kt` and `GalleryChannel.swift` answer. It asks and answers and listens to
/// nothing else: the gallery is asked only when a movie is handed to it.
final class ChannelGallery implements Gallery {
  /// The gallery over the example's channel.
  const ChannelGallery();

  @override
  Future<Uint8List?> addMovie(File movie) async {
    try {
      return await galleryChannel.invokeMethod<Uint8List>(
        'add',
        <String, Object>{
          'path': movie.path,
          'name': movie.uri.pathSegments.last,
        },
      );
    } on PlatformException catch (refusal) {
      throw GalleryRefusal(refusal.message ?? refusal.code);
    }
  }
}
