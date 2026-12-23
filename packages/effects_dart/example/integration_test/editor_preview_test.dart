// The editor's live preview on a device: the picture it shows, what a scrub of its bar and a play
// put into its texture, and its following what other parts of the editor change — a property and a
// keyframe in the inspector, a text and a template control — each read back from the preview's own
// texture and held to the frame the engine draws at the texture's size.
//
// Nothing in this file asks which platform it runs on.

import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:math' show max, min;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/editor_app.dart';
import 'package:effects_dart_example/editor/inspector/property_row.dart'
    show PropertyView;
import 'package:effects_dart_example/editor/preview/preview_pane.dart'
    show PreviewPicture;
import 'package:effects_dart_example/editor/text/apply_field.dart'
    show ApplyField;
import 'package:effects_dart_example/editor/text/template_card.dart'
    show TemplateInstanceCard;
import 'package:effects_dart_example/editor/text/text_calls.dart'
    show textOfTree, treeOf;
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
import 'support.dart' show Pixel, controlNamed, pixelOf, shownPixels;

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

/// About how many places across the texture a read of where two frames differ takes, and as many
/// apart down it.
const int gridPlaces = 160;

/// A place of a frame or of a capture of the texture, in its own pixels.
typedef Place = ({int x, int y});

/// How far the document's playhead may be from a place the bar put it: under half a frame, so
/// the place is the frame it names and no other.
const double placeTolerance = 0.5 / frameRate;

