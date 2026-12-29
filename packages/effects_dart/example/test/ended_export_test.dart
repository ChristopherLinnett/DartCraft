// What the integration tests hold the end of an export to, broken one way at a time: the helper every
// one of them asks has to fail by name where an output is not what the docs of `EffectsEngine.export`
// say, and no run over an engine that keeps its word can show that it does. No engine is needed for
// it: the folder is laid down here as an export that broke the contract would have left it.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/support.dart';
import 'stand_in_engine.dart';

void main() {
  const List<int> earlier = <int>[1, 2, 3];

  late Directory out;
  setUp(() {
    out = Directory.systemTemp.createTempSync('ended-');
    addTearDown(() => out.deleteSync(recursive: true));
  });

  File standing(String name, List<int> bytes) =>
      File('${out.path}/$name')..writeAsBytesSync(bytes);

  /// The hidden folder an export renders in, with [frames] in the folder one call of it makes there.
  void renders(List<String> frames) {
    final Directory call = Directory(
      '${out.path}/${exportFolderStart}abcdefghijklmnop/0',
    )..createSync(recursive: true);
    for (final String frame in frames) {
      File('${call.path}/$frame').writeAsBytesSync(earlier);
    }
  }

  /// The end of the export to `movie.mp4`, held to the contract. The engine a finished movie is read
  /// back through refuses every call, so an output that is taken for a finished one fails here too.
  Future<void> ended({required bool done, List<int>? stood}) =>
      expectEndedExport(
        out: out,
        name: 'movie.mp4',
        endedDone: done,
        stood: stood,
        movie: (
          engine: EffectsEngine(
            StandInEngine((String method, Map<String, Object?> params) {
              throw const CommandFailedException(
                EngineCommandIds.fileImport,
                'the file is no movie',
                message: 'the file is no movie',
              );
            }),
          ),
          width: 640,
          height: 360,
          frames: 30,
        ),
      );

  Matcher failsSaying(String words) => throwsA(
    isA<TestFailure>().having(
      (TestFailure failure) => failure.message,
      'message',
      contains(words),
    ),
  );

  test('a cancelled export that left nothing, and one that left the earlier '
      'file, are taken', () async {
    await ended(done: false);
    standing('movie.mp4', earlier);
    await ended(done: false, stood: earlier);
  });

  test(
    'a folder an export rendered in, left behind, fails either ending',
    () async {
      renders(const <String>[]);
      for (final bool done in <bool>[false, true]) {
        await expectLater(
          ended(done: done),
          failsSaying('leaves no folder it rendered in'),
        );
      }
    },
  );

  test('a file a cancelled export left where nothing stood fails', () async {
    standing('movie.mp4', earlier);
    await expectLater(
      ended(done: false),
      failsSaying('leaves nothing where nothing'),
    );
  });

  test('an earlier file a cancelled export took away fails', () async {
    await expectLater(
      ended(done: false, stood: earlier),
      failsSaying('holds its finished file at the output'),
    );
  });

  test('an earlier file that something no movie replaced fails, whichever way '
      'the export ended', () async {
    standing('movie.mp4', <int>[1, 2, 4]);
    for (final bool done in <bool>[false, true]) {
      await expectLater(
        ended(done: done, stood: earlier),
        throwsA(isA<CommandFailedException>()),
      );
    }
  });

  test(
    'an earlier file that still stands fails an export that ended done',
    () async {
      standing('movie.mp4', earlier);
      await expectLater(
        ended(done: true, stood: earlier),
        failsSaying('the export never replaced it'),
      );
    },
  );

  test(
    'a finished sequence holds every picture from the first, numbered 0, and '
    'no other',
    () async {
      Future<void> finished() => expectEndedExport(
        out: out,
        name: 'shot.png',
        endedDone: true,
        pngFrames: 3,
      );
      for (final String picture in <String>['00000', '00001']) {
        standing('shot_$picture.png', earlier);
      }
      await expectLater(finished(), failsSaying('holds every frame'));
      final File last = standing('shot_00002.png', earlier);
      await finished();
      standing('shot_00003.png', earlier);
      await expectLater(finished(), failsSaying('holds every frame'));
      last.deleteSync();
      await expectLater(finished(), failsSaying('holds every frame'));
    },
  );

  test('what an export is rendering is read from its hidden folder alone, '
      'and is nothing where there is none', () {
    standing('movie.mp4', earlier);
    expect(renderingIn(out), isEmpty);
    renders(const <String>['frame_00002.png', 'frame_00001.png']);
    expect(renderingIn(out), <String>['frame_00001.png', 'frame_00002.png']);
    expect(filesStarting(out, 'frame_'), isEmpty);
  });
}
