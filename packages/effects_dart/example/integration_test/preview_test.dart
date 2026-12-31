// The typed preview of a composition on a device, against a real engine: a composition of a known colour read from
// the texture and from a transparent frame at the texture's size, every argument of a play, what a preview refuses,
// and a composition resized while it is previewed. Nothing in this file asks which platform it runs on: where it
// needs the feed that drew a frame, the preview's status says it.

import 'dart:convert';
import 'dart:typed_data';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'engine_questions.dart';
import 'preview_scene.dart';
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Ahead of every other test here that prefers a GPU: the first start of one after the app was
  // installed is the slow one, and a later one may be over before a first frame is shown.
  boundedTestWidgets(
    'a preview asked as soon as the engine has started shows its frame, and '
    'another once its GPU has started, on the feed it started on',
    (WidgetTester tester) async {
      final PreviewScene scene = await PreviewScene.start(
        GpuChoice.preferred,
        whileTheGpuStarts: true,
      );
      final ItemReference comp = await scene.compositionOf();
      final PreviewController controller = await scene.previewing();

      /// Shows the frame at [seconds], and answers whether the GPU was still starting once it was
      /// shown, so that all of it was drawn before the GPU was up.
      Future<bool> shows(double seconds, String when) async {
        final PreviewShown? shown = await answered(
          controller.showComp(comp: comp, seconds: seconds),
          'the frame shown $when',
        );
        final bool starting = saysTheGpuIsStarting(await infoOf(scene.engine));
        expect(shown?.seconds, seconds, reason: when);
        final PreviewStatus status = controller.handle.status.value;
        expect(
          (status.state, status.feed, status.error),
          (PreviewState.ready, controller.handle.feed, null),
          reason: when,
        );
        expectPixel(
          (await textureOf(tester, controller)).middle,
          solidPixel,
          'the texture\'s middle, $when',
        );
        return starting;
      }

      // A device may have its GPU up before an engine's first answer, as one whose GPU is software
      // does, and nothing of the start is left to meet there. So the run says which it met, and
      // passes on both.
      final bool whileStarting = await shows(0, 'as the engine has started');
      // ignore: avoid_print
      print(
        whileStarting
            ? 'the first frame was shown while the GPU was starting'
            : 'the GPU had started by the time the first frame was shown, so '
                  'this run shows no frame of a GPU that is starting',
      );
      await infoOnceTheGpuStarted(scene.engine);
      expect(await shows(shownAt, 'once its GPU has'), isFalse);
    },
    timeout: testLimit,
  );

  for (final GpuChoice gpu in GpuChoice.values) {
    boundedTestWidgets(
      'a composition of a known colour is that colour, with nothing '
      'around it, in the texture and in a transparent frame at the texture\'s '
      'size, with the engine\'s GPU ${gpu.name}, which draws into the texture '
      'on the GPU where the engine has one',
      (WidgetTester tester) async {
        final PreviewScene scene = await PreviewScene.start(gpu);
        final ItemReference comp = await scene.compositionOf();
        final PreviewController controller = await scene.previewing();
        // An engine started on the CPU has its frames copied into the texture. One started with a GPU starts its
        // preview on the GPU feed where its platform offers the engine a target to draw into, and on frames where it
        // does not. Either way the frame read below is drawn by the feed the preview started on, as its status says,
        // so a GPU preview that fell back to frames fails here, and the texture is held to the engine's frame of the
        // same request, which is what the frame feed puts there. That an engine with its GPU preferred starts on the
        // GPU feed on iOS is held where iOS alone runs, by `GpuPreviewAcceptanceTests` in the example's
        // `ios/RunnerTests`, on this scene and these pixels.
        final PreviewFeed started = controller.handle.feed;
        if (gpu == GpuChoice.cpuOnly) expect(started, PreviewFeed.frame);
        final PreviewShown? shown = await answered(
          controller.showComp(comp: comp, seconds: shownAt),
          'the shown frame',
        );
        expect(shown?.seconds, shownAt);
        expect(
          controller.handle.status.value.feed,
          started,
          reason: 'the feed that drew the frame read below',
        );
        final Size pixels = controller.handle.pixelSize.value;
        expect(pixels, previewPixels);

        final ({Pixel middle, Pixel corner}) texture = await textureOf(
          tester,
          controller,
        );
        expectPixel(texture.middle, solidPixel, 'the texture\'s middle');
        expectPixel(texture.corner, nothing, 'the texture\'s corner');

        final FrameData frame = await answered(
          scene.engine.frameBytes(
            comp: comp,
            time: shownAt,
            maxSide: pixels.width.round(),
            transparent: true,
          ),
          'the rendered frame',
        );
        expect((frame.width, frame.height), (width, height));
        final Pixel middle = pixelOf(frame, width ~/ 2, height ~/ 2);
        expectPixel(middle, solidPixel, 'the frame\'s middle');
        expectPixel(pixelOf(frame, 2, 2), nothing, 'the frame\'s corner');
        expectPixel(texture.middle, middle, 'the texture beside the frame');
      },
      timeout: testLimit,
    );

    boundedTestWidgets(
      'the frames a preview showed are the frames it counts drawn, '
      'with the engine\'s GPU ${gpu.name}',
      (WidgetTester tester) async {
        final PreviewScene scene = await PreviewScene.start(gpu);
        final ItemReference comp = await scene.compositionOf();
        final PreviewController controller = await scene.previewing();
        for (final double seconds in <double>[0.5, 1.5]) {
          expect(
            await answered(
              controller.showComp(comp: comp, seconds: seconds),
              'the frame shown at $seconds seconds',
            ),
            isNotNull,
          );
        }
        // Both frames reached the texture, through a present its surface or its buffer showed on the GPU feed
        // and through a buffer the frame feed put there, so both are counted; nothing was overtaken
        // meanwhile, since each show was answered before the next was asked. That a frame which never
        // reached the texture is not counted is what the native tests with a stand-in answer, on a surface
        // or a pool whose every buffer the test holds.
        await pumpUntil(
          tester,
          () => controller.handle.stats.value.drawn == 2,
          'the two shown frames counted as drawn',
          standsAt: () => controller.handle.stats.value,
        );
        expect(controller.handle.stats.value.replaced, 0);
      },
      timeout: testLimit,
    );

    boundedTestWidgets(
      'two previews of one engine each draw into their own texture, and the '
      'one left draws on once the other is disposed, with the engine\'s GPU '
      '${gpu.name}',
      (WidgetTester tester) async {
        final PreviewScene scene = await PreviewScene.start(gpu);
        final ItemReference solidComp = await scene.compositionOf();
        final ItemReference emptyComp = await scene.emptyCompositionOf();
        final PreviewController first = await scene.previewing();
        final PreviewController second = await scene.previewing();
        Future<Pixel> middleOf(PreviewController controller) async =>
            (await textureOf(tester, controller)).middle;
        Future<void> shows(
          PreviewController controller,
          ItemReference comp,
          String what,
        ) async => expect(
          await answered(
            controller.showComp(comp: comp, seconds: shownAt),
            what,
          ),
          isNotNull,
          reason: '$what is shown',
        );

        // A frame of the empty composition shown in the second preview leaves the first's texture as
        // the first drew it, and the second's holds that frame.
        await shows(first, solidComp, 'the first preview\'s solid');
        await shows(second, emptyComp, 'the second preview\'s empty frame');
        expectPixel(
          await middleOf(first),
          solidPixel,
          'the first texture\'s middle',
        );
        expectPixel(
          await middleOf(second),
          nothing,
          'the second texture\'s middle',
        );
        // The second draws the solid into its own texture.
        await shows(second, solidComp, 'the second preview\'s solid');
        expectPixel(
          await middleOf(second),
          solidPixel,
          'the second texture\'s middle, solid',
        );
        // The first goes, and the second draws on: what it shows next is in its texture.
        await answered(first.dispose(), 'the first preview disposed');
        await shows(
          second,
          emptyComp,
          'the second preview\'s empty frame again',
        );
        expectPixel(
          await middleOf(second),
          nothing,
          'the second texture\'s middle, emptied',
        );
      },
      timeout: testLimit,
    );
  }

  boundedTestWidgets(
    'the active composition is previewed when none is named, by a '
    'controller the core made of the same engine too',
    (WidgetTester tester) async {
      final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
      await scene.compositionOf();
      final PreviewController controller = await made(
        PreviewController.create(scene.core, pixelSize: previewPixels),
        'the created preview',
        end: (held) => held.dispose(),
      );
      await answered(controller.showComp(seconds: 0), 'the shown frame');
      expectPixel(
        (await textureOf(tester, controller)).middle,
        solidPixel,
        'the texture\'s middle',
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets('a play takes its frame rate and, for a loop, its end from the '
      'composition, as the engine answers them', (WidgetTester tester) async {
    final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
    // The engine's 23.976 is 24000 / 1001, whose frames start on a whole tick.
    for (final (num rate, double expected) in <(num, double)>[
      (30, 30),
      (23.976, 24000 / 1001),
    ]) {
      final ItemReference comp = await scene.compositionOf(seconds: 4);
      await answered(
        scene.engine.comp.settings(comp: comp, frameRate: rate),
        'the frame rate set',
      );
      final CompositionState figures = await scene.figuresOf(comp);
      expect(figures.frameRate, expected);
      final PreviewController controller = await scene.previewing();
      final PreviewPlayback playback = await answered(
        controller.playComp(figures, comp: comp, loop: true),
        'the play started',
      );
      expect(playback.framesPerSecond, figures.frameRate);
      expect(playback.until, figures.duration);
      expect(playback.until, 4);
      expect(playback.loop, isTrue);
      expect((playback.from, playback.rate), (0, 1));
      await answered(controller.stop(), 'the stopped preview');
      await answered(controller.dispose(), 'the deallocation');
    }
  }, timeout: testLimit);

  boundedTestWidgets(
    'a loop that plays backwards and names no end fills 0, and shows '
    'the start again once it has reached it',
    (WidgetTester tester) async {
      final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
      final ItemReference comp = await scene.compositionOf();
      // The solid fades up through the composition's first two seconds, so a drawn picture says
      // what time it was drawn at: a picture left stale from another time fails a pixel
      // comparison, and nothing that only reads the reported times could hide behind a picture
      // that never changed.
      for (final (double at, int opacity) in <(double, int)>[
        (0, 0),
        (2, 100),
      ]) {
        await answered(
          scene.engine.set(
            path: 'transform/opacity',
            layer: const ItemReference.place(1),
            comp: comp,
            value: opacity,
            time: at,
          ),
          'the opacity keyframe at $at seconds',
        );
      }
      final CompositionState figures = await scene.figuresOf(comp);
      final PreviewController controller = await scene.previewing();

      // The start first: the very second the loop plays from, drawn at rest and read back from
      // the texture against the engine's frame of that same second.
      final PreviewShown? atStart = await answered(
        controller.showComp(comp: comp, seconds: figures.duration),
        'the start shown before the play',
      );
      expect(atStart?.seconds, figures.duration);
      final Pixel drawnAtStart = (await textureOf(tester, controller)).middle;
      expectPixel(
        drawnAtStart,
        await scene.frameMiddle(comp, figures.duration, width),
        'the picture drawn at the start',
      );

      final List<double> reported = <double>[];
      controller.handle.shown.addListener(() {
        if (controller.handle.shown.value case final PreviewShown shown) {
          reported.add(shown.seconds);
        }
      });
      final PreviewPlayback loop = await answered(
        controller.playComp(figures, comp: comp, from: 3, rate: -1, loop: true),
        'the backwards loop started',
      );
      expect(loop.until, 0, reason: 'the filled end of a backwards loop');
      // The play is let run until it has reported down to the filled end and back past the
      // halfway mark, with a little room for the frames either side of them — the evidence the
      // loop leaves, asked for rather than slept through, whatever the device's pace.
      await waitUntil(
        () =>
            reported.isNotEmpty &&
            reported.reduce((double a, double b) => a < b ? a : b) < 1 / 15 &&
            reported.last > 2,
        'the backwards loop to its filled end of 0 and back past halfway',
      );
      final PreviewShown? last = await answered(
        controller.stop(),
        'the preview stopped after the wrap',
      );
      expect(reported.first, 3, reason: 'the start is shown first');
      // The wrap turns back at the filled end, so the lowest frame drawn is 0 or the one just
      // after it: however near, the play reached the end.
      final double lowest = reported.reduce(
        (double a, double b) => a < b ? a : b,
      );
      expect(
        lowest,
        lessThan(1 / 15),
        reason: 'it reaches the filled end of 0',
      );
      expect(
        reported.lastIndexOf(lowest),
        lessThan(reported.length - 1),
        reason: 'it does not stand at the end as a play that never ended',
      );
      // The start shows again after the wrap: a frame past halfway follows the lowest one. The
      // last frame reported is not held to it, since the play goes on down from the start until
      // the stop below reaches it.
      expect(
        reported
            .sublist(reported.lastIndexOf(lowest))
            .any((double seconds) => seconds > 2),
        isTrue,
        reason: 'the start shows again',
      );
      expect(
        last?.seconds,
        reported.last,
        reason: 'what it stopped on was drawn',
      );

      // And the second it stopped on, pinned by stopping, is read back the same way: the texture
      // now holds, to the pixel, what the engine draws at the second the play says it showed —
      // not a picture some frame before the wrap left there.
      final Pixel drawnAfterWrap = (await textureOf(tester, controller)).middle;
      expectPixel(
        drawnAfterWrap,
        await scene.frameMiddle(comp, last!.seconds, width),
        'the picture drawn after the wrap',
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a play is of the composition, the start, the speed and the end '
    'it names, and reports what it shows only when it is asked to',
    (WidgetTester tester) async {
      final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
      final ItemReference named = await scene.compositionOf();
      final CompositionState figures = await scene.figuresOf(named);
      // The active composition holds nothing, so a play of it would show nothing.
      await scene.emptyCompositionOf();
      final PreviewController controller = await scene.previewing();
      final List<double> reported = <double>[];
      controller.handle.shown.addListener(() {
        if (controller.handle.shown.value case final PreviewShown shown) {
          reported.add(shown.seconds);
        }
      });

      final PreviewPlayback quiet = await answered(
        controller.playComp(
          figures,
          comp: named,
          from: 1.5,
          rate: 2,
          until: 2,
          reportShown: false,
        ),
        'the play from 1.5 seconds at twice the rate, started',
      );
      expect(
        (quiet.from, quiet.rate, quiet.until, quiet.loop),
        (1.5, 2, 2, false),
      );
      await spend(
        const Duration(seconds: 1),
        'a preview at its end to report no frames',
      );
      expect(reported, isEmpty);
      expect(
        (await answered(
          controller.stop(),
          'the preview stopped after the play at twice the rate',
        ))?.seconds,
        2,
        reason: 'it stays at its end',
      );
      expectPixel(
        (await textureOf(tester, controller)).middle,
        solidPixel,
        'the texture\'s middle',
      );

      reported.clear();
      final Stopwatch playing = Stopwatch()..start();
      final PreviewPlayback told = await answered(
        controller.playComp(figures, comp: named, from: 2.5, rate: 0.5),
        'the play from 2.5 seconds at half the rate, started',
      );
      expect((told.from, told.rate, told.until), (2.5, 0.5, null));
      // The play is let run until a frame it presents stands at 2.8 seconds or past, a little way
      // at half the speed, whatever the device's pace of presenting.
      await waitUntil(
        () => reported.isNotEmpty && reported.last >= 2.8,
        'the half-speed play presenting a frame at 2.8 seconds or past',
        standsAt: () => reported.isEmpty ? 'no frame' : reported.last,
      );
      final double last = (await answered(
        controller.stop(),
        'the preview stopped after the play at half the rate',
      ))!.seconds;
      final double longest = playing.elapsedMicroseconds / 1000000;
      expect(reported.first, 2.5);
      expect(reported, isNot(contains(1)), reason: 'the play before is over');
      // The play went no faster than half the speed over all the time it was let run, and stopped
      // where it had come to, with no end to stay at.
      expect(last, inInclusiveRange(2.8, 2.5 + longest / 2));
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a frame before a composition\'s start or at its end is drawn '
    'and holds nothing, as the engine\'s own frame there',
    (WidgetTester tester) async {
      final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
      final ItemReference comp = await scene.compositionOf();
      final CompositionState figures = await scene.figuresOf(comp);
      final PreviewController controller = await scene.previewing();
      for (final (double seconds, Pixel holds) in <(double, Pixel)>[
        (-0.5, nothing),
        (0, solidPixel),
        (figures.duration - 1 / figures.frameRate, solidPixel),
        (figures.duration, nothing),
        (figures.duration + 60, nothing),
      ]) {
        final PreviewShown? shown = await answered(
          controller.showComp(comp: comp, seconds: seconds),
          'the shown frame',
        );
        expect(shown?.seconds, seconds);
        expectPixel(
          (await textureOf(tester, controller)).middle,
          holds,
          'the texture\'s middle at $seconds s',
        );
        final FrameData frame = await answered(
          scene.engine.frameBytes(comp: comp, time: seconds, transparent: true),
          'the rendered frame',
        );
        expectPixel(
          pixelOf(frame, width ~/ 2, height ~/ 2),
          holds,
          'the frame\'s middle at $seconds s',
        );
      }
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'what names no composition, and a source or a time that is no '
    'request, is the typed failure of its call, and the preview draws on',
    (WidgetTester tester) async {
      final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
      final ItemReference comp = await scene.compositionOf();
      final CompositionState figures = await scene.figuresOf(comp);
      // Every item of the project that is no composition, the solid's own among them.
      final Object? project = await askTool(
        scene.core.mcp,
        EngineTools.getProject,
      );
      final List<int> others = <int>[
        for (final Object? item
            in ((project! as Map<String, Object?>)['items']! as List<Object?>))
          if (item case {'id': final num id} when id != comp.toJson())
            id.toInt(),
      ];
      expect(others, isNotEmpty);
      final PreviewController controller = await scene.previewing();
      Future<void> refuses<T extends CraftException>(
        Future<Object?> Function() call,
        String message,
      ) async {
        final PreviewStatus before = controller.handle.status.value;
        await expectLater(
          call(),
          throwsA(
            isA<T>().having(
              (T refused) => refused.message,
              'message',
              contains(message),
            ),
          ),
          reason: message,
        );
        expect(controller.handle.status.value, before, reason: message);
      }

      await answered(
        controller.showComp(comp: comp, seconds: 0),
        'the frame shown at 0 seconds',
      );
      // A show answers as it starts: the first frame's ready is told when it is told. Let it arrive
      // before the refusals — its own change of state landing among them could otherwise be read
      // as a refusal having changed the preview.
      await pumpUntil(
        tester,
        () => controller.handle.status.value.state == PreviewState.ready,
        'the shown composition drawing, its preview ready',
        standsAt: () => controller.handle.status.value,
        every: const Duration(milliseconds: 50),
      );
      for (final ItemReference none in <ItemReference>[
        const ItemReference.number(9999),
        const ItemReference.name('no such composition'),
        for (final int id in others) ItemReference.number(id),
      ]) {
        await refuses<NotFoundException>(
          () => answered(
            controller.showComp(comp: none, seconds: 0),
            'a preview of no composition',
          ),
          'no composition',
        );
        await refuses<NotFoundException>(
          () => answered(
            controller.playComp(figures, comp: none),
            'a play of no composition',
          ),
          'no composition',
        );
      }
      for (final double seconds in <double>[
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        await refuses<InvalidParamsException>(
          () => answered(
            controller.showComp(comp: comp, seconds: seconds),
            'a preview at a time that is no finite number',
          ),
          'a preview\'s time is no finite number',
        );
      }
      PreviewSource text(String source) =>
          PreviewSource(Uint8List.fromList(utf8.encode(source)));
      // What has no braces for the frame's fields to be written between, in the core's one sentence.
      for (final PreviewSource source in <PreviewSource>[
        for (final String words in <String>[
          '',
          '[1]',
          '5',
          'null',
          '{',
          '"comp"',
          '{}\u0000',
          '\u0000{}',
          '\uFEFF{}',
        ])
          text(words),
        PreviewSource(
          Uint8List.view(Uint16List.fromList('{"comp":1}'.codeUnits).buffer),
        ),
        PreviewSource(
          Uint8List.fromList(<int>[0x7B, 0x22, 0xFF, 0x22, 0x3A, 0x31, 0x7D]),
        ),
      ]) {
        await refuses<InvalidParamsException>(
          () => answered(
            controller.show(source, seconds: 0),
            'a preview whose source is no JSON object',
          ),
          'a preview\'s source is no JSON object',
        );
      }
      // Everything else is read by the engine's one reader, so none of what a platform's own reader would let through,
      // or the app end at, is drawn: what an app writes by hand, as a map's `toString`, is refused on both.
      final String id = '${comp.toJson()}';
      String nested(int depth) =>
          '{"more":${'[' * (depth - 1)}${']' * (depth - 1)}}';
      for (final String source in <String>[
        '${<String, Object?>{'comp': comp.toJson()}}',
        "{'comp':$id}",
        '{"comp":$id,}',
        '{"comp"=$id}',
        '{"comp":$id;"comp":$id}',
        '{"comp":0x$id}',
        '{"comp":0$id}',
        '{"comp":$id}{}',
        '{"comp":$id},{"comp":$id}',
        '{"comp":$id}}',
        '{"comp":{}',
        '{"comp":"A}',
        r'{"comp":"A\}',
        '{/**/"comp":$id}',
        '{"comp":NaN}',
        '{"comp":-1e999}',
        '{"comp":1e309}',
        '{"more":[-1e999]}',
        r'{"comp":"\ud800"}',
        r'{"\udc00":1}',
        nested(20000),
      ]) {
        await refuses<InvalidParamsException>(
          () => answered(
            controller.show(text(source), seconds: 0),
            'a preview whose source is plain text',
          ),
          '',
        );
      }
      // And what the core's own writer writes reaches the engine, however deep, which answers for what it holds.
      await refuses<InvalidParamsException>(
        () => answered(
          controller.show(
            PreviewSource(
              encodeJson(jsonDecode(nested(100)) as Map<String, Object?>),
            ),
            seconds: 0,
          ),
          'a preview whose source nests too deep',
        ),
        'unknown parameter(s) `more`',
      );
      await refuses<NotFoundException>(
        () => answered(
          controller.show(text(r'{"comp":"\ud83d\ude00"}'), seconds: 0),
          'a preview of a composition named with an emoji',
        ),
        'no composition "\u{1F600}"',
      );
      await refuses<NotFoundException>(
        () => answered(
          controller.show(text('{"comp":12345678901234567890}'), seconds: 0),
          'a preview of a composition named with out-of-range digits',
        ),
        'no composition 12345678901234567890',
      );
      // The last of a key written twice is the engine's, and so the frame's own three are the core's.
      for (final String source in <String>[
        '{}',
        ' { }\r\n',
        '{"comp":9999,"comp":$id}',
        '{"comp":$id,"time":"x","width":0,"height":-1}',
      ]) {
        expect(
          (await answered(
            controller.show(text(source), seconds: 0.5),
            'the frame of the text shown at half a second',
          ))?.seconds,
          0.5,
          reason: source,
        );
        expect(controller.handle.pixelSize.value, previewPixels);
      }
      await refuses<InvalidParamsException>(
        () => answered(
          controller.show(
            PreviewSource(
              encodeJson(<String, Object?>{'comp': comp, 'zoom': 2}),
            ),
            seconds: 0,
          ),
          'a preview asked with a zoom among its keys',
        ),
        'zoom',
      );
      expect(
        (await answered(
          controller.showComp(comp: comp, seconds: 1),
          'the frame shown at 1 second',
        ))?.seconds,
        1,
        reason: 'the preview draws on',
      );
      expectPixel(
        (await textureOf(tester, controller)).middle,
        solidPixel,
        'the texture\'s middle',
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets(
    'a composition resized while it is previewed is drawn at its new '
    'size by the next frame, of a show and of a play, behind the same texture',
    (WidgetTester tester) async {
      final PreviewScene scene = await PreviewScene.start(GpuChoice.cpuOnly);
      final ItemReference comp = await scene.compositionOf();
      final PreviewController controller = await scene.previewing(
        const Size(1280, 720),
      );
      final int texture = controller.handle.textureId;
      await answered(
        controller.showComp(comp: comp, seconds: 0),
        'the frame shown before the resize',
      );
      expect(controller.handle.pixelSize.value, previewPixels);
      await answered(
        scene.engine.comp.settings(comp: comp, width: 640, height: 360),
        'the composition resized to 640 by 360',
      );
      await answered(
        controller.showComp(comp: comp, seconds: 0),
        'the frame shown after the resize',
      );
      expect(controller.handle.pixelSize.value, const Size(640, 360));

      await answered(
        controller.playComp(
          await scene.figuresOf(comp),
          comp: comp,
          loop: true,
        ),
        'the play started',
      );
      // The listener is on before the resize is asked, and the two are waited for together, so
      // a failure of either reaches the test.
      await Future.wait(<Future<void>>[
        nextChangeOf(
          controller.handle.pixelSize,
          what: 'the preview\'s pixel size, told next',
        ),
        answered(
          scene.engine.comp.settings(comp: comp, width: 160, height: 90),
          'the composition resized to 160 by 90',
        ),
      ]);
      expect(controller.handle.pixelSize.value, const Size(160, 90));
      expect(controller.handle.status.value.error, isNull);
      expect(controller.handle.textureId, texture);
      await answered(controller.stop(), 'the stopped preview');
    },
    timeout: testLimit,
  );
}
