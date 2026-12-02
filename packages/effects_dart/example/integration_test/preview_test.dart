// The typed preview of a composition on a device, against a real engine: a composition of a known colour read from
// the texture and from a transparent frame at the texture's size, every argument of a play, what a preview refuses,
// and a composition resized while it is previewed. Nothing in this file asks which platform it runs on.

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/engine_platforms.dart' show effectsNoun;
import 'package:effects_dart/src/state/reply_parsers.dart';
import 'package:effects_dart/src/state/reply_value.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'engine_questions.dart';
import 'support.dart';

/// The size of the compositions these tests make, in which a solid of half the size lies in the middle.
const int width = 320;
const int height = 180;

/// What the solid is, as the engine is asked for it, and as a pixel of it reads back.
const HexColor solid = HexColor('#2060c0');
const Pixel solidPixel = (b: 0xc0, g: 0x60, r: 0x20, a: 0xff);
const Pixel nothing = (b: 0, g: 0, r: 0, a: 0);

/// How far a channel may be from the one expected: the engine's colour handling and the rounding of a premultiplied
/// byte.
const int tolerance = 3;

void expectPixel(Pixel pixel, Pixel expected, String what) {
  for (final (int channel, int wanted) in <(int, int)>[
    (pixel.b, expected.b),
    (pixel.g, expected.g),
    (pixel.r, expected.r),
    (pixel.a, expected.a),
  ]) {
    expect(channel, closeTo(wanted, tolerance), reason: '$what: $pixel');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late EffectsEngine engine;
  late CraftEngine core;

  Future<void> start(GpuChoice gpu) async {
    engine = await EffectsEngine.start(gpu: gpu);
    addTearDown(engine.shutDown);
    core = (await CraftEngine.running(noun: effectsNoun)).single;
  }

  Future<PreviewController> previewing([
    Size pixels = const Size(320, 180),
  ]) async {
    final PreviewController controller = await engine.startPreview(
      pixelSize: pixels,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<ItemReference> compositionOf({int seconds = 3}) =>
      makeSolidComposition(
        engine,
        seconds,
        width: width,
        height: height,
        color: solid,
        solidWidth: width ~/ 2,
        solidHeight: height ~/ 2,
      );

  /// What the texture shows in its middle and in its corner, stretched over the screen and read back with Flutter's
  /// own capture once a frame put into it has had time to reach the screen.
  Future<({Pixel middle, Pixel corner})> textureOf(
    WidgetTester tester,
    PreviewController controller,
  ) async {
    await tester.pumpWidget(
      Texture(
        textureId: controller.handle.textureId,
        filterQuality: FilterQuality.none,
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));
    final ui.Image screen = await captureImage(
      tester.element(find.byType(Texture)),
    );
    try {
      final FrameData read = await readBack(screen);
      return (
        middle: pixelOf(read, read.width ~/ 2, read.height ~/ 2),
        corner: pixelOf(read, 2, 2),
      );
    } finally {
      screen.dispose();
    }
  }

  /// The composition's own figures, as the document's `settings` slice reads them.
  Future<CompositionState> figuresOf(ItemReference comp) async {
    final Object? reply = await askTool(
      core.mcp,
      EngineTools.getComp,
      <String, Object?>{'comp': comp.toJson()},
    );
    return readComposition(ReplyValue(EngineTools.getComp, reply)).settings;
  }

  for (final GpuChoice gpu in GpuChoice.values) {
    testWidgets(
      'a composition of a known colour is that colour, with nothing '
      'around it, in the texture and in a transparent frame at the texture\'s '
      'size, with the engine\'s GPU ${gpu.name}',
      (WidgetTester tester) async {
        await start(gpu);
        final ItemReference comp = await compositionOf();
        final PreviewController controller = await previewing();
        final PreviewShown? shown = await controller.showComp(
          comp: comp,
          seconds: 0.5,
        );
        expect(shown?.seconds, 0.5);
        final Size pixels = controller.handle.pixelSize.value;
        expect(pixels, const Size(320, 180));

        final ({Pixel middle, Pixel corner}) texture = await textureOf(
          tester,
          controller,
        );
        expectPixel(texture.middle, solidPixel, 'the texture\'s middle');
        expectPixel(texture.corner, nothing, 'the texture\'s corner');

        final FrameData frame = await engine.frameBytes(
          comp: comp,
          time: 0.5,
          maxSide: pixels.width.round(),
          transparent: true,
        );
        expect((frame.width, frame.height), (width, height));
        final Pixel middle = pixelOf(frame, width ~/ 2, height ~/ 2);
        expectPixel(middle, solidPixel, 'the frame\'s middle');
        expectPixel(pixelOf(frame, 2, 2), nothing, 'the frame\'s corner');
        expectPixel(texture.middle, middle, 'the texture beside the frame');
      },
    );
  }

  testWidgets('the active composition is previewed when none is named, by a '
      'controller the core made of the same engine too', (
    WidgetTester tester,
  ) async {
    await start(GpuChoice.cpuOnly);
    await compositionOf();
    final PreviewController controller = await PreviewController.create(
      core,
      pixelSize: const Size(320, 180),
    );
    addTearDown(controller.dispose);
    await controller.showComp(seconds: 0);
    expectPixel(
      (await textureOf(tester, controller)).middle,
      solidPixel,
      'the texture\'s middle',
    );
  });

  testWidgets('a play takes its frame rate and, for a loop, its end from the '
      'composition, as the engine answers them', (WidgetTester tester) async {
    await start(GpuChoice.cpuOnly);
    // The engine's 23.976 is 24000 / 1001, whose frames start on a whole tick.
    for (final (num rate, double expected) in <(num, double)>[
      (30, 30),
      (23.976, 24000 / 1001),
    ]) {
      final ItemReference comp = await compositionOf(seconds: 4);
      await engine.comp.settings(comp: comp, frameRate: rate);
      final CompositionState figures = await figuresOf(comp);
      expect(figures.frameRate, expected);
      final PreviewController controller = await previewing();
      final PreviewPlayback playback = await controller.playComp(
        figures,
        comp: comp,
        loop: true,
      );
      expect(playback.framesPerSecond, figures.frameRate);
      expect(playback.until, figures.duration);
      expect(playback.until, 4);
      expect(playback.loop, isTrue);
      expect((playback.from, playback.rate), (0, 1));
      await controller.stop();
      await controller.dispose();
    }
  });

  testWidgets('a loop that plays backwards and names no end fills 0, and shows '
      'the start again once it has reached it', (WidgetTester tester) async {
    await start(GpuChoice.cpuOnly);
    final ItemReference comp = await compositionOf();
    // The solid fades up through the composition's first two seconds, so a drawn picture says what
    // time it was drawn at: a picture left stale from another time fails a pixel comparison, and
    // nothing that only reads the reported times could hide behind a picture that never changed.
    for (final (double at, int opacity) in <(double, int)>[(0, 0), (2, 100)]) {
      await engine.set(
        path: 'transform/opacity',
        layer: const ItemReference.index(1),
        comp: comp,
        value: opacity,
        time: at,
      );
    }
    final CompositionState figures = await figuresOf(comp);
    final PreviewController controller = await previewing();

    // The engine's own frame of this composition at [seconds], at the preview's size.
    Future<FrameData> frameAt(double seconds) => engine.frameBytes(
      comp: comp,
      time: seconds,
      maxSide: width,
      transparent: true,
    );

    // The start first: the very second the loop plays from, drawn at rest and read back from the
    // texture against the engine's frame of that same second.
    final PreviewShown? atStart = await controller.showComp(
      comp: comp,
      seconds: figures.duration,
    );
    expect(atStart?.seconds, figures.duration);
    final Pixel drawnAtStart = (await textureOf(tester, controller)).middle;
    expectPixel(
      drawnAtStart,
      pixelOf(await frameAt(figures.duration), width ~/ 2, height ~/ 2),
      'the picture drawn at the start',
    );

    final List<double> reported = <double>[];
    controller.handle.shown.addListener(() {
      if (controller.handle.shown.value case final PreviewShown shown) {
        reported.add(shown.seconds);
      }
    });
    final PreviewPlayback loop = await controller.playComp(
      figures,
      comp: comp,
      from: 3,
      rate: -1,
      loop: true,
    );
    expect(loop.until, 0, reason: 'the filled end of a backwards loop');
    // Three seconds down to the filled end and back past the halfway mark,
    // with a little room for the frames either side of them.
    await Future<void>.delayed(const Duration(milliseconds: 6500));
    final PreviewShown? last = await controller.stop();
    expect(reported.first, 3, reason: 'the start is shown first');
    // The wrap turns back at the filled end, so the lowest frame drawn is 0
    // or the one just after it: however near, the play reached the end.
    final double lowest = reported.reduce(
      (double a, double b) => a < b ? a : b,
    );
    expect(lowest, lessThan(1 / 15), reason: 'it reaches the filled end of 0');
    expect(
      reported.lastIndexOf(lowest),
      lessThan(reported.length - 1),
      reason: 'it does not stand at the end as a play that never ended',
    );
    expect(reported.last, greaterThan(2), reason: 'the start shows again');
    expect(
      last?.seconds,
      reported.last,
      reason: 'what it stopped on was drawn',
    );

    // And the second it stopped on, pinned by stopping, is read back the same way: the texture now
    // holds, to the pixel, what the engine draws at the second the play says it showed — not a
    // picture some frame before the wrap left there.
    final Pixel drawnAfterWrap = (await textureOf(tester, controller)).middle;
    expectPixel(
      drawnAfterWrap,
      pixelOf(await frameAt(last!.seconds), width ~/ 2, height ~/ 2),
      'the picture drawn after the wrap',
    );
  });

  testWidgets('a play is of the composition, the start, the speed and the end '
      'it names, and reports what it shows only when it is asked to', (
    WidgetTester tester,
  ) async {
    await start(GpuChoice.cpuOnly);
    final ItemReference named = await compositionOf();
    final CompositionState figures = await figuresOf(named);
    // The active composition holds nothing, so a play of it would show nothing.
    await engine.comp.new_(
      name: 'Active',
      width: width,
      height: height,
      frameRate: 30,
      duration: 3,
    );
    final PreviewController controller = await previewing();
    final List<double> reported = <double>[];
    controller.handle.shown.addListener(() {
      if (controller.handle.shown.value case final PreviewShown shown) {
        reported.add(shown.seconds);
      }
    });

    final PreviewPlayback quiet = await controller.playComp(
      figures,
      comp: named,
      from: 1.5,
      rate: 2,
      until: 2,
      reportShown: false,
    );
    expect(
      (quiet.from, quiet.rate, quiet.until, quiet.loop),
      (1.5, 2, 2, false),
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(reported, isEmpty);
    expect(
      (await controller.stop())?.seconds,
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
    final PreviewPlayback told = await controller.playComp(
      figures,
      comp: named,
      from: 2.5,
      rate: 0.5,
    );
    expect((told.from, told.rate, told.until), (2.5, 0.5, null));
    await Future<void>.delayed(const Duration(seconds: 1));
    final double last = (await controller.stop())!.seconds;
    final double longest = playing.elapsedMicroseconds / 1000000;
    expect(reported.first, 2.5);
    expect(reported, isNot(contains(1)), reason: 'the play before is over');
    // A second at half the speed is half a second of the composition, with no end to stay at.
    expect(last, inInclusiveRange(2.8, 2.5 + longest / 2));
  });

  testWidgets('a frame before a composition\'s start or at its end is drawn '
      'and holds nothing, as the engine\'s own frame there', (
    WidgetTester tester,
  ) async {
    await start(GpuChoice.cpuOnly);
    final ItemReference comp = await compositionOf();
    final CompositionState figures = await figuresOf(comp);
    final PreviewController controller = await previewing();
    for (final (double seconds, Pixel holds) in <(double, Pixel)>[
      (-0.5, nothing),
      (0, solidPixel),
      (figures.duration - 1 / figures.frameRate, solidPixel),
      (figures.duration, nothing),
      (figures.duration + 60, nothing),
    ]) {
      final PreviewShown? shown = await controller.showComp(
        comp: comp,
        seconds: seconds,
      );
      expect(shown?.seconds, seconds);
      expectPixel(
        (await textureOf(tester, controller)).middle,
        holds,
        'the texture\'s middle at $seconds s',
      );
      final FrameData frame = await engine.frameBytes(
        comp: comp,
        time: seconds,
        transparent: true,
      );
      expectPixel(
        pixelOf(frame, width ~/ 2, height ~/ 2),
        holds,
        'the frame\'s middle at $seconds s',
      );
    }
  });

  testWidgets('what names no composition, and a source or a time that is no '
      'request, is the typed failure of its call, and the preview draws on', (
    WidgetTester tester,
  ) async {
    await start(GpuChoice.cpuOnly);
    final ItemReference comp = await compositionOf();
    final CompositionState figures = await figuresOf(comp);
    // Every item of the project that is no composition, the solid's own among them.
    final Object? project = await askTool(core.mcp, EngineTools.getProject);
    final List<int> others = <int>[
      for (final Object? item
          in ((project! as Map<String, Object?>)['items']! as List<Object?>))
        if (item case {'id': final num id} when id != comp.toJson()) id.toInt(),
    ];
    expect(others, isNotEmpty);
    final PreviewController controller = await previewing();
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

    await controller.showComp(comp: comp, seconds: 0);
    // A show answers as it starts: the first frame's ready is told when it is told. Let it arrive
    // before the refusals — its own change of state landing among them could otherwise be read
    // as a refusal having changed the preview.
    for (
      int wait = 0;
      controller.handle.status.value.state != PreviewState.ready && wait < 100;
      wait++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(
      controller.handle.status.value.state,
      PreviewState.ready,
      reason: 'the shown composition draws',
    );
    for (final ItemReference none in <ItemReference>[
      const ItemReference.id(9999),
      const ItemReference.name('no such composition'),
      for (final int id in others) ItemReference.id(id),
    ]) {
      await refuses<NotFoundException>(
        () => controller.showComp(comp: none, seconds: 0),
        'no composition',
      );
      await refuses<NotFoundException>(
        () => controller.playComp(figures, comp: none),
        'no composition',
      );
    }
    for (final double seconds in <double>[
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      await refuses<InvalidParamsException>(
        () => controller.showComp(comp: comp, seconds: seconds),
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
        () => controller.show(source, seconds: 0),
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
        () => controller.show(text(source), seconds: 0),
        '',
      );
    }
    // And what the core's own writer writes reaches the engine, however deep, which answers for what it holds.
    await refuses<InvalidParamsException>(
      () => controller.show(
        PreviewSource(
          encodeJson(jsonDecode(nested(100)) as Map<String, Object?>),
        ),
        seconds: 0,
      ),
      'unknown parameter(s) `more`',
    );
    await refuses<NotFoundException>(
      () => controller.show(text(r'{"comp":"\ud83d\ude00"}'), seconds: 0),
      'no composition "\u{1F600}"',
    );
    await refuses<NotFoundException>(
      () => controller.show(text('{"comp":12345678901234567890}'), seconds: 0),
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
        (await controller.show(text(source), seconds: 0.5))?.seconds,
        0.5,
        reason: source,
      );
      expect(controller.handle.pixelSize.value, const Size(320, 180));
    }
    await refuses<InvalidParamsException>(
      () => controller.show(
        PreviewSource(encodeJson(<String, Object?>{'comp': comp, 'zoom': 2})),
        seconds: 0,
      ),
      'zoom',
    );
    expect(
      (await controller.showComp(comp: comp, seconds: 1))?.seconds,
      1,
      reason: 'the preview draws on',
    );
    expectPixel(
      (await textureOf(tester, controller)).middle,
      solidPixel,
      'the texture\'s middle',
    );
  });

  testWidgets(
    'a composition resized while it is previewed is drawn at its new '
    'size by the next frame, of a show and of a play, behind the same texture',
    (WidgetTester tester) async {
      await start(GpuChoice.cpuOnly);
      final ItemReference comp = await compositionOf();
      final PreviewController controller = await previewing(
        const Size(1280, 720),
      );
      final int texture = controller.handle.textureId;
      await controller.showComp(comp: comp, seconds: 0);
      expect(controller.handle.pixelSize.value, const Size(320, 180));
      await engine.comp.settings(comp: comp, width: 640, height: 360);
      await controller.showComp(comp: comp, seconds: 0);
      expect(controller.handle.pixelSize.value, const Size(640, 360));

      await controller.playComp(await figuresOf(comp), comp: comp, loop: true);
      final Future<void> resized = nextChangeOf(controller.handle.pixelSize);
      await engine.comp.settings(comp: comp, width: 160, height: 90);
      await resized;
      expect(controller.handle.pixelSize.value, const Size(160, 90));
      expect(controller.handle.status.value.error, isNull);
      expect(controller.handle.textureId, texture);
      await controller.stop();
    },
  );
}
