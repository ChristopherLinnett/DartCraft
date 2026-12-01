// The gallery the example puts its exported movies in, over the example's own channel, as its
// folders and its export service are. Android answers it with `MediaStore`, iOS with
// `PHPhotoLibrary`: the app publishes a movie to the system's gallery and asks nothing else of
// it — adding is all the gallery is ever asked, on either platform, and what the gallery holds
// afterwards is the gallery's and the person's, never the example's to read back. Widget tests
// replace the channel with a stand-in of their own; the integration test does not, and so sees
// the real gallery's own answer to each add.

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

/// The gallery the example adds its exported movies to.
abstract final class Gallery {
  /// Publishes [movie] to the gallery under its own name.
  ///
  /// Android takes every movie: it publishes the file into the gallery's own collection, which on
  /// API 29 — the example's lowest Android — and above asks no permission at all: since 29 an app
  /// publishes a movie of its own into the gallery without being allowed anything first. iOS adds
  /// to the photo library and nothing else: the first save asks its one permission, to add, and a
  /// refusal of it comes back as a [GalleryRefusal] naming what was refused, as do files the photo
  /// library itself will not hold.
  static Future<void> addMovie(File movie) async {
    try {
      await galleryChannel.invokeMethod<void>('add', <String, Object>{
        'path': movie.path,
        'name': movie.uri.pathSegments.last,
      });
    } on PlatformException catch (refusal) {
      throw GalleryRefusal(refusal.message ?? refusal.code);
    }
  }
}
