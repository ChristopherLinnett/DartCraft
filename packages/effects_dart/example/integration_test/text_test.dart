// The editor's text and its templates on a device, over a running EffectCraft engine: a text layer
// is added and written in the pane's own field, one undo step per finished edit, and the parent's
// Birthday Card is opened there and every control the engine answers a way of filling is filled the
// way its own type says, each one shown in the frame the preview shows: the engine's own frame,
// asked before and after each, since what a preview draws is those bytes.
//
// Nothing in this file asks which platform it runs on. The card is the parent's, put in
// `assets/templates/` by `dart run tool/birthday_card.dart`, which the repository never commits.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/card_asset.dart';
import 'package:effects_dart_example/editor/common/editor_environment.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/editor_app.dart';
import 'package:effects_dart_example/editor/text/apply_field.dart';
import 'package:effects_dart_example/editor/text/template_card.dart';
import 'package:effects_dart_example/editor/text/template_fill.dart';
import 'package:effects_dart_example/editor/text/template_offers.dart'
    show cardName;
import 'package:effects_dart_example/editor/text/text_calls.dart';
import 'package:effects_dart_example/editor/text/text_layers.dart';
import 'package:effects_dart_example/editor/text/value_words.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_steps.dart';
import 'parent_assets.dart';
import 'support.dart';

/// The words the engine answers a call to a composition it has let go of with. Nothing of this
/// package writes them: they are the engine's.
const String goneWords = 'no composition';

