// The README's first example on a device, called as an app that pastes it calls it: with the engine's
// own folders and nothing before it. The movie it leaves is read back by another engine, whole and
// with the word in it falling. Nothing in this file asks which platform it runs on.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/first_film.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support.dart';

/// The film as its first example makes it.
const int width = 720;
const int height = 1280;
const int seconds = 2;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  boundedTest(
    'the first example of the README leaves a whole movie, in which its word '
    'falls from the top of the frame to the bottom',
    () async {
      final File movie = await answered(firstFilm(), 'the first film');
      addTearDown(movie.deleteSync);
      final EffectsEngine engine = await made(
        EffectsEngine.start(),
        'the engine that reads the movie back',
        end: (held) => held.shutDown(),
      );
      final ItemReference footage = await expectFinishedMovie(
        engine,
        path: movie.path,
        width: width,
        height: height,
        frames: framesOf(seconds),
      );
      final ItemReference comp = await makeComposition(
        engine,
        seconds,
        name: 'Playback',
        width: width,
        height: height,
      );
      await answered(
        engine.layer.addItem(item: footage, time: 0),
        'the movie laid over a composition of its size',
      );

      /// How far down the frame at [time] the word stands, from 0 at the top to 1: the middle of
      /// the rows that hold a pixel brighter than half, on the film's black.
      Future<double> wordAt(double time) async {
        final FrameData frame = await answered(
          engine.frameBytes(comp: comp, time: time, maxSide: 256),
          'the frame of the movie at $time s',
        );
        final List<int> rows = <int>[
          for (int y = 0; y < frame.height; y++)
            if (<int>[
              for (int x = 0; x < frame.width; x++) pixelOf(frame, x, y).g,
            ].any((int level) => level > 127))
              y,
        ];
        expect(rows, isNotEmpty, reason: 'no word is in the frame at $time s');
        return (rows.first + rows.last) / 2 / frame.height;
      }

      expect(await wordAt(0), lessThan(0.3));
      expect(await wordAt(1.5), greaterThan(0.7));
    },
    timeout: testLimit,
  );
}
