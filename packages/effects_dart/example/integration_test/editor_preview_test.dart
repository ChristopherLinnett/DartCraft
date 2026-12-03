// The editor's live preview on a device: the picture it shows, what a scrub of its bar and a play
// put into its texture, and its following what other parts of the editor change — a property and a
// keyframe in the inspector, a text and a template control — each read back from the preview's own
// texture and held to the frame the engine draws at the texture's size.
//
// Nothing in this file asks which platform it runs on.

import 'dart:io';
import 'dart:math' show max, min;
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/editor_app.dart';
import 'package:effects_dart_example/editor/inspector/property_row.dart'
    show PropertyView;
import 'package:effects_dart_example/editor/text/apply_field.dart'
    show ApplyField;
import 'package:effects_dart_example/editor/text/template_card.dart'
    show TemplateInstanceCard;
import 'package:effects_dart_example/editor/text/text_layers.dart' show TextRow;
import 'package:effects_dart_example/editor/text/template_offers.dart'
    show cardName;
import 'package:effects_dart_example/editor/timeline/playhead.dart'
    show PlayheadLine;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_steps.dart';
import 'support.dart' show Pixel, pixelOf, readBack;

/// The figures of the composition this file makes.
const int width = 640;
const int height = 360;
const double frameRate = 30;
const double duration = 4;

/// The second of the last frame, where a play ends and stands.
const double lastFrame = duration - 1 / frameRate;

/// The path of a layer's opacity.
const String opacityPath = 'transform/opacity';

/// The path of a layer's position.
const String positionPath = 'transform/position';

/// The edge of the scrub bar that says no place, in the bar's own points.
const double barEdge = 8;

/// How far a channel of the texture may stand outside what the engine's frame holds about the same
/// place. Every read of this file came out exact on an iOS simulator and on an Android emulator of
/// API 34, at the flat colours and at the card's text alike; two is room for a platform whose
/// texture path rounds a channel, and what this file's checks turn on — a frame for another, a
/// bar's red on a blue — moves channels by tens.
const int tolerance = 2;

/// The places along the texture's middle row a read of a play's picture takes.
const int rowPlaces = 16;

/// How far the document's playhead may be from a place the bar put it: under half a frame, so
/// the place is the frame it names and no other.
const double placeTolerance = 0.5 / frameRate;

