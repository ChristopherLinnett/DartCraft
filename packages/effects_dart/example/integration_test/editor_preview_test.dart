// The editor's live preview on a device: the picture it shows, what a scrub of its bar and a play
// put into its texture, and its following what other parts of the editor change — a property and a
// keyframe in the inspector, a text and a template control — each read back from the preview's own
// texture and held to the frame the engine draws at the texture's size.
//
// Nothing in this file asks which platform it runs on.

import 'dart:io';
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
import 'package:material_ui/material_ui.dart';

import 'editor_steps.dart';
import 'support.dart' show Pixel, patience, pixelOf, readBack;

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

/// How far a channel may be from the engine's own: the colour handling of the two reads and the
/// rounding of a premultiplied byte. A platform's own texture path rounds a mid-tone's blend a
/// few each way (measured at seven on Android); what this file's checks really turn on — a frame
/// for another, a bar's red on a blue — moves channels by tens, and fails a dozen times over.
const int tolerance = 8;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  late Directory projects;
  setUp(() {
    scratch = Directory.systemTemp.createTempSync('editor-preview-');
    projects = Directory('${scratch.path}/projects');
  });
  tearDown(() => scratch.deleteSync(recursive: true));

  testWidgets('the preview shows the composition, a scrub and a play move the playhead and '
      'change the picture, and the preview follows what the inspector and the text '
      'pane change, each as the engine draws it', (WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      EditorApp(
        environment: Future<EditorEnvironment>.value(
          EditorEnvironment(store: ProjectStore(projects)),
        ),
      ),
    );
    await until(tester, find.text('New project'));
    await makeProject(tester, 'Show');

    // The composition: a full-size background, whose opacity is what the inspector edits, and a
    // bar that walks the whole frame over its length, so the picture of the composition is never
    // the same twice and never empty.
    final EffectsDocument document = (await EffectsDocument.running()).single;
    final EffectsEngine engine = document.engine;
    final Object? mainReply = await engine.comp.new_(
      name: 'Main',
      width: width,
      height: height,
      frameRate: frameRate,
      duration: duration,
    );
    final int main = (((mainReply! as Map<String, Object?>)['comp'])! as num)
        .toInt();
    final ItemReference mainComp = ItemReference.id(main);
    await engine.layer.newSolid(
      name: 'Base',
      color: const RgbColor(0.1, 0.4, 0.2),
    );
    final Object? backReply = await engine.layer.newSolid(
      name: 'Back',
      color: const RgbColor(0.1, 0.25, 0.55),
    );
    final int background =
        (((backReply! as Map<String, Object?>)['layer'])! as num).toInt();
    final Object? walkerReply = await engine.layer.newSolid(
      name: 'Walker',
      color: const RgbColor(0.85, 0.1, 0.1),
      width: 160,
      height: height,
    );
    final int walker =
        (((walkerReply! as Map<String, Object?>)['layer'])! as num).toInt();
    await engine.prop.addKey(
      layer: walker,
      path: positionPath,
      time: 0,
      value: <double>[-120, height / 2],
    );
    await engine.prop.addKey(
      layer: walker,
      path: positionPath,
      time: lastFrame,
      value: <double>[width + 120, height / 2],
    );
    await document.refresh();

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
    Future<FrameData> engineFrame(double seconds, {int? comp}) =>
        engine.frameBytes(
          comp: ItemReference.id(comp ?? main),
          time: seconds,
          maxSide: width,
        );

    /// The middle pixel of the engine's frame of [comp] at [seconds].
    Future<Pixel> engineMiddle(double seconds, {int? comp}) async {
      final FrameData frame = await engineFrame(seconds, comp: comp);
      return pixelOf(frame, frame.width ~/ 2, frame.height ~/ 2);
    }

    /// The middle pixel of what the preview's texture shows, read off the screen.
    Future<Pixel> shown() async {
      final ui.Image screen = await captureImage(tester.element(texture));
      try {
        final FrameData read = await readBack(screen);
        return pixelOf(read, read.width ~/ 2, read.height ~/ 2);
      } finally {
        screen.dispose();
      }
    }

    bool alike(Pixel one, Pixel other) =>
        (one.r - other.r).abs() <= tolerance &&
        (one.g - other.g).abs() <= tolerance &&
        (one.b - other.b).abs() <= tolerance &&
        (one.a - other.a).abs() <= tolerance;

    /// Draws on until [known] holds, asking the engine each time, and fails rather than
    /// waits for good. [say], asked when it fails, adds what the last try saw.
    Future<void> untilEngine(
      Future<bool> Function() known,
      String what, {
      String Function()? say,
    }) async {
      final Stopwatch waited = Stopwatch()..start();
      while (!await known()) {
        if (waited.elapsed > patience) {
          throw TestFailure(
            '$what never came${say == null ? '' : ': ${say()}'}',
          );
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// Waits until the texture shows the frame the engine draws of [comp] at [seconds]:
    /// the preview's own pixels, read back, equal to the engine's frame at its size.
    Future<void> textureShows(double seconds, {int? comp}) {
      String last = 'nothing seen yet';
      return untilEngine(
        () async {
          final Pixel shownPixel = await shown();
          final Pixel enginePixel = await engineMiddle(seconds, comp: comp);
          last = 'the texture $shownPixel against the engine $enginePixel';
          return alike(shownPixel, enginePixel);
        },
        'the texture showing $seconds s',
        say: () => last,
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

    /// The point along the bar that says [seconds] of a composition [within] seconds long,
    /// and the seconds a place at [across] its width says — the bar's own arithmetic, both
    /// ways along it.
    Offset alongBar(double seconds, double within) => Offset(
      barRect.left +
          barEdge +
          (barRect.width - 2 * barEdge) * (seconds / within),
      barRect.center.dy,
    );
    double ofBar(double across, double within) =>
        ((across - barRect.left - barEdge) / (barRect.width - 2 * barEdge))
            .clamp(0.0, 1.0) *
        within;

    /// Drags the bar from its start to [seconds], pausing [pause] between the moves: nothing
    /// settles in between, so every place the finger passes is asked as it passes.
    Future<void> scrubTo(
      double seconds,
      double within, {
      Duration pause = const Duration(milliseconds: 50),
    }) async {
      await tester.ensureVisible(scrubBar);
      await tester.pumpAndSettle();
      final TestGesture finger = await tester.startGesture(
        alongBar(within * 0.05, within),
      );
      for (final double passing in <double>[
        within * 0.2,
        within * 0.4,
        seconds,
      ]) {
        await finger.moveTo(alongBar(passing, within));
        await tester.pump(pause);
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
      await tester.pump(const Duration(milliseconds: 16));
    }
    await fast.up();
    await textureShows(2.1);
    expect(
      ofBar(alongBar(2.1, duration).dx, duration),
      closeTo(2.1, 1 / frameRate),
    );

    // A play: the playhead of the timeline moves with it, a pause stops the picture there,
    // and a play again runs to the last frame and stands aside there by itself.
    await tester.tap(find.widgetWithText(Tab, 'Timeline'));
    await tester.pumpAndSettle();
    await until(tester, find.byType(PlayheadLine));
    final double playheadAt = tester.getCenter(find.byType(PlayheadLine)).dx;

    await tester.ensureVisible(playButton);
    await tester.tap(playButton);
    await untilEngine(
      () async =>
          tester.getCenter(find.byType(PlayheadLine)).dx > playheadAt + 1,
      'the timeline playhead moving with the play',
    );
    expect(playIcon(Icons.pause), findsOneWidget);
    await tester.tap(playButton);
    await waitFor(
      tester,
      () => playIcon(Icons.play_arrow).evaluate().isNotEmpty,
      'the play button again after the pause',
    );
    final double paused = shownTime();
    expect(
      tester.getCenter(find.byType(PlayheadLine)).dx,
      greaterThan(playheadAt),
      reason: 'the timeline playhead stopped where the pause left it',
    );
    await textureShows(paused);

    await tester.tap(playButton);
    await waitFor(
      tester,
      () => playIcon(Icons.play_arrow).evaluate().isNotEmpty,
      'the play ending itself at the last frame',
    );
    await waitFor(
      tester,
      () => shownTime() >= lastFrame - 1 / frameRate,
      'the bar reading the last frame',
    );
    expect(
      shownTime(),
      closeTo(lastFrame, 1 / frameRate),
      reason: 'the play stood on the last frame',
    );
    await textureShows(shownTime());

    // The inspector: a property changed and a keyframe added, each read back from the
    // preview's own texture, at the playhead, without anyone asking the preview to look.
    await tester.tap(find.widgetWithText(Tab, 'Inspector'));
    await tester.pumpAndSettle();
    await engine.layer.select(layers: <int>[background]);
    await document.refresh();
    final Finder opacityRow = find.byWidgetPredicate(
      (Widget widget) =>
          widget is PropertyView && widget.node.path == opacityPath,
    );
    await until(tester, opacityRow);

    final FrameData before = await engineFrame(lastFrame);
    await tester.ensureVisible(opacityRow);
    await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();
    await tester.tap(addKey);
    await untilEngine(() async {
      final List<Object?> keys =
          (await engine.get(
                path: opacityPath,
                layer: ItemReference.id(background),
                comp: mainComp,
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
    await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();
    await tester.tap(check);
    await tester.pump();
    await textureShows(1.2);

    await until(tester, find.text(cardName));
    final Finder openCard = find.widgetWithText(TextButton, 'Open');
    await tester.ensureVisible(openCard);
    await tester.pumpAndSettle();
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
    await untilEngine(() async {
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
    await tester.pumpAndSettle();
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
    await tester.pump();
    await textureShows(shownTime(), comp: cardComp);
  });
}