/// How far two times of one place may lie apart: far under what lies between a frame and any other
/// place a finger is put.
const double samePlace = 1e-6;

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
    final ItemReference mainComp = ItemReference.number(main);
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
        layer: ItemReference.number(walker),
        path: positionPath,
        time: 0,
        value: <double>[-120, height / 2],
      ),
      'the walking bar\'s first key',
    );
    await answered(
      engine.prop.addKey(
        layer: ItemReference.number(walker),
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
      engine.frameBytes(
        comp: ItemReference.number(comp ?? main),
        time: seconds,
      ),
      'the engine\'s frame at $seconds s',
    );

    /// What [look] reads of the preview's texture as it shows now, read back as Flutter composites
    /// it, with [pixelRatio] pixels to each point of the screen.
    Future<T> onScreen<T>(
      T Function(FrameData read) look, {
      double pixelRatio = 1,
    }) async => look(
      await shownPixels(tester, texture: texture, pixelRatio: pixelRatio),
    );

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

    /// The least and the most of each channel [frame] holds within [reach] pixels of [place].
    (Pixel, Pixel) around(FrameData frame, Place place, int reach) {
      final List<Pixel> near = <Pixel>[
        for (int down = -reach; down <= reach; down++)
          for (int across = -reach; across <= reach; across++)
            pixelOf(frame, place.x + across, place.y + down),
      ];
      Pixel each(int Function(int, int) pick) => (
        b: near.map((Pixel pixel) => pixel.b).reduce(pick),
        g: near.map((Pixel pixel) => pixel.g).reduce(pick),
        r: near.map((Pixel pixel) => pixel.r).reduce(pick),
        a: near.map((Pixel pixel) => pixel.a).reduce(pick),
      );
      return (each(min), each(max));
    }

    /// The place of [frame] under the pixel [place] of [read], a capture of the texture showing it,
    /// and how far about that place the pixel draws on. A pixel of the capture blends what the
    /// screen drew across its breadth, which blended the texture across as much again, so it is
    /// read against the frame two such breadths either way: where the frame is flat that is its
    /// one colour, and by an edge, as a card's text beside it, it is any blend of the two sides.
    (Place, int) under(FrameData frame, FrameData read, Place place) => (
      (
        x: ((place.x + 0.5) * frame.width / read.width).floor(),
        y: ((place.y + 0.5) * frame.height / read.height).floor(),
      ),
      2 * (frame.width / read.width).ceil(),
    );

    /// How many pixels to a point a read of the texture showing [frame] takes, so that it holds at
    /// least one pixel for each of the frame's: one coarser blends away what tells two frames apart,
    /// as a card's text does at one pixel a point.
    double ratioFor(FrameData frame) =>
        max(1, (frame.width / tester.getSize(texture).width).ceil()).toDouble();

    /// Waits until the texture shows [frame] at every place [at] picks of the screen's capture of
    /// it: each pixel there is within what the frame holds about the place under it.
    Future<void> textureHolds(
      FrameData frame,
      List<Place> Function(FrameData read) at,
      String what,
    ) {
      String last = 'nothing seen yet';
      return pumpUntil(
        tester,
        () => onScreen((FrameData read) {
          final List<String> off = <String>[];
          for (final Place place in at(read)) {
            final Pixel shown = pixelOf(read, place.x, place.y);
            final (Place below, int reach) = under(frame, read, place);
            final (Pixel least, Pixel most) = around(frame, below, reach);
            if (!within(shown, least, most)) {
              off.add(
                'the texture $shown at $place against the engine from $least '
                'to $most',
              );
            }
          }
          last = off.isEmpty
              ? 'all shown'
              : '${off.length} places off, the first ${off.first}';
          return off.isEmpty;
        }, pixelRatio: ratioFor(frame)),
        what,
        standsAt: () => last,
      );
    }

    /// Waits until the texture shows the frame the engine draws of [comp] at [seconds], at the
    /// composition's own size, at the middle of the screen's capture of it.
    Future<void> textureShows(double seconds, {int? comp}) async =>
        textureHolds(
          await engineFrame(seconds, comp: comp),
          (FrameData read) => <Place>[
            (x: read.width ~/ 2, y: read.height ~/ 2),
          ],
          'the texture showing $seconds s',
        );

    /// Whether no pixel is within both [one] and [other], each the least and the most of every
    /// channel, give or take the [tolerance]: the two lie apart in some channel.
    bool apart((Pixel, Pixel) one, (Pixel, Pixel) other) {
      bool channel(int Function(Pixel pixel) of) =>
          of(one.$2) + 2 * tolerance < of(other.$1) ||
          of(other.$2) + 2 * tolerance < of(one.$1);
      return channel((Pixel pixel) => pixel.r) ||
          channel((Pixel pixel) => pixel.g) ||
          channel((Pixel pixel) => pixel.b) ||
          channel((Pixel pixel) => pixel.a);
    }

    /// The places of [read], a capture of the texture, on a grid of about [gridPlaces] across, where
    /// what [was] and [now] hold about the place under each lie apart: a pixel there is one frame's
    /// or the other's, never both. Places whose reach runs off the frame are left out.
    List<Place> telling(FrameData was, FrameData now, FrameData read) {
      final int step = max(1, read.width ~/ gridPlaces);
      final List<Place> places = <Place>[];
      for (int y = 0; y < read.height; y += step) {
        for (int x = 0; x < read.width; x += step) {
          final (Place below, int reach) = under(now, read, (x: x, y: y));
          final bool inside =
              below.x >= reach &&
              below.y >= reach &&
              below.x < now.width - reach &&
              below.y < now.height - reach;
          if (inside &&
              apart(around(was, below, reach), around(now, below, reach))) {
            places.add((x: x, y: y));
          }
        }
      }
      return places;
    }

    /// Waits until the texture shows the frame the engine draws of [comp] at [seconds], read where
    /// that frame and [was], the one the engine drew before [what], tell apart, and answers that
    /// frame. That there are such places is held first, so a texture still showing [was] cannot
    /// pass.
    Future<FrameData> pictureFollows(
      String what,
      FrameData was,
      double seconds, {
      int? comp,
    }) async {
      final FrameData now = await engineFrame(seconds, comp: comp);
      final List<Place> places = await onScreen(
        (FrameData read) => telling(was, now, read),
        pixelRatio: ratioFor(now),
      );
      expect(
        places,
        isNotEmpty,
        reason: '$what changes the engine\'s frame where the texture is read',
      );
      await textureHolds(now, (_) => places, 'the texture showing $what');
      return now;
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

    /// The bar's rect as it stands: the seconds the bar tells beside it change their width as the
    /// playhead moves, the bar takes the room that leaves, and so the bar itself moves and shifts
    /// width under a drag, between one place of the finger and the next.
    Rect barRect() => tester.getRect(scrubBar);

    /// The point along the bar that says [seconds] of a composition [within] seconds long: the
    /// bar's own arithmetic, of the bar as it stands now.
    Offset alongBar(double seconds, double within) {
      final Rect bar = barRect();
      return Offset(
        bar.left + barEdge + (bar.width - 2 * barEdge) * (seconds / within),
        bar.center.dy,
      );
    }

    /// The seconds the document's playhead stands at in the composition this file makes.
    double documentAt() => document.playhead.value?.secondsOf(main) ?? -1;

    /// The frame that stands in the preview's texture, as the preview reports it.
    PreviewShown reported() => tester
        .widget<PreviewPicture>(find.byType(PreviewPicture))
        .preview
        .handle
        .shown
        .value!;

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

    /// Puts the pane named [title] in front, where the layout keeps it under a tab: where the
    /// room stands the regions side by side, a region holding but this one pane shows it in the
    /// open, and there is no tab to tap.
    Future<void> openPane(String title) async {
      final Finder tab = find.widgetWithText(Tab, title);
      if (tab.evaluate().isEmpty) return;
      await tester.tap(tab);
      await settleFrames(tester, 'the ${title.toLowerCase()}, opened');
    }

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

    // A scrub of the bar: the picture moves where the finger puts it and the time of it says
    // so, and however fast the finger goes over the places between, the newest is what stands
    // there in the end.
    final FrameData atStart = await engineFrame(0);
    await scrubTo(1.2, duration);
    final FrameData atOneTwo = await pictureFollows(
      'the scrub to 1.2 s',
      atStart,
      1.2,
    );
    await waitFor(
      tester,
      () => find
          .text('1.20 s / ${duration.toStringAsFixed(2)} s')
          .evaluate()
          .isNotEmpty,
      'the bar reading 1.2 s',
    );
    await scrubTo(2, duration);
    final FrameData atTwo = await pictureFollows(
      'the scrub from 1.2 s to 2 s',
      atOneTwo,
      2,
    );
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
    // Where the scrub left the playhead is read where the editor holds it, the bar's words and the
    // document's playhead, which a place the finger passed on its way would not be; and the picture
    // where the frames at 2 s and at 2.1 s differ, by the walking bar's edges.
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
    final FrameData atTwoOne = await pictureFollows(
      'the scrub from 2 s to 2.1 s',
      atTwo,
      2.1,
    );
    // A finger seldom lifts on a frame's own time: the engine puts the playhead on the frame nearest
    // the place it left, and the picture ends on that frame and not on that place. The two pictures
    // are too near each other for a read of the texture, so the preview's own report tells them apart.
    await scrubTo(1.5 + 0.4 / frameRate, duration);
    await turnFree();
    expect(documentAt(), closeTo(1.5, samePlace));
    await waitFor(
      tester,
      () => (reported().seconds - documentAt()).abs() < samePlace,
      'the preview standing on the playhead\'s frame after a scrub that ended between two',
    );
    await pictureFollows('the scrub from 2.1 s to 1.5 s', atTwoOne, 1.5);

    // A play: the playhead of the timeline moves with it, a pause stops the picture there,
    // and a play again runs to the last frame and stands aside there by itself.
    await openPane('Timeline');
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
    await openPane('Inspector');
    await answered(
      engine.layer.select(
        layers: <ItemReference>[ItemReference.number(background)],
      ),
      'the background, selected',
    );
    await answered(document.refresh(), 'the refreshed document');
    final Finder opacityRow = find.byWidgetPredicate(
      (Widget widget) =>
          widget is PropertyView && widget.node.path == opacityPath,
    );
    await until(tester, opacityRow);

    final FrameData atEnd = await engineFrame(lastFrame);
    await scrubTo(1.2, duration);
    await pictureFollows('the scrub back to 1.2 s', atEnd, 1.2);
    final Finder addKey = find.descendant(
      of: opacityRow,
      matching: find.byTooltip('Add keyframe at the playhead'),
    );
    await tester.ensureVisible(addKey);
    await settleFrames(tester, 'the keyframe button, scrolled into view');
    await turnFree();
    // The key the button adds holds the value the property has at the playhead, so no pixel
    // of the picture at 1.2 s moves when it goes in: the texture alone would pass on the
    // frame the scrub had already drawn. The preview's own reports say which frame went into
    // its texture and when it was put there, on the clock of Dart's `Timeline.now`. Read that
    // clock here, once the scrub's picture has shown and the turn is free, and let nothing
    // stamped before this reading stand for the insertion's drawing, of the place the
    // playhead stands: that is what the insertion must bring, and not a fresh pixel. A report
    // may still be on its way when this is read, but it is stamped with the moment its drawing
    // was put into the texture, not with the moment Dart hears of it — and every drawing the
    // scrub asked for was already put before this reading: the last one was in the texture
    // when `pictureFollows` saw it, a preview puts no older ask behind a newer one, and the
    // turn, and with it every write of the scrub, was free before it. So only a drawing this
    // tap has yet to cause can carry a stamp after it.
    final int tappedAt = Timeline.now;
    await tester.tap(addKey);
    await pumpUntil(tester, () async {
      final List<Object?> keys =
          (await answered(
                engine.get(
                  path: opacityPath,
                  layer: ItemReference.number(background),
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
    await pumpUntil(tester, () {
      final PreviewShown now = reported();
      return now.presentedMicros > tappedAt &&
          (now.seconds - 1.2).abs() < barRounding;
    }, 'the preview drawing the playhead again after the keyframe');
    // The picture the new drawing holds is the one at the playhead, compared as ever
    // against the frame the engine draws there.
    await textureShows(1.2);

    final FrameData before = await engineFrame(1.2);
    await tester.tap(opacityRow);
    await until(tester, find.text('Set'));
    write(tester, '35');
    await tester.tap(find.text('Set'));
    await waitFor(
      tester,
      () => find.byType(BottomSheet).evaluate().isEmpty,
      'the sheet that closes',
    );
    await pictureFollows('the opacity the inspector set', before, 1.2);

    // The text pane: a text added and written, and the carried card's control filled, each
    // read back the same way, and the preview following the composition the card makes active.
    await openPane('Text');
    await until(tester, find.text('Add text'));
    await tester.tap(find.text('Add text'));
    final Finder words = find.descendant(
      of: find.byType(TextRow),
      matching: find.byType(TextField),
    );
    await until(tester, words);
    final FrameData unwritten = await engineFrame(1.2);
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
    final TextRow row = tester.widget<TextRow>(find.byType(TextRow));
    final DocumentSlice<LayerPropertiesState> written = treeOf(
      document,
      comp: row.comp,
      layer: row.layer,
    );
    await pumpUntil(tester, () async {
      await answered(document.refresh(), 'the refreshed document');
      return textOfTree(written.value) == 'Curtis';
    }, 'the engine holding the written text');
    await pictureFollows('the written text', unwritten, 1.2);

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
    final FrameData unnamed = await engineFrame(cardAt, comp: cardComp);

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
    final TemplateInstance card = tester
        .widget<TemplateInstanceCard>(find.byType(TemplateInstanceCard))
        .opened
        .instance!;
    await pumpUntil(
      tester,
      () async =>
          controlNamed(
            await answered(card.controls(), 'the card\'s controls'),
            'Name',
          ).value ==
          'Curtis',
      'the engine holding the card\'s written name',
    );
    await pictureFollows(
      'the card\'s written name',
      unnamed,
      cardAt,
      comp: cardComp,
    );
  });
}
