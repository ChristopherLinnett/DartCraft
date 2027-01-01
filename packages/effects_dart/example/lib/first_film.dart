// From nothing to a movie, by itself: what an app that has just added the
// package can paste and run. The README opens with these lines, and an
// integration test runs them and reads the movie back.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';

/// Makes a film of two seconds, a word that falls through the frame, and
/// answers the movie it exports.
Future<File> firstFilm() async {
  final EffectsDocument document = await EffectsDocument.start();
  try {
    final EffectsEngine engine = document.engine;
    // What is made is what the calls after it act on when they name nothing.
    await engine.comp.new_(
      name: 'First film',
      width: 720,
      height: 1280,
      frameRate: 30,
      duration: 2,
    );
    await engine.layer.newText(text: 'DartCraft', size: 120, justify: 'center');
    // A value set at a time is a keyframe there, and the engine moves the
    // layer from one to the next.
    for (final (double time, double y) in <(double, double)>[
      (0, 240),
      (1.5, 1080),
    ]) {
      await engine.set(
        layer: const ItemReference.place(1),
        path: 'transform/position',
        value: Vec2(360, y),
        time: time,
      );
    }
    final String output = '${Directory.systemTemp.path}/first_film.mp4';
    final EngineJob export = await engine.export(
      output: output,
      format: RenderQueueAddFormat.h264,
    );
    await export.result;
    return File(output);
  } finally {
    await document.dispose();
  }
}