/// A card row's own words: its name and the kind the engine answers it, in one line.
final RegExp rowWords = RegExp(r'^.+\([a-z]+\)$');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  late Directory projects;
  late String container;

  setUp(() {
    scratch = Directory.systemTemp.createTempSync('text-');
    // The engine reads only the files of the folders it was started in, and it names a path with
    // every link resolved, as an Android app's `/data/user/0` is a link.
    final Directory held = Directory('${scratch.path}/container')
      ..createSync(recursive: true);
    container = held.resolveSymbolicLinksSync();
    projects = Directory('$container/projects')..createSync();
  });

  tearDown(() => scratch.deleteSync(recursive: true));

  /// Opens the project called [name], turns to the pane of text, and answers its document.
  Future<EffectsDocument> openTextPane(WidgetTester tester, String name) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      EditorApp(
        environment: Future<EditorEnvironment>.value(
          EditorEnvironment(
            store: ProjectStore(projects),
            startDocument: () =>
                startOnlyDocument(folders: foldersIn(container)),
          ),
        ),
      ),
    );
    await until(tester, find.text('New project'));
    await makeProject(tester, name);
    final Finder tab = find.widgetWithText(Tab, 'Text');
    await tester.ensureVisible(tab);
    await tester.pumpAndSettle();
    await tester.tap(tab);
    await until(tester, find.text('Add text'));
    return (await tester.runAsync(EffectsDocument.running))!.single;
  }

  /// Opens the card the app carries, from the pane's own offer, and waits for its controls.
  Future<void> openCarriedCard(WidgetTester tester) async {
    expect(find.text(cardName), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Open'));
    await until(tester, find.byType(TemplateInstanceCard));
  }

  /// The one field of the one text row the pane shows.
  Finder theTextField() => find.descendant(
    of: find.byType(TextRow),
    matching: find.byType(TextField),
  );

  /// The field the pane offers for the control [control] of the open card.
  Finder fieldOfControl(String control) => find.descendant(
    of: find.byKey(ValueKey<String>(control)),
    matching: find.byType(TextField),
  );

  /// What the field [field] holds in it right now.
  String shownIn(WidgetTester tester, Finder field) =>
      tester.widget<TextField>(field).controller!.text;

  /// The button of writing in the field of the control [control].
  Finder writeButtonOf(String control) => find.descendant(
    of: find.byKey(ValueKey<String>(control)),
    matching: find.byType(IconButton),
  );

  /// Every line of the open card, in the words the pane shows it.
  List<String> cardWords(WidgetTester tester) => <String>[
    for (final Text text in tester.widgetList<Text>(
      find.descendant(
        of: find.byType(TemplateInstanceCard),
        matching: find.byType(Text),
      ),
    ))
      if (text.data case final String words) words,
  ];

  /// What the pane shows the control [control] holds, in the words of its field.
  String shownOf(WidgetTester tester, String control) => tester
      .widget<ApplyField>(find.byKey(ValueKey<String>(control)))
      .engineText;

  /// The frame the preview shows of [comp] one second in, as the engine draws it.
  Future<FrameData> frameOf(
    WidgetTester tester,
    EffectsDocument document,
    int comp,
  ) async => (await tester.runAsync(
    () => document.engine.frameBytes(
      comp: ItemReference.id(comp),
      time: 1,
      maxSide: 320,
    ),
  ))!;

  testWidgets('a text layer is added to the composition, and every text a finished '
      'edit writes stands in the field, in the engine\'s history as one step of its '
      'own, and in the frame the preview shows', (WidgetTester tester) async {
    final EffectsDocument document = await openTextPane(tester, 'Words');
    // A slice is read only while someone listens to it, and no pane listens to the history: the test
    // is the one who asks for it.
    void heard() {}
    document.history.addListener(heard);
    addTearDown(() => document.history.removeListener(heard));

    await tester.tap(find.text('Add text'));
    await until(tester, theTextField());
    await tester.runAsync(document.refresh);
    final int comp = document.activeComposition.value!.active!;
    // The layer the pane made, and the tree the pane reads its text out of, held by a listener so
    // that the test sees what the engine answers and not only what the field was given.
    final int layer = tester.widget<TextRow>(find.byType(TextRow)).layer.id;
    final DocumentSlice<LayerPropertiesState> tree = document
        .composition(comp)
        .layer(layer)
        .properties(depth: textTreeDepth);
    tree.addListener(heard);
    addTearDown(() => tree.removeListener(heard));

    /// What the engine answers the layer's text is, by the read the pane reads it with.
    Future<String> answerOf() async {
      await tester.runAsync(document.refresh);
      return textOf(textNodeOf(tree.value!)?.value) ?? '';
    }

    expect(
      shownIn(tester, theTextField()),
      'Text',
      reason: 'the field holds the text the engine answers the new layer holds',
    );

    for (final String text in <String>[
      'Happy birthday',
      'Two\nlines',
      '🎂 42 🎉',
      'مرحبا بعيد ميلاد',
      '',
    ]) {
      final FrameData before = await frameOf(tester, document, comp);
      final int states = document.history.value!.steps.length;

      // A person taps into the field before they type in it, which is what takes the focus back to it
      // after a finished edit left it. A device's keyboard answers, at least once, the text it held
      // when it opened, which wipes what was just typed: what does not stand is typed again, as it is
      // by anyone who sees nothing appear.
      for (int turn = 0; turn < 5; turn++) {
        await tester.tap(theTextField());
        await tester.pump();
        await tester.enterText(theTextField(), text);
        await tester.pump();
        if (shownIn(tester, theTextField()) == text) break;
      }
      // Say the edit is finished. The field shows a check while it holds something of the person's,
      // and pressing it is what a person does to say so; where the field was already left and wrote
      // itself on the way out there is nothing to press and nothing to ask twice.
      final Finder write = find.byTooltip('Write it');
      for (int turn = 0; turn < 20 && !write.evaluate().isNotEmpty; turn++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      if (write.evaluate().isNotEmpty) {
        await tester.ensureVisible(write);
        await tester.pump();
        await tester.tap(write);
      } else {
        tester.binding.focusManager.primaryFocus?.unfocus();
        await tester.pump();
      }

      // The engine's own word of whether the edit was made is its history: the field holds what
      // was typed from the moment it was typed, so nothing the field shows can prove a write.
      for (
        int turn = 0;
        turn < 60 && document.history.value!.steps.length == states;
        turn++
      ) {
        await tester.runAsync(document.refresh);
        await tester.pump(const Duration(milliseconds: 100));
      }
      final String answered = await answerOf();
      expect(
        document.history.value!.steps.length,
        states + 1,
        reason: 'the finished edit of ${jsonEncode(text)} is one step',
      );
      expect(
        document.history.value!.currentStep.label,
        'Edit Text',
        reason: 'the step of ${jsonEncode(text)} says what it changed',
      );
      // What the engine answers the layer holds is what the field is left holding, and what the
      // frame the preview shows is made of.
      expect(
        answered,
        text,
        reason: 'the engine answered ${jsonEncode(text)} back as itself',
      );
      await waitFor(
        tester,
        () => shownIn(tester, theTextField()) == answered,
        'the field left with what the engine answers for ${jsonEncode(answered)}',
      );
      expect(
        (await frameOf(tester, document, comp)).bytes,
        isNot(before.bytes),
        reason: 'the frame the preview shows holds ${jsonEncode(answered)}',
      );
    }
  });

  testWidgets(
    'the parent\'s Birthday Card is opened in the pane, and every control '
    'the engine answers a way of filling is filled the way its own type says, each '
    'one shown in the frame the preview shows',
    (WidgetTester tester) async {
      // The card must be in the app, put there for the pin the repository holds, before any of this.
      await parentAsset(cardAsset, stamp: stampAsset, command: cardCommand);
      final File picture = File('$container/photo.png')
        ..writeAsBytesSync(await pngOf(const ui.Color(0xFFCC2222)));

      // A screen tall enough for the whole card at once, so that every control the engine answers is
      // there to be filled in its turn, wherever a phone would have had to scroll for it.
      await tester.binding.setSurfaceSize(const Size(1000, 4200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final EffectsDocument document = await openTextPane(tester, 'Birthday');
      await openCarriedCard(tester);
      await tester.runAsync(document.refresh);
      // The engine puts the composition the instance plays in where a preview looks: it is the active
      // one, so the frame asked of it is the frame of the card.
      final int comp = document.activeComposition.value!.active!;

      final Finder fields = find.descendant(
        of: find.byType(TemplateInstanceCard),
        matching: find.byType(ApplyField),
      );
      final List<String> filled = <String>[];
      final List<String> answered = <String>[];
      while (filled.length < fields.evaluate().length) {
        final ApplyField control = tester
            .widgetList<ApplyField>(fields)
            .elementAt(filled.length);
        final String name = switch (control.key) {
          final ValueKey<String> key => key.value,
          final Object? other => throw StateError('a field is keyed $other'),
        };
        // What goes in it is what its type takes, and never what it holds now, so that the frame after
        // can be told from the frame before.
        final String was = control.engineText;
        final String fill = switch (control.label) {
          textFieldLabel =>
            was.isEmpty ? 'Written in the pane' : '$was, written',
          colourFieldLabel => was == '#22cc44' ? '#cc4422' : '#22cc44',
          numberFieldLabel => '${(num.tryParse(was) ?? 0) + 3}',
          mediaFieldLabel => picture.path,
          final String other => throw StateError(
            'the field of $name says $other',
          ),
        };
        final FrameData before = await frameOf(tester, document, comp);

        await tester.enterText(fieldOfControl(name), fill);
        await tester.pump();
        await tester.tap(writeButtonOf(name));
        // The pane is shown what the engine answers the control holds, and it is no longer what it
        // held: what the engine answers back of each type is told below, in its own words.
        await waitFor(
          tester,
          () => shownOf(tester, name) != was,
          'the card answering $name after ${jsonEncode(fill)}',
        );
        // A text answer is what was written, line for line: a field of one line takes
        // every line break out of what it is given before the engine is told, and the
        // card's own headline is two lines. A media field is not the path written but
        // the item the engine made of it, so this holds of text alone.
        if (control.label == textFieldLabel) {
          expect(shownOf(tester, name), fill, reason: name);
        }
        answered.add(
          '$name (${control.label}): wrote ${jsonEncode(fill)}, held '
          '${jsonEncode(was)}, the pane now shows '
          '${jsonEncode(shownOf(tester, name))}',
        );

        await tester.runAsync(document.refresh);
        expect(
          (await frameOf(tester, document, comp)).bytes,
          isNot(before.bytes),
          reason:
              'the frame the preview shows holds $name as ${jsonEncode(fill)}',
        );
        filled.add('$name, ${control.label}');
      }
      debugPrint('the controls the pane filled: $filled');
      for (final String line in answered) {
        debugPrint(line);
      }
      expect(filled, isNotEmpty, reason: 'the card offered nothing to fill');

      // Every row of the card is accounted for: one the pane filled, or one it says it has no way of
      // filling, with the type the engine gives it.
      final List<String> said = cardWords(tester);
      final List<String> unfilled = said
          .where((String words) => words.startsWith(cannotFillStart))
          .toList();
      // Every one of them says which type it was the engine answered, since that is the whole reason
      // the pane has nothing to offer for it.
      for (final String words in unfilled) {
        expect(words, matches(RegExp(r'type [a-z]+$')), reason: words);
      }
      expect(
        said.where((String words) => rowWords.hasMatch(words)),
        hasLength(filled.length + unfilled.length),
        reason: 'a row of the card is neither filled nor shown as one there is no filling',
      );
      debugPrint('the controls the pane cannot fill: $unfilled');
    },
  );

  testWidgets(
    'an instance the engine no longer holds is shown gone, in the words '
    'the engine answers it gone with',
    (WidgetTester tester) async {
      await parentAsset(cardAsset, stamp: stampAsset, command: cardCommand);
      final EffectsDocument document = await openTextPane(tester, 'Gone');
      await openCarriedCard(tester);
      await tester.runAsync(document.refresh);
      expect(fieldOfControl('Headline'), findsOneWidget);

      // Step back over the open, as a person undoing does, while the engine's own history says a
      // state lies behind this one; and when the undo is done stepping back and the card still
      // stands, a new project takes the whole project away, as the brief's other way of losing an
      // instance. Nobody asks for the undo the engine has none of: it refuses it by name.
      void heard() {}
      document.history.addListener(heard);
      addTearDown(() => document.history.removeListener(heard));
      final Finder read = find.byTooltip('Read its controls');
      String? how;
      for (int back = 0; back < 80 && how == null; back++) {
        if (document.history.value!.canUndo) {
          await tester.runAsync(document.undo);
        } else {
          await tester.runAsync(() => document.engine.file.newProject());
          how = 'a new project';
        }
        await tester.runAsync(document.refresh);
        await tester.ensureVisible(read);
        await tester.pump();
        // The read is a nudge at the card, so that what the engine now answers of the instance is
        // what the card shows; where the card has scrolled away there is nothing to nudge.
        await tester.tap(read, warnIfMissed: false);
        await tester.pump();
        if (find.textContaining(goneWords).evaluate().isNotEmpty) {
          how ??= 'the undo';
        }
      }
      debugPrint('the instance was taken away by $how');
      expect(
        how,
        isNotNull,
        reason: 'the card never went; the card says ${cardWords(tester)}',
      );
      await waitFor(
        tester,
        () => find.textContaining(goneWords).evaluate().isNotEmpty,
        'the card shown gone',
      );
      // The engine's own words, and nothing filled: what it answers instead of controls is what the
      // card shows, with nothing put in its place.
      expect(find.byType(ApplyField), findsNothing);
      expect(find.byType(TemplateInstanceCard), findsOneWidget);
    },
  );
}

/// The bytes of a PNG of [color], 64 pixels square: a file a media control can be given, so long as
/// it lies where the engine reads.
Future<Uint8List> pngOf(ui.Color color) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  ui.Canvas(
    recorder,
  ).drawRect(const ui.Rect.fromLTWH(0, 0, 64, 64), ui.Paint()..color = color);
  final ui.Image image = await recorder.endRecording().toImage(64, 64);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
      .asUint8List();
}
