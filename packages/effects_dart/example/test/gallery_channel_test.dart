// The gallery the app itself hands its pane: what the example's channel answers becomes, exactly,
// and nothing else becomes of it. The pane's own story is `export_test.dart`'s, over a gallery of
// the test's own; what is held here is the one place the channel is crossed.

import 'dart:io';

import 'package:effects_dart_example/editor/common/gallery.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final ChannelGallery gallery = const ChannelGallery();

  void answers(Future<Object?> Function(MethodCall call) answering) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(galleryChannel, answering);
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(galleryChannel, null);
  });

  test('the channel stands where the app’s gallery stands', () {
    expect(galleryChannel.name, 'effects_dart_example/gallery');
  });

  test('an add sends the movie where it stands, under its own name', () async {
    final List<MethodCall> asks = <MethodCall>[];
    answers((MethodCall call) async {
      asks.add(call);
      return null;
    });
    await gallery.addMovie(File('/somewhere/export/Movie Night-2.mp4'));
    expect(asks.single.method, 'add');
    final Map<Object?, Object?> arguments =
        asks.single.arguments! as Map<Object?, Object?>;
    expect(arguments['path'], '/somewhere/export/Movie Night-2.mp4');
    expect(arguments['name'], 'Movie Night-2.mp4');
  });

  test(
    'the frame the channel answers is the frame the gallery answers',
    () async {
      final Uint8List frame = Uint8List.fromList(<int>[137, 80, 78, 71]);
      answers((MethodCall call) async => frame);
      expect(await gallery.addMovie(File('/somewhere/movie.mp4')), frame);
    },
  );

  test(
    'a channel that answers no frame gives back no frame, and no refusal',
    () async {
      answers((MethodCall call) async => null);
      expect(await gallery.addMovie(File('/somewhere/movie.mp4')), isNull);
    },
  );

  test('the channel’s refusal words become the gallery’s own', () async {
    answers((MethodCall call) async {
      throw PlatformException(
        code: 'refused',
        message: 'adding was not allowed',
      );
    });
    await expectLater(
      gallery.addMovie(File('/somewhere/movie.mp4')),
      throwsA(
        isA<GalleryRefusal>().having(
          (GalleryRefusal r) => r.words,
          'words',
          'adding was not allowed',
        ),
      ),
    );
  });

  test('a refusal with no words takes the code it came under', () async {
    answers((MethodCall call) async {
      throw PlatformException(code: 'no such file');
    });
    await expectLater(
      gallery.addMovie(File('/somewhere/movie.mp4')),
      throwsA(
        isA<GalleryRefusal>().having(
          (GalleryRefusal r) => r.words,
          'words',
          'no such file',
        ),
      ),
    );
  });
}