/// How far the bar's words may stand from the time they tell: they tell it to the hundredth of a
/// second.
const double barRounding = 0.006;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  late Directory projects;
  setUp(() {
    scratch = Directory.systemTemp.createTempSync('editor-preview-');
    projects = Directory('${scratch.path}/projects');
  });
  tearDown(() => scratch.deleteSync(recursive: true));

  boundedTestWidgets('the preview shows the composition, a scrub and a play move the playhead and '
      'change the picture, and the preview follows what the inspector and the text '
      'pane change, each as the engine draws it', (WidgetTester tester) async {
    await mountFrame(
      tester,
      const SizedBox(),
      'the frame that clears what an earlier test drew',
    );
    await mountFrame(
      tester,
      EditorApp(
        environment: Future<EditorEnvironment>.value(
          EditorEnvironment(store: ProjectStore(projects)),
        ),
      ),
      'the editor laid out on the screen, its first frame drawn',
    );
    await until(tester, find.text('New project'));
    await makeProject(tester, 'Show');

    // The composition: a full-size background, whose opacity is what the inspector edits, and a
    // bar that walks the whole frame over its length, so the picture of the composition is never
    // the same twice and never empty.
    final EffectsDocument document = (await answered(
      EffectsDocument.running(),
      'the running documents',
    )).single;
    final EffectsEngine engine = document.engine;
    final Object? mainReply = await answered(
      engine.comp.new_(
        name: 'Main',
        width: width,
        height: height,
        frameRate: frameRate,
        duration: duration,
      ),
      'the made composition',
    );
    final int main = (((mainReply! as Map<String, Object?>)['comp'])! as num)
        .toInt();
    final ItemReference mainComp = ItemReference.id(main);
    await answered(
      engine.layer.newSolid(name: 'Base', color: const RgbColor(0.1, 0.4, 0.2)),
      'the base solid',
    );
    final Object? backReply = await answered(
      engine.layer.newSolid(
        name: 'Back',
        color: const RgbColor(0.1, 0.25, 0.55),
      ),
      'the background solid',
    );
    final int background =
        (((backReply! as Map<String, Object?>)['layer'])! as num).toInt();
    final Object? walkerReply = await answered(
      engine.layer.newSolid(
        name: 'Walker',
        color: const RgbColor(0.85, 0.1, 0.1),
        width: 160,
        height: height,
      ),
      'the walking bar',
    );
    final int walker =
        (((walkerReply! as Map<String, Object?>)['layer'])! as num).toInt();
    await answered(
      engine.prop.addKey(
        layer: walker,
        path: positionPath,
        time: 0,
        value: <double>[-120, height / 2],
      ),
      'the walking bar\'s first key',
    );
    await answered(
      engine.prop.addKey(
        layer: walker,
        path: positionPath,
        time: lastFrame,
        value: <double>[width + 120, height / 2],
      ),
      'the walking bar\'s last key',
    );
    await answered(document.refresh(), 'the refreshed document');

    final Finder texture = find.byType(Texture);
    final Finder scrubBar = find.byKey(const Key('preview-scrub'));
    final Finder playButton = find.byKey(const Key('preview-play'));

    /// The icon the play button itself shows: the timeline may show its own play or pause
    /// beside it, and this asks only of the bar's.
    Finder playIcon(IconData icon) =>
        find.descendant(of: playButton, matching: find.byIcon(icon));
    await waitFor(tester, () => texture.evaluate().isNotEmpty, 'the preview');
    await until(tester, scrubBar);

    /// The frame the engine draws of [comp] at [seconds], at the composition's own size.
    Future<FrameData> engineFrame(double seconds, {int? comp}) => answered(
      engine.frameBytes(comp: ItemReference.id(comp ?? main), time: seconds),
      'the engine\'s frame at $seconds s',
    );

    /// The middle pixel of the engine's frame of [comp] at [seconds].
    Future<Pixel> engineMiddle(double seconds, {int? comp}) async {
      final FrameData frame = await engineFrame(seconds, comp: comp);
      return pixelOf(frame, frame.width ~/ 2, frame.height ~/ 2);
    }

    /// What [look] reads of the preview's texture as it shows now, read back off the screen.
    Future<T> onScreen<T>(T Function(FrameData read) look) async {
      final ui.Image screen = await answered(
        captureImage(tester.element(texture)),
        'the screen, captured',
        endLate: (ui.Image late) => late.dispose(),
      );
      try {
        return look(await readBack(screen));
      } finally {
        screen.dispose();
      }
    }

    /// The texture's middle row as it shows now, at [rowPlaces] places along it.
    Future<List<Pixel>> middleRow() => onScreen(
      (FrameData read) => <Pixel>[
        for (int place = 0; place < rowPlaces; place++)
          pixelOf(
            read,
            (read.width * (place + 0.5) / rowPlaces).floor(),
            read.height ~/ 2,
          ),
      ],
    );

    /// Whether every channel of [pixel] is between the [least] and the [most] of it, give or take
    /// the [tolerance].
    bool within(Pixel pixel, Pixel least, Pixel most) =>
        pixel.r >= least.r - tolerance &&
        pixel.r <= most.r + tolerance &&
        pixel.g >= least.g - tolerance &&
        pixel.g <= most.g + tolerance &&
        pixel.b >= least.b - tolerance &&
        pixel.b <= most.b + tolerance &&
        pixel.a >= least.a - tolerance &&
        pixel.a <= most.a + tolerance;

    bool alike(Pixel one, Pixel other) => within(one, other, other);

    /// The least and the most of each channel [frame] holds within [reach] pixels of its middle.
    (Pixel, Pixel) aroundMiddle(FrameData frame, int reach) {
      final List<Pixel> near = <Pixel>[
        for (int down = -reach; down <= reach; down++)
          for (int across = -reach; across <= reach; across++)
            pixelOf(frame, frame.width ~/ 2 + across, frame.height ~/ 2 + down),
      ];
      Pixel each(int Function(int, int) pick) => (
        b: near.map((Pixel pixel) => pixel.b).reduce(pick),
        g: near.map((Pixel pixel) => pixel.g).reduce(pick),
        r: near.map((Pixel pixel) => pixel.r).reduce(pick),
        a: near.map((Pixel pixel) => pixel.a).reduce(pick),
      );
      return (each(min), each(max));
    }

    /// Waits until the texture shows the frame the engine draws of [comp] at [seconds], at the
    /// composition's own size: the middle of the screen's capture of the texture is within what
    /// the frame holds about its middle. A pixel of the capture blends what the screen drew across
    /// its breadth, which blended the texture across as much again, so it is read against the
    /// frame two such breadths either way: where the frame is flat that is its one colour, and by
    /// an edge, as a card's text beside its middle, it is any blend of the two sides.
    Future<void> textureShows(double seconds, {int? comp}) {
      String last = 'nothing seen yet';
      return pumpUntil(
        tester,
        () async {
          final (Pixel shown, int breadth) = await onScreen(
            (FrameData read) =>
                (pixelOf(read, read.width ~/ 2, read.height ~/ 2), read.width),
          );
          final FrameData frame = await engineFrame(seconds, comp: comp);
          final (Pixel least, Pixel most) = aroundMiddle(
            frame,
            2 * (frame.width / breadth).ceil(),
          );
          last = 'the texture $shown against the engine from $least to $most';
          return within(shown, least, most);
        },
        'the texture showing $seconds s',
        standsAt: () => last,
      );
    }

    /// The seconds the bar's text says the playhead stands at.
    double shownTime() => double.parse(
      tester
          .widget<Text>(find.byKey(const Key('preview-time')))
          .data!
          .split(' ')[0],
    );

    /// The seconds the bar's text says the composition runs to.
    double shownLength() => double.parse(
      tester
          .widget<Text>(find.byKey(const Key('preview-time')))
          .data!
          .split(' / ')[1]
          .split(' ')[0],
    );

    final Rect barRect = tester.getRect(scrubBar);

    /// The point along the bar that says [seconds] of a composition [within] seconds long: the
    /// bar's own arithmetic.
    Offset alongBar(double seconds, double within) => Offset(
      barRect.left +
          barEdge +
          (barRect.width - 2 * barEdge) * (seconds / within),
      barRect.center.dy,
    );

    /// The seconds the document's playhead stands at in the composition this file makes.
    double documentAt() => document.playhead.value?.secondsOf(main) ?? -1;

    /// Whether the play button shows [icon] and may be pressed: a play holds the project's turn
    /// until the document has read where it left the playhead, and play is offered only then.
    bool offered(IconData icon) =>
        playIcon(icon).evaluate().isNotEmpty &&
        tester.widget<IconButton>(playButton).onPressed != null;

    /// Waits until the project's turn is free, as play being offered says: a scrub holds it until
    /// the document has read where it left the playhead, and the bar takes no finger meanwhile.
    Future<void> turnFree() => waitFor(
      tester,
      () => offered(Icons.play_arrow),
      'the project\'s turn, free again',
    );

    /// Drags the bar from its start to [seconds], pausing [pause] between the moves: nothing
    /// settles in between, so every place the finger passes is asked as it passes.
    Future<void> scrubTo(
      double seconds,
      double within, {
      Duration pause = const Duration(milliseconds: 50),
    }) async {
      await tester.ensureVisible(scrubBar);
      await settleFrames(tester, 'the bar, scrolled into view');
      await turnFree();
      final TestGesture finger = await tester.startGesture(
        alongBar(within * 0.05, within),
      );
      for (final double passing in <double>[
        within * 0.2,
        within * 0.4,
        seconds,
      ]) {
        await finger.moveTo(alongBar(passing, within));
        await pumpFrame(tester, 'the finger at $passing s', after: pause);
      }
      await finger.up();
    }

    // The texture is the composition's own shape, and says the frame it stands on.
    final Size textureSize = tester.getSize(texture);
    expect(
      textureSize.width / textureSize.height,
      closeTo(width / height, 0.01),
      reason: 'the preview keeps the composition aspect',
    );
    expect(
      find.text('0.00 s / ${duration.toStringAsFixed(2)} s'),
      findsOneWidget,
    );
    expect(playIcon(Icons.play_arrow), findsOneWidget);

    // The two times these tests scrub to draw different pictures: the bar walks across the
    // middle between them, so what changes is what the texture will be seen to change to.
    expect(
      alike(await engineMiddle(1.2), await engineMiddle(2)),
      isFalse,
      reason: 'the composition the preview shows changes over its length',
    );

    // A scrub of the bar: the picture moves where the finger puts it and the time of it says
    // so, and however fast the finger goes over the places between, the newest is what stands
    // there in the end.
    await scrubTo(1.2, duration);
    await textureShows(1.2);
    await waitFor(
      tester,
      () => find
          .text('1.20 s / ${duration.toStringAsFixed(2)} s')
          .evaluate()
          .isNotEmpty,
      'the bar reading 1.2 s',
    );
    await scrubTo(2, duration);
    await textureShows(2);
    await turnFree();
    final TestGesture fast = await tester.startGesture(
      alongBar(duration * 0.05, duration),
    );
    for (final double passing in <double>[
      duration * 0.8,
      duration * 0.15,
      duration * 0.65,
      2.1,
    ]) {
      await fast.moveTo(alongBar(passing, duration));
      await pumpFrame(
        tester,
        'the fast finger at $passing s',
        after: const Duration(milliseconds: 16),
      );
    }
    await fast.up();
    // The picture's middle is the walking bar's at 2 s and at 2.1 s alike, so where the scrub left
    // the playhead is read where the editor holds it: the bar's words and the document's playhead,
    // which a place the finger passed on its way would not be.
    await waitFor(
      tester,
      () => find
          .text('2.10 s / ${duration.toStringAsFixed(2)} s')
          .evaluate()
          .isNotEmpty,
      'the bar reading 2.1 s',
    );
    await waitFor(
      tester,
      () => (documentAt() - 2.1).abs() < placeTolerance,
      'the document\'s playhead at 2.1 s',
    );
    await textureShows(2.1);

    // A play: the playhead of the timeline moves with it, a pause stops the picture there,
    // and a play again runs to the last frame and stands aside there by itself.
    await tester.tap(find.widgetWithText(Tab, 'Timeline'));
    await settleFrames(tester, 'the timeline, opened');
    await until(tester, find.byType(PlayheadLine));
    final double playheadAt = tester.getCenter(find.byType(PlayheadLine)).dx;

    await tester.ensureVisible(playButton);
    await turnFree();
    await tester.tap(playButton);
    await waitFor(
      tester,
      () => tester.getCenter(find.byType(PlayheadLine)).dx > playheadAt + 1,
      'the timeline playhead moving with the play',
    );
    expect(playIcon(Icons.pause), findsOneWidget);
    // While the play runs its picture moves: the texture read again, a moment later, is another.
    final List<Pixel> playing = await middleRow();
    await pumpUntil(tester, () async {
      expect(
        playIcon(Icons.pause),
        findsOneWidget,
        reason: 'the play runs on while its picture is read',
      );
      final List<Pixel> now = await middleRow();
      return <int>[
        for (int place = 0; place < rowPlaces; place++)
          if (!alike(now[place], playing[place])) place,
      ].isNotEmpty;
    }, 'the picture moving while the play runs');
    await tester.tap(playButton);
    await waitFor(
      tester,
      () => offered(Icons.play_arrow),
      'the play offered again after the pause',
    );
    // The pause has left the playhead where the picture stands, and the document has read it.
    final double paused = documentAt();
    expect(shownTime(), closeTo(paused, barRounding));
    expect(
      tester.getCenter(find.byType(PlayheadLine)).dx,
      greaterThan(playheadAt),
      reason: 'the timeline playhead stopped where the pause left it',
    );
    await textureShows(paused);

    await tester.tap(playButton);
    // The play's clock stands at its end, the last frame itself, and the bar says so to its last
    // hundredth: a play that stopped a frame short reads another.
    await waitFor(
      tester,
      () => (shownTime() - lastFrame).abs() < barRounding,
      'the bar reading the last frame',
    );
    await waitFor(
      tester,
      () => offered(Icons.play_arrow),
      'the play standing at the last frame, and offered again',
    );
    expect(
      shownTime(),
      closeTo(lastFrame, barRounding),
      reason: 'the play stood on the last frame',
    );
    await textureShows(shownTime());

    // The inspector: a property changed and a keyframe added, each read back from the
    // preview's own texture, at the playhead, without anyone asking the preview to look.
    await tester.tap(find.widgetWithText(Tab, 'Inspector'));
    await settleFrames(tester, 'the inspector, opened');
    await answered(
      engine.layer.select(layers: <int>[background]),
      'the background, selected',
    );
    await answered(document.refresh(), 'the refreshed document');
    final Finder opacityRow = find.byWidgetPredicate(
      (Widget widget) =>
          widget is PropertyView && widget.node.path == opacityPath,
    );
    await until(tester, opacityRow);

    final FrameData before = await engineFrame(lastFrame);
    await tester.ensureVisible(opacityRow);
    await settleFrames(tester, 'the opacity row, scrolled into view');
    await tester.tap(opacityRow);
    await until(tester, find.text('Set'));
    write(tester, '35');
    await tester.tap(find.text('Set'));
    await waitFor(
      tester,
      () => find.byType(BottomSheet).evaluate().isEmpty,
      'the sheet that closes',
    );
    final FrameData after = await engineFrame(lastFrame);
    expect(
      alike(
        pixelOf(before, before.width ~/ 2, before.height ~/ 2),
        pixelOf(after, after.width ~/ 2, after.height ~/ 2),
      ),
      isFalse,
      reason: 'the property the inspector changed moved the engine\'s frame',
    );
    await textureShows(lastFrame);

    await scrubTo(1.2, duration);
    await textureShows(1.2);
    final Finder addKey = find.descendant(
      of: opacityRow,
      matching: find.byTooltip('Add keyframe at the playhead'),
    );
    await tester.ensureVisible(addKey);
    await settleFrames(tester, 'the keyframe button, scrolled into view');
    await turnFree();
    await tester.tap(addKey);
    await pumpUntil(tester, () async {
      final List<Object?> keys =
          (await answered(
                engine.get(
                  path: opacityPath,
                  layer: ItemReference.id(background),
                  comp: mainComp,
                ),
                'the opacity\'s keys',
              ))['keys']!
              as List<Object?>;
      return keys.any(
        (Object? key) =>
            ((((key! as Map<String, Object?>)['compTime']!) as num).toDouble() -
                    1.2)
                .abs() <
            1 / frameRate,
      );
    }, 'the keyframe at the playhead');
    await textureShows(1.2);

    // The text pane: a text added and written, and the carried card's control filled, each
    // read back the same way, and the preview following the composition the card makes active.
    await tester.tap(find.widgetWithText(Tab, 'Text'));
    await settleFrames(tester, 'the text pane, opened');
    await until(tester, find.text('Add text'));
    await tester.tap(find.text('Add text'));
    final Finder words = find.descendant(
      of: find.byType(TextRow),
      matching: find.byType(TextField),
    );
    await until(tester, words);
    tester.widget<TextField>(words).controller!.text = 'Curtis';
    final Finder check = find.widgetWithIcon(IconButton, Icons.check);
    await waitFor(
      tester,
      () =>
          check.evaluate().isNotEmpty &&
          tester.widget<IconButton>(check).onPressed != null,
      'the check of the writing',
    );
    await tester.ensureVisible(check);
    await settleFrames(tester, 'the check, scrolled into view');
    await tester.tap(check);
    await pumpFrame(tester, 'the frame after the writing');
    await textureShows(1.2);

    await until(tester, find.text(cardName));
    final Finder openCard = find.widgetWithText(TextButton, 'Open');
    await tester.ensureVisible(openCard);
    await settleFrames(tester, 'the card\'s Open, scrolled into view');
    await tester.tap(openCard);
    await until(
      tester,
      find.descendant(
        of: find.byType(TemplateInstanceCard),
        matching: find.byType(ApplyField),
      ),
    );

    // The card's composition is the one open now, and the preview followed it: its shape is
    // the card's own, and it draws what the engine draws of it at the place the bar says.
    late int cardComp;
    await pumpUntil(tester, () async {
      final int? active = document.activeComposition.value?.active;
      if (active == null || active == main) return false;
      final FrameData card = await engineFrame(0, comp: active);
      final Size shape = tester.getSize(texture);
      if ((shape.width / shape.height - card.width / card.height).abs() >
          0.01) {
        return false;
      }
      cardComp = active;
      return true;
    }, 'the preview following the card\'s composition');
    final double cardLength = shownLength();
    await scrubTo(cardLength * 0.3, cardLength);
    final double cardAt = shownTime();
    await textureShows(cardAt, comp: cardComp);

    final Finder nameField = find.descendant(
      of: find.byKey(const ValueKey<String>('Name')),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(nameField);
    await settleFrames(tester, 'the name field, scrolled into view');
    tester.widget<TextField>(nameField).controller!.text = 'Curtis';
    final Finder writeName = find.descendant(
      of: find.byKey(const ValueKey<String>('Name')),
      matching: find.byType(IconButton),
    );
    await waitFor(
      tester,
      () =>
          writeName.evaluate().isNotEmpty &&
          tester.widget<IconButton>(writeName).onPressed != null,
      'the writing of the card\'s name',
    );
    await tester.tap(writeName);
    await pumpFrame(tester, 'the frame after the name was written');
    await textureShows(shownTime(), comp: cardComp);
  });
}
