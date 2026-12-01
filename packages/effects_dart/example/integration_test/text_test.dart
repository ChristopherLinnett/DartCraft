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
      // by anyone who sees nothing appear. And the standing word of whether the edit was made is the
      // engine's own history: a typing and finishing that left no step is done again, whole, as it
      // is by anyone whose first attempt came to nothing.
      for (int attempt = 0; attempt < 3; attempt++) {
        for (int turn = 0; turn < 5; turn++) {
          await tester.tap(theTextField());
          await tester.pump();
          await tester.enterText(theTextField(), text);
          await tester.pump();
          if (shownIn(tester, theTextField()) == text) break;
        }
        // Say the edit is finished. The field shows a check while it holds something of the
        // person's, and pressing it is what a person does to say so; where the field was already
        // left and wrote itself on the way out there is nothing to press and nothing to ask twice.
        final Finder write = find.byTooltip('Write it');
        for (int turn = 0; turn < 20 && !write.evaluate().isNotEmpty; turn++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        if (write.evaluate().isNotEmpty) {
          await tester.ensureVisible(write);
          await tester.pump();
        }
        // Scrolling to it can be what leaves the field, and a left field that holds something of
        // the person's writes itself on the way out: then there is nothing to press, as there was
        // nothing to press when the field had written before the person reached the check.
        if (write.evaluate().isNotEmpty) {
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
        if (document.history.value!.steps.length != states) break;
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

  testWidgets('the parent\'s Birthday Card is opened in the pane, and every control '
      'the engine answers a way of filling is filled the way its own type says, each '
      'one shown in the frame the preview shows', (WidgetTester tester) async {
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
    // What the pane is held to is not the fields it happens to show but the engine's own
    // answer: the card's instance, read again through the very call the card reads it with,
    // says every control there is, and every one of them is accounted for by its own type.
    final TemplateInstance instance = tester
        .widget<TemplateInstanceCard>(find.byType(TemplateInstanceCard))
        .instance;
    final List<TemplateControl> answered = (await tester.runAsync(
      instance.controls,
    ))!;
    expect(answered, isNotEmpty, reason: 'the engine answered no controls');
    debugPrint(
      'the engine answered: <String>['
      '${[for (final TemplateControl c in answered) '${c.name} (${c.kind}, ${c.type})']}]',
    );

    // The types the pane has a field for; the card shows any other as one there is no
    // filling here, with the type the engine gives it.
    const Set<String> fillable = <String>{
      textControlType,
      colourControlType,
      numberControlType,
      mediaControlType,
    };

    final List<String> filled = <String>[];
    final List<String> answeredLines = <String>[];
    for (final TemplateControl control in answered) {
      final String name = control.name;
      if (!fillable.contains(control.type)) continue;

      // The field the pane offers is the one keyed by the engine's own name for it, and
      // it fills as the engine's own type says: never by the name it carries.
      expect(
        fieldOfControl(name),
        findsOneWidget,
        reason: '$name has no field',
      );
      final ApplyField field = tester.widget<ApplyField>(
        find.byKey(ValueKey<String>(name)),
      );
      expect(field.label, switch (control.type) {
        textControlType => textFieldLabel,
        colourControlType => colourFieldLabel,
        numberControlType => numberFieldLabel,
        _ => mediaFieldLabel,
      }, reason: 'the field of $name fills otherwise than its type');

      // What goes in it is what its type takes, and never what it holds now, so that the frame after
      // can be told from the frame before.
      final String was = field.engineText;
      final String fill = switch (control.type) {
        textControlType =>
          was.isEmpty ? 'Written in the pane' : '$was, written',
        colourControlType => was == '#22cc44' ? '#cc4422' : '#22cc44',
        numberControlType => '${(num.tryParse(was) ?? 0) + 3}',
        _ => picture.path,
      };
      final FrameData before = await frameOf(tester, document, comp);

      // A device's keyboard may answer back the text it held when it opened and wipe what
      // was just typed: what does not stand is typed again, as it is by anyone who sees
      // nothing appear. And scrolling to the check can be what leaves the field, which
      // then writes itself on the way out, leaving nothing to press.
      final Finder write = writeButtonOf(name);
      for (int turn = 0; turn < 5; turn++) {
        await tester.enterText(fieldOfControl(name), fill);
        await tester.pump();
        if (!write.evaluate().isNotEmpty) continue;
        await tester.ensureVisible(write);
        await tester.pump();
        if (write.evaluate().isNotEmpty) break;
      }
      if (write.evaluate().isNotEmpty) {
        await tester.tap(write);
      } else {
        tester.binding.focusManager.primaryFocus?.unfocus();
        await tester.pump();
      }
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
      if (control.type == textControlType) {
        expect(shownOf(tester, name), fill, reason: name);
      }
      answeredLines.add(
        '$name (${control.type}): wrote ${jsonEncode(fill)}, held '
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
      filled.add('$name, ${control.type}');
    }
    debugPrint('the controls the pane filled: $filled');
    for (final String line in answeredLines) {
      debugPrint(line);
    }
    expect(
      filled,
      hasLength(
        answered.where((TemplateControl c) => fillable.contains(c.type)).length,
      ),
      reason: 'a control the engine answered a type for stands unfiled',
    );

    // Every control the engine answered is accounted for: the fillable ones above, each
    // in the field its type says; the rest shown on the card as ones there is no filling
    // here, each with the words of its own type, and no more such words than those
    // controls. The rows carry every one of them once, by name and kind.
    final List<TemplateControl> unfilled = answered
        .where((TemplateControl c) => !fillable.contains(c.type))
        .toList();
    final List<String> said = cardWords(tester);
    for (final TemplateControl control in unfilled) {
      expect(
        said.where((String words) => words == cannotFillWords(control)),
        isNotEmpty,
        reason:
            '${control.name} of type ${control.type} is not shown as unfilled',
      );
    }
    expect(
      said.where((String words) => words.startsWith(cannotFillStart)),
      hasLength(unfilled.length),
      reason:
          'more controls say they cannot be filled than the engine answered',
    );
    expect(
      said.where((String words) => rowWords.hasMatch(words)),
      hasLength(answered.length),
      reason:
          'a row of the card is neither of a filled nor of an unfilled control',
    );
    debugPrint(
      'the controls the pane cannot fill: <String>['
      '${[for (final TemplateControl c in unfilled) '${c.name} (${c.type})']}]',
    );
    expect(fields.evaluate().length, filled.length);
  });

  testWidgets(
    'a card is offered no longer once the document stands behind the state its '
    'open landed on or the project it was opened in is replaced, and nothing '
    'offers it again',
    (WidgetTester tester) async {
      await parentAsset(cardAsset, stamp: stampAsset, command: cardCommand);
      final EffectsDocument document = await openTextPane(tester, 'Gone');
      await openCarriedCard(tester);
      await tester.runAsync(document.refresh);
      // The pane listens to the history now, but the test listens too, to read where the
      // document stands between its own calls.
      void heard() {}
      document.history.addListener(heard);
      addTearDown(() => document.history.removeListener(heard));
      final int landed = document.history.value!.current;
      expect(fieldOfControl('Headline'), findsOneWidget);

      // Step back over the open, as a person undoing does. The engine refuses the undo that
      // has none; the card is offered no more as soon as the document stands before the
      // state the open landed on, in a line of its own, and nothing of it is read or filled.
      for (
        int back = 0;
        back < 80 && document.history.value!.current >= landed;
        back++
      ) {
        await tester.runAsync(document.undo);
        await tester.runAsync(document.refresh);
      }
      expect(
        document.history.value!.current,
        lessThan(landed),
        reason: 'the way back over the open was never taken',
      );
      await tester.pump();
      expect(find.byType(TemplateInstanceCard), findsNothing);
      expect(find.byType(ApplyField), findsNothing);
      expect(
        find.textContaining('nothing here reads or fills it'),
        findsOneWidget,
      );

      // The way forward again, to that very state, is no way back. The redo comes over the
      // state the open made, but it comes having passed the work that was taken back beside
      // it, and the engine has been giving those ids out since the undo: what the open made
      // is let go once, or not at all, so the card is not offered again and nothing of it is
      // read.
      for (
        int forth = 0;
        forth < 80 && document.history.value!.current < landed;
        forth++
      ) {
        await tester.runAsync(document.redo);
        await tester.runAsync(document.refresh);
      }
      expect(document.history.value!.current, landed);
      await tester.pump();
      expect(find.byType(TemplateInstanceCard), findsNothing);
      expect(find.byType(ApplyField), findsNothing);
      expect(
        find.textContaining('nothing here reads or fills it'),
        findsOneWidget,
      );

      // A new project replaces this one whole: the instance's ids are the new project's to
      // give out again, and the card is offered no more, in its line, without a call.
      await tester.runAsync(() => document.engine.file.newProject());
      await tester.runAsync(document.refresh);
      await tester.pump();
      expect(find.byType(TemplateInstanceCard), findsNothing);
      expect(find.byType(ApplyField), findsNothing);
      expect(
        find.textContaining('nothing here reads or fills it'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a project opened again from its file stands at the very path its open '
    'was made in, at steps of its own, and the card goes',
    (WidgetTester tester) async {
      await parentAsset(cardAsset, stamp: stampAsset, command: cardCommand);
      final EffectsDocument document = await openTextPane(tester, 'Reopened');
      await openCarriedCard(tester);
      await tester.runAsync(document.refresh);
      final int landed = document.history.value!.current;
      expect(landed, greaterThan(0), reason: 'the open made no steps');
      expect(fieldOfControl('Headline'), findsOneWidget);

      // The project is saved and opened again from that file: the same one, found at the very
      // path it was found at, and the engine's history begun again, so that no place in it
      // means what it meant. Nothing of what the answers now gives differs in kind from what
      // they gave before the open, which is why an open is let go and not re-tested.
      final String path = document.project.value!.path!;
      await tester.runAsync(() => document.engine.file.save(path: path));
      await tester.runAsync(() => document.engine.file.open(path: path));
      await tester.runAsync(document.refresh);
      await tester.pump();
      expect(
        document.project.value!.path,
        path,
        reason: 'the reopen moved the project',
      );
      expect(
        document.history.value!.current,
        0,
        reason: 'the reopened project did not begin its history again',
      );
      expect(find.byType(TemplateInstanceCard), findsNothing);
      expect(find.byType(ApplyField), findsNothing);
      expect(
        find.textContaining('nothing here reads or fills it'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'an instance the engine no longer holds is shown gone, in the words '
    'the engine answers it gone with',
    (WidgetTester tester) async {
      await parentAsset(cardAsset, stamp: stampAsset, command: cardCommand);
      final EffectsDocument document = await openTextPane(tester, 'Away');
      await openCarriedCard(tester);
      await tester.runAsync(document.refresh);
      final int comp = document.activeComposition.value!.active!;
      // A Set crosses no JSON: the engine's keys take lists, and the ids go as a list.
      await tester.runAsync(
        () => document.engine.project.delete(
          items: <Object>[ItemReference.id(comp)],
        ),
      );
      await tester.runAsync(document.refresh);
      // The card stands at first: what the history stands at has not moved, and the pane
      // keeps it offered until someone asks what the engine now answers of the instance.
      await tester.pump();
      expect(find.byType(TemplateInstanceCard), findsOneWidget);
      final Finder read = find.byTooltip('Read its controls');
      await tester.ensureVisible(read);
      await tester.pump();
      await tester.tap(read);
      await waitFor(
        tester,
        () => find.textContaining(goneWords).evaluate().isNotEmpty,
        'the card shown gone',
      );
      // The engine's own words, and nothing filled. What it answers instead of controls is what
      // stands, in the line the open leaves behind: an instance the engine does not hold is one
      // nothing here reads or fills, and no field is put in its place.
      expect(find.byType(ApplyField), findsNothing);
      expect(find.byType(TemplateInstanceCard), findsNothing);
      expect(
        find.textContaining('nothing here reads or fills it'),
        findsOneWidget,
      );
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
