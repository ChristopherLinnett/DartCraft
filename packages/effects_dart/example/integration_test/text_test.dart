// The editor's text and its templates on a device, over a running EffectCraft engine: a text layer
// is added and written in the pane's own field, one undo step per finished edit, and the parent's
// Birthday Card is opened there and every control the engine answers a way of filling is filled the
// way its own type says, each one shown in the frame the preview shows: the engine's own frame,
// asked before and after each, since what a preview draws is those bytes. And what lets a card go,
// each with the engine's own answers: an undo, a jump, another project, an instance it does not hold.
//
// Nothing in this file asks which platform it runs on. The card is the parent's, put in
// `assets/templates/` by `dart run tool/birthday_card.dart`, which the repository never commits.

import 'dart:convert';
import 'dart:io';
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
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'card_rows.dart';
import 'editor_steps.dart';
import 'parent_assets.dart';
import 'support.dart';

/// The words the engine answers a call on an instance that has gone with, after the identity it
/// names. Nothing of this package writes them: they are the engine's.
const String goneWords =
    'no longer exists: its project was replaced, or an undo, a history jump '
    'or a delete removed it';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory scratch;
  late Directory projects;
  late String container;

  setUp(() {
    // A tap that meets nothing of what it was meant for shows nothing of what that does.
    WidgetController.hitTestWarningShouldBeFatal = true;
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
    await mountFrame(
      tester,
      const SizedBox(),
      'the screen emptied of the project before',
    );
    await mountFrame(
      tester,
      EditorApp(
        environment: Future<EditorEnvironment>.value(
          EditorEnvironment(
            store: ProjectStore(projects),
            startDocument: () {
              final dispose = endsOnce(
                (EffectsDocument late) => late.dispose(),
              );
              return made(
                startOnlyDocument(folders: foldersIn(container)),
                'the document the editor opens',
                end: dispose,
              );
            },
          ),
        ),
      ),
      'the editor opened on ${jsonEncode(name)}',
    );
    await until(tester, find.text('New project'));
    await makeProject(tester, name);
    final Finder tab = find.widgetWithText(Tab, 'Text');
    await tester.ensureVisible(tab);
    await settleFrames(tester, 'the scroll to the Text tab come to rest');
    await tester.tap(tab);
    await until(tester, find.text('Add text'));
    return (await answered(
      EffectsDocument.running(),
      'the document the pane runs on',
    )).single;
  }

  /// Opens the card the app carries, from the pane's own offer, and waits for its controls.
  Future<void> openCarriedCard(WidgetTester tester) async {
    expect(find.text(cardName), findsOneWidget);
    final Finder open = find.widgetWithText(TextButton, 'Open');
    await tester.ensureVisible(open);
    await settleFrames(tester, 'the scroll to the card\'s Open come to rest');
    await tester.tap(open);
    await until(
      tester,
      find.descendant(
        of: find.byType(TemplateInstanceCard),
        matching: find.byType(ApplyField),
      ),
    );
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

  /// Writes [text] in [field] and presses [check], once each: with the controller the field has, as
  /// every integration test of the editor writes, since a device's keyboard may answer the text it
  /// opened with back over what a test has just typed.
  Future<void> writeIn(
    WidgetTester tester,
    Finder field,
    String text, {
    required Finder check,
  }) async {
    tester.widget<TextField>(field).controller!.text = text;
    // The check is offered once the project's turn is free: the edit before may hold it still,
    // until the document has read what came of it.
    await waitFor(
      tester,
      () =>
          check.evaluate().isNotEmpty &&
          tester.widget<IconButton>(check).onPressed != null,
      'the check of ${jsonEncode(text)} offered',
    );
    await settleFrames(tester, 'the frame after the check offered');
    await tester.ensureVisible(check);
    await settleFrames(tester, 'the scroll to the check come to rest');
    await tester.tap(check);
    await pumpFrame(tester, 'the frame of the check being pressed');
  }

  /// The button of writing in the field of the control [control].
  Finder writeButtonOf(String control) => find.descendant(
    of: find.byKey(ValueKey<String>(control)),
    matching: find.byType(IconButton),
  );

  /// What the pane shows the control [control] holds, in the words of its field.
  String shownOf(WidgetTester tester, String control) => tester
      .widget<ApplyField>(find.byKey(ValueKey<String>(control)))
      .engineText;

  /// The frame the preview shows of [comp] one second in, as the engine draws it.
  Future<FrameData> frameOf(EffectsDocument document, int comp) async =>
      await answered(
        document.engine.frameBytes(
          comp: ItemReference.id(comp),
          time: 1,
          maxSide: 320,
        ),
        'the frame of composition $comp one second in, as the engine draws it',
      );

  boundedTestWidgets('a text layer is added to the composition, and every text a finished '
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
    await answered(
      document.refresh(),
      'the document read after the layer was added',
    );
    final int comp = document.activeComposition.value!.active!;
    // The layer the pane made, and the tree the pane reads its text out of, held by a listener so
    // that the test sees what the engine answers and not only what the field was given.
    final int layer = tester.widget<TextRow>(find.byType(TextRow)).layer;
    final DocumentSlice<LayerPropertiesState> tree = document
        .composition(comp)
        .layer(layer)
        .properties(depth: textTreeDepth);
    tree.addListener(heard);
    addTearDown(() => tree.removeListener(heard));

    /// What the engine answers the layer's text is, by the read the pane reads it with, or `null`
    /// where that read did not reach the tree. The answer is weighed as itself, so the empty text
    /// tells the engine's answering `''` from a readback that never came.
    Future<String?> answerOf() async {
      await answered(
        document.refresh(),
        'the document read for the engine\'s own answer',
      );
      return textOfTree(tree.value);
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
      final FrameData before = await frameOf(document, comp);
      final int states = document.history.value!.steps.length;

      await writeIn(
        tester,
        theTextField(),
        text,
        check: find.widgetWithIcon(IconButton, Icons.check),
      );
      await waitFor(
        tester,
        () => document.history.value!.steps.length > states,
        'the step of ${jsonEncode(text)}',
      );
      final String? readBack = await answerOf();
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
        readBack,
        text,
        reason: 'the engine answered ${jsonEncode(text)} back as itself',
      );
      await waitFor(
        tester,
        () => shownIn(tester, theTextField()) == readBack,
        'the field left with what the engine answers for ${jsonEncode(readBack)}',
      );
      expect(
        (await frameOf(document, comp)).bytes,
        isNot(before.bytes),
        reason: 'the frame the preview shows holds ${jsonEncode(readBack)}',
      );
    }
  }, timeout: testLimit);

  boundedTestWidgets('the parent\'s Birthday Card is opened in the pane, and every control '
      'the engine answers a way of filling is filled the way its own type says, each '
      'one shown in the frame the preview shows', (WidgetTester tester) async {
    // The card must be in the app, put there for the pin the repository holds, before any of this.
    await parentAsset(cardAsset, stamp: stampAsset, command: cardCommand);
    final File picture = File('$container/photo.png')
      ..writeAsBytesSync(await pngOf(const ui.Color(0xFFCC2222)));

    // A screen tall enough for the whole card at once, so that every control the engine answers is
    // there to be filled in its turn, wherever a phone would have had to scroll for it.
    // The size is put back by a tear-down registered before the change is asked: the change is
    // made as it is asked, and a wait for it that fails must not leave it to the tests after.
    addTearDown(() async {
      await answered(
        tester.binding.setSurfaceSize(null),
        'the screen put back to its own size',
      );
    });
    await answered(
      tester.binding.setSurfaceSize(const Size(1000, 4200)),
      'the screen made tall enough for the whole card',
    );

    final EffectsDocument document = await openTextPane(tester, 'Birthday');
    await openCarriedCard(tester);
    await answered(
      document.refresh(),
      'the document read after the card opened',
    );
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
        .opened
        .instance!;
    final List<TemplateControl> fromEngine = await answered(
      instance.controls(),
      'the controls the engine answers for the opened card',
    );
    expect(fromEngine, isNotEmpty, reason: 'the engine answered no controls');
    debugPrint(
      'the engine answered: <String>['
      '${[for (final TemplateControl c in fromEngine) '${c.name} (${c.kind}, ${c.type})']}]',
    );

    // The project's own copies of the picture: what a media control is filled with, which the pane
    // copied into the project's media folder before the engine imported it.
    List<File> copiesOfPicture() => projects
        .listSync(recursive: true)
        .whereType<File>()
        .where((File file) => file.path.endsWith('/media/photo.png'))
        .toList();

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
    for (final TemplateControl control in fromEngine) {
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
      final FrameData before = await frameOf(document, comp);

      await writeIn(
        tester,
        fieldOfControl(name),
        fill,
        check: writeButtonOf(name),
      );
      // The pane is shown what the engine answers the control holds, and it is no longer what it
      // held: what the engine answers back of each type is told below, in its own words.
      await waitFor(
        tester,
        () => shownOf(tester, name) != was,
        'the card answering $name after ${jsonEncode(fill)}',
      );
      // What the engine stored is what was asked for, in the engine's own form, read through the
      // call the card reads with: a text as it was written, line for line (the card's own headline
      // is two lines, which a field of one line would have joined); a colour as its parts, each
      // between nothing and everything, its alpha whole; a number as that number; a file as the item
      // the engine made of the project's own copy of it.
      final List<TemplateControl> readBack = await answered(
        instance.controls(),
        'the controls read back after $name was filled',
      );
      final Object? stored = readBack
          .singleWhere((TemplateControl each) => each.name == name)
          .value;
      switch (control.type) {
        case textControlType:
          expect(stored, fill, reason: name);
        case colourControlType:
          expect(stored, <Matcher>[
            for (int at = 1; at < 7; at += 2)
              closeTo(
                int.parse(fill.substring(at, at + 2), radix: 16) / 255,
                1e-6,
              ),
            equals(1),
          ], reason: name);
        case numberControlType:
          expect(stored, num.parse(fill), reason: name);
        default:
          expect(stored, isA<num>(), reason: '$name holds no item');
          final Object? item = await answered(
            document.engine.item.metadata(
              item: ItemReference.id((stored! as num).toInt()),
            ),
            'the item the engine made of the project\'s copy',
          );
          expect(item, <String, Object?>{
            'item': containsPair(
              'path',
              <String>[for (final File copy in copiesOfPicture()) copy.path]
                  .single,
            ),
            'project': anything,
          }, reason: '$name holds the item of the project\'s copy of the file');
      }
      // And the field shows what the engine stored, in its own words, as the card heard it: a text
      // and a colour as they were written, a number as the engine counts it, and a file as the item
      // the engine made of it, which is no path.
      final String stands = switch (control.type) {
        textControlType || colourControlType => fill,
        _ => '$stored',
      };
      expect(shownIn(tester, fieldOfControl(name)), stands, reason: name);
      expect(shownOf(tester, name), stands, reason: name);
      answeredLines.add(
        '$name (${control.type}): wrote ${jsonEncode(fill)}, held '
        '${jsonEncode(was)}, the pane now shows '
        '${jsonEncode(shownOf(tester, name))}',
      );

      await answered(
        document.refresh(),
        'the document read after $name was filled',
      );
      expect(
        (await frameOf(document, comp)).bytes,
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
        fromEngine
            .where((TemplateControl c) => fillable.contains(c.type))
            .length,
      ),
      reason: 'a control the engine answered a type for stands unfiled',
    );

    // What the media control stands for is the project's own copy of the file: the pane copied it
    // into the project's media folder and asked the engine to import the copy, so the original,
    // anywhere else on the machine, can go and the card still shows the picture.
    expect(
      copiesOfPicture(),
      hasLength(1),
      reason: 'the file was not copied into the project once',
    );
    final FrameData standing = await frameOf(document, comp);
    picture.deleteSync();
    await answered(
      document.refresh(),
      'the document read after the original went',
    );
    expect(
      (await frameOf(document, comp)).bytes,
      standing.bytes,
      reason:
          'the frame is made of the project\'s copy, not of the original file',
    );

    // Every control the engine answered is accounted for, each in its own row and in the engine's
    // order: the fillable ones above, each in the field its type says; the rest shown on the card
    // as ones there is no filling here, each with the words of its own type in its own row.
    final List<TemplateControl> unfilled = fromEngine
        .where((TemplateControl c) => !fillable.contains(c.type))
        .toList();
    expect(cardRows(), <List<String>>[
      for (final TemplateControl control in fromEngine)
        rowOf(control, fillable: fillable.contains(control.type)),
    ], reason: 'a row of the card is not its own control\'s');
    debugPrint(
      'the controls the pane cannot fill: <String>['
      '${[for (final TemplateControl c in unfilled) '${c.name} (${c.type})']}]',
    );
    expect(fields.evaluate().length, filled.length);
  }, timeout: testLimit);

  boundedTestWidgets(
    'a text is written to its own layer though another composition has become the '
    'active one, whose layer at the same place keeps its own',
    (WidgetTester tester) async {
      final EffectsDocument document = await openTextPane(tester, 'Two');
      await answered(
        addTextLayer(document),
        'a text layer added through the pane\'s own calls',
      );
      await answered(
        document.refresh(),
        'the document read after the layer was added',
      );
      await until(tester, theTextField());
      final TextRow row = tester.widget<TextRow>(find.byType(TextRow));
      // A row that writes is one that is still read.
      void heard() {}
      final DocumentSlice<LayerState> read = document
          .composition(row.comp)
          .layer(row.layer)
          .row;
      read.addListener(heard);
      addTearDown(() => read.removeListener(heard));

      // The other composition has as many text layers as the first one's layer counts up to.
      await answered(
        document.engine.comp.new_(name: 'The other'),
        'the second composition made',
      );
      for (int layer = 0; layer < row.layer; layer++) {
        await answered(
          document.engine.layer.newText(),
          'a text layer of the second composition',
        );
      }
      await answered(
        document.refresh(),
        'the document read after the second composition was filled',
      );
      final int other = document.activeComposition.value!.active!;
      expect(other, isNot(row.comp));

      expect(
        await answered(
          writeText(
            document,
            comp: row.comp,
            layer: row.layer,
            text: 'Its own',
          ),
          'the write of the layer\'s own text',
        ),
        anyOf(isNull, 'Its own'),
      );
      Future<List<Object?>> namesOf(int comp) async => switch (await answered(
        document.engine.comp.info(comp: ItemReference.id(comp)),
        'the layers of composition $comp',
      )) {
        {'layers': final List<Object?> layers} => <Object?>[
          for (final Object? layer in layers)
            if (layer case {'name': final Object? name}) name,
        ],
        final Object? answered => fail('comp.info answered $answered'),
      };
      // A text layer is called what its text says until it is given a name of its own.
      expect(await namesOf(row.comp), <String>['Its own']);
      expect(await namesOf(other), isNot(contains('Its own')));
    },
    timeout: testLimit,
  );

  /// That the one card of the pane is gone, and [lines] say why an open is not offered.
  void expectGone({int lines = 1}) {
    expect(find.byType(TemplateInstanceCard), findsNothing);
    expect(find.byType(ApplyField), findsNothing);
    expect(
      find.textContaining('nothing here reads or fills it'),
      findsNWidgets(lines),
    );
  }

  /// Waits [making] of [document]'s engine under [what]'s words, the way the pane's
  /// own round would: the call, then the round it asks for, then the frame that
  /// shows what that round read.
  Future<void> round(
    WidgetTester tester,
    EffectsDocument document,
    Future<void> making,
    String what,
  ) async {
    await answered(making, what);
    await answered(document.refresh(), 'the document read after $what');
    await pumpFrame(
      tester,
      'the frame drawing what the round after $what read',
    );
  }

  /// The project called [name], with the card the app carries opened in its pane of text.
  Future<EffectsDocument> cardOpenedIn(WidgetTester tester, String name) async {
    await parentAsset(cardAsset, stamp: stampAsset, command: cardCommand);
    final EffectsDocument document = await openTextPane(tester, name);
    await openCarriedCard(tester);
    return document;
  }

  boundedTestWidgets('an undo lets a card go, and no redo brings it back', (
    WidgetTester tester,
  ) async {
    final EffectsDocument document = await cardOpenedIn(tester, 'Undone');
    await round(
      tester,
      document,
      document.undo(),
      'an undo through the document',
    );
    expectGone();
    await round(
      tester,
      document,
      document.redo(),
      'a redo through the document',
    );
    expect(document.history.value!.canRedo, isFalse);
    expectGone();
  }, timeout: testLimit);

  boundedTestWidgets(
    'a jump to another branch lets a card go, where that branch has an open of '
    'its own with the same ids',
    (WidgetTester tester) async {
      final EffectsDocument document = await cardOpenedIn(tester, 'Branches');
      TemplateInstance shown() => tester
          .widget<TemplateInstanceCard>(find.byType(TemplateInstanceCard))
          .opened
          .instance!;
      final TemplateInstance first = shown();
      await round(
        tester,
        document,
        first.set('Headline', 'The first'),
        'the headline filled on the first card',
      );
      while (document.history.value!.canUndo) {
        await round(
          tester,
          document,
          document.undo(),
          'an undo back over the steps',
        );
      }
      expectGone();

      await openCarriedCard(tester);
      await until(tester, fieldOfControl('Headline'));
      final TemplateInstance second = shown();
      expect(second.comp, first.comp);

      final HistoryState before = document.history.value!;
      await round(
        tester,
        document,
        document.goTo(before.steps.last),
        'the jump to the branch of the last step',
      );
      final HistoryState now = document.history.value!;
      expect(now.steps, hasLength(before.steps.length));
      expect(now.branches, before.branches);
      expect(now.steps[before.current].label, before.currentStep.label);
      expectGone(lines: 2);
      expect(
        (await answered(
          first.controls(),
          'the first card\'s controls after the jump',
        )).first.value,
        'The first',
        reason:
            'the ids are the first open\'s again, which nothing has written to',
      );
    },
    timeout: testLimit,
  );

  boundedTestWidgets('a composition made for a first text layer and the layer ride one undo '
      'step, one undo takes the pair back, and a refusal of the layer\'s step '
      'leaves neither', (WidgetTester tester) async {
    final EffectsDocument document = await openTextPane(tester, 'Paired');
    void heard() {}
    for (final Listenable read in <Listenable>[
      document.history,
      document.compositions,
    ]) {
      read.addListener(heard);
      addTearDown(() => read.removeListener(heard));
    }

    // The pane's own batch with its layer's step made one the engine refuses, by a key it does not
    // take: the engine rolls the whole batch back, so the composition its first step made is not
    // left without its layer. That is the engine's, which the pane leans on by sending the two as
    // one batch.
    final RunStep layerStep = firstTextSteps.last;
    Object? refusal;
    try {
      await answered(
        document.engine.engine.batch(
          steps: <RunStep>[
            ...firstTextSteps.take(firstTextSteps.length - 1),
            RunStep(
              layerStep.command,
              params: <String, Object?>{...layerStep.params, 'refused': true},
            ),
          ],
          label: addTextWords,
        ),
        'the batch whose layer step the engine refuses',
      );
    } on CraftException catch (refused) {
      refusal = refused;
    }
    expect(
      refusal,
      isA<CraftException>().having(
        (CraftException refused) => refused.message,
        'message',
        contains(layerStep.command),
      ),
    );
    await answered(
      document.refresh(),
      'the document read after the refused batch',
    );
    expect(
      document.history.value!.steps,
      hasLength(1),
      reason: 'the refused batch left a step in the history',
    );
    expect(
      document.compositions.value!.compositions,
      isEmpty,
      reason: 'the refused batch left its composition',
    );

    await tester.tap(find.text('Add text'));
    await until(tester, theTextField());
    expect(
      document.history.value!.steps.length,
      2,
      reason:
          'the composition and its layer were made in one step of the history',
    );
    expect(
      document.history.value!.currentStep.label,
      'Add text',
      reason: 'the step says what it added',
    );

    await round(tester, document, document.undo(), 'the undo of the pair');
    expect(
      document.compositions.value!.compositions,
      isEmpty,
      reason: 'one undo took the composition and its layer back together',
    );
    expect(document.activeComposition.value!.active, isNull);
    expect(find.byType(TextRow), findsNothing);
    expect(
      find.text('Nothing is open to write in'),
      findsOneWidget,
      reason: 'the pane says again that nothing is open to write in',
    );
  }, timeout: testLimit);

  boundedTestWidgets('a new project in this one\'s place lets a card go', (
    WidgetTester tester,
  ) async {
    final EffectsDocument document = await cardOpenedIn(tester, 'Replaced');
    await round(
      tester,
      document,
      document.engine.file.newProject(),
      'a new project in the open project\'s place',
    );
    expectGone();
  }, timeout: testLimit);

  boundedTestWidgets(
    'the project opened again from its file, at the very path, lets a card go',
    (WidgetTester tester) async {
      final EffectsDocument document = await cardOpenedIn(tester, 'Reopened');
      final String path = document.project.value!.path!;
      await round(
        tester,
        document,
        document.engine.file.save(path: path),
        'the project saved to its own path',
      );
      expect(find.byType(TemplateInstanceCard), findsOneWidget);
      await round(
        tester,
        document,
        document.engine.file.open(path: path),
        'the project opened again at its very path',
      );
      expect(document.project.value!.path, path);
      expect(document.history.value!.canUndo, isFalse);
      expectGone();
    },
    timeout: testLimit,
  );

  boundedTestWidgets('a card opened and filled past the steps the engine keeps stays, and is filled '
      'again', (WidgetTester tester) async {
    await parentAsset(cardAsset, stamp: stampAsset, command: cardCommand);
    final EffectsDocument document = await openTextPane(tester, 'Long');
    await round(
      tester,
      document,
      document.engine.comp.new_(name: 'Steps'),
      'the composition made to fill the history',
    );
    int kept = 0;
    // Edits until one more adds no state: the engine keeps as many as it will.
    while (document.history.value!.steps.length > kept) {
      kept = document.history.value!.steps.length;
      await round(
        tester,
        document,
        document.engine.layer.newNull(),
        'an edit past what the engine keeps in its history',
      );
    }
    await openCarriedCard(tester);
    for (final (String control, String text) in <(String, String)>[
      ('Headline', 'Kept'),
      ('Handle', '@kept'),
    ]) {
      await writeIn(
        tester,
        fieldOfControl(control),
        text,
        check: writeButtonOf(control),
      );
      await waitFor(
        tester,
        () => shownOf(tester, control) == text,
        'the card answering $control after ${jsonEncode(text)}',
      );
    }
    expect(document.history.value!.steps, hasLength(kept));
    expect(find.byType(TemplateInstanceCard), findsOneWidget);
  }, timeout: testLimit);

  boundedTestWidgets(
    'an instance the engine no longer holds is shown gone, in the words '
    'the engine answers it gone with',
    (WidgetTester tester) async {
      final EffectsDocument document = await cardOpenedIn(tester, 'Away');
      final int comp = document.activeComposition.value!.active!;
      // A Set crosses no JSON: the engine's keys take lists, and the ids go as a list.
      await round(
        tester,
        document,
        document.engine.project.delete(
          items: <ItemReference>[ItemReference.id(comp)],
        ),
        'the deletion of the instance\'s composition',
      );
      // The card stands at first: a deletion is an edit, and what the engine holds of the instance
      // is asked of it when someone asks.
      expect(find.byType(TemplateInstanceCard), findsOneWidget);
      final Finder read = find.byTooltip('Read its controls');
      await tester.ensureVisible(read);
      await settleFrames(
        tester,
        'the scroll to Read its controls come to rest',
      );
      await tester.tap(read);
      await waitFor(
        tester,
        () => find.textContaining(goneWords).evaluate().isNotEmpty,
        'the card shown gone',
      );
      expectGone();
    },
    timeout: testLimit,
  );
}
