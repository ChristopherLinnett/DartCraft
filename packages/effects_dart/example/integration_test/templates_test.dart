// Templates on a device, against a running EffectCraft engine: the parent's own Birthday Card is
// opened, its controls are set and read back, it is rendered to files with progress, and a render
// is cancelled. Nothing in this file asks which platform it runs on.
//
// The template is the parent's, made by its recipe and put in `assets/templates/` by
// `tool/birthday_card.dart`, which the repository never commits and the package never publishes.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/card_asset.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'card.dart';
import 'parent_assets.dart';
import 'support.dart';

/// The frames the card has: 6 seconds at 30 frames a second.
const int cardFrames = 180;

/// A folder an engine is started in, with the Birthday Card in it, and the folder an engine's
/// renders go to.
final class CardFolders {
  CardFolders._(this.scratch, this.template, this.out);

  /// Makes the folders, copies the card out of the app's assets into them, and removes them when
  /// the test ends.
  static Future<CardFolders> make() async {
    final Directory scratch = Directory.systemTemp.createTempSync('card-');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final Uint8List card = await parentAsset(
      cardAsset,
      stamp: stampAsset,
      command: cardCommand,
    );
    final File template =
        File('${scratch.path}/container/Birthday Card.ectemplate')
          ..createSync(recursive: true)
          ..writeAsBytesSync(card);
    final Directory out = Directory('${scratch.path}/container/out')
      ..createSync();
    return CardFolders._(scratch, template, out);
  }

  /// The folder the engine is started in.
  String get container => '${scratch.path}/container';

  /// The folder the engine is started in as the engine names it when it refuses a path outside:
  /// with every link resolved, which an Android app's cache folder has (`/data/user/0` is
  /// `/data/data`).
  String get resolvedContainer =>
      Directory(container).resolveSymbolicLinksSync();

  /// The temporary folder that holds it.
  final Directory scratch;

  /// The Birthday Card, in the container.
  final File template;

  /// Where renders go, in the container.
  final Directory out;

  /// A picture of one colour, in the container, as a PNG the engine imports.
  Future<File> picture(String name, ui.Color color) async =>
      File('$container/$name')..writeAsBytesSync(await pngOf(color));
}

/// Starts an engine in [folders]' container, which ends with the test.
Future<EffectsEngine> startedIn(CardFolders folders) async {
  final EffectsEngine engine = await EffectsEngine.start(
    folders: foldersIn(folders.container),
  );
  addTearDown(engine.shutDown);
  return engine;
}

/// The control of [controls] named [name].
TemplateControl controlNamed(List<TemplateControl> controls, String name) =>
    controls.singleWhere((TemplateControl control) => control.name == name);

/// The id of the item of [engine]'s project that is called [name], which is how a media control
/// names what it shows.
Future<num> itemNamed(EffectsEngine engine, String name) async {
  final Object? summary = await engine.project.summary();
  if (summary case {'items': final List<Object?> items}) {
    for (final Object? item in items) {
      if (item case {'name': final String found, 'id': final num id}
          when found == name) {
        return id;
      }
    }
  }
  fail('the project holds no item called $name: $summary');
}

/// Matches the refusal of a command the engine ran: of [command], with [detail] as the command's
/// own sentence, which its message follows with the command's name before it.
Matcher commandRefused(String command, String detail) =>
    isA<CommandFailedException>()
        .having((CommandFailedException e) => e.step, 'step', isNull)
        .having((CommandFailedException e) => e.command, 'command', command)
        .having((CommandFailedException e) => e.detail, 'detail', detail)
        .having(
          (CommandFailedException e) => e.message,
          'message',
          '$command: $detail',
        );

/// Matches the refusal of a media file that did not import, which the package makes in the words
/// of the engine's own template runner: the command `file.import`, with [words] as both its
/// detail and its message.
Matcher importRefused(String words) => isA<CommandFailedException>()
    .having((CommandFailedException e) => e.step, 'step', isNull)
    .having((CommandFailedException e) => e.command, 'command', 'file.import')
    .having((CommandFailedException e) => e.detail, 'detail', words)
    .having((CommandFailedException e) => e.message, 'message', words);

/// Matches a typed refusal of a kind that holds its detail, with exactly [detail].
Matcher refusedAs<T extends CraftException>(String detail) => isA<T>().having(
  (T e) => switch (e) {
    InvalidParamsException(:final String detail) => detail,
    NotFoundException(:final String detail) => detail,
    IoException(:final String detail) => detail,
    _ => 'a kind with no detail',
  },
  'detail',
  detail,
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  group('on an engine', () {
    late CardFolders folders;
    late EffectsEngine engine;
    late File red;
    late File blue;

    setUp(() async {
      folders = await CardFolders.make();
      engine = await startedIn(folders);
      red = await folders.picture('red.png', const ui.Color(0xFFCC2222));
      blue = await folders.picture('blue.png', const ui.Color(0xFF2222CC));
    });

    test('opens the parent\'s Birthday Card, sets its text control and its '
        'media control, and reads both back', () async {
      final TemplateInstance card = await openCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
      );
      expect(card.comp, isA<ItemReference>());
      for (final Object? warning in card.warnings) {
        expect(warning, isA<Map<String, Object?>>());
      }

      List<TemplateControl> controls = await card.controls();
      // In the template's order, which a list in the reply holds on every platform, whatever order
      // the keys of each control come in.
      expect(controls.map((TemplateControl control) => control.name), <String>[
        'Headline',
        'Handle',
        'Accent Color',
        'Name',
        'Photo',
      ]);
      TemplateControl name = controlNamed(controls, 'Name');
      expect(name.type, 'text');
      expect(name.kind, 'mirror');
      expect(name.value, 'Sam');
      expect(name.overridden, isTrue);
      expect(
        controlNamed(controls, 'Headline').value,
        'Sam',
        reason: 'the Name control mirrors the Headline\'s property',
      );
      final TemplateControl untouched = controlNamed(controls, 'Handle');
      expect(untouched.value, '@yourhandle');
      expect(untouched.overridden, isFalse);
      TemplateControl photo = controlNamed(controls, 'Photo');
      expect(photo.type, 'media');
      expect(photo.overridden, isTrue);
      final num redItem = await itemNamed(engine, 'red.png');
      expect(photo.value, isA<num>());
      expect(
        photo.value,
        redItem,
        reason: 'the control shows what was imported',
      );

      // A control is set after the open too, one of the colour kind among them, and a media
      // control points at what a second file imports as.
      await card.set('Name', 'Wilma');
      await card.set('Accent Color', const HexColor('#00ff00'));
      await card.setMedia('Photo', blue.path);
      controls = await card.controls();
      name = controlNamed(controls, 'Name');
      expect(name.value, 'Wilma');
      final Object? accent = controlNamed(controls, 'Accent Color').value;
      expect(accent, isA<List<Object?>>());
      expect(
        (accent! as List<Object?>).map((Object? part) => part! as num),
        orderedEquals(<Matcher>[
          closeTo(0, 0.01),
          closeTo(1, 0.01),
          closeTo(0, 0.01),
          closeTo(1, 0.01),
        ]),
      );
      photo = controlNamed(controls, 'Photo');
      final num blueItem = await itemNamed(engine, 'blue.png');
      expect(blueItem, isNot(redItem));
      expect(photo.value, blueItem);
    });

    test('finds a control by its name in any case', () async {
      final TemplateInstance card = await openCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
      );
      await card.set('name', 'Lower');
      expect(controlNamed(await card.controls(), 'Name').value, 'Lower');
    });

    test('refuses what the engine refuses, as the error of its kind, in its '
        'words', () async {
      final TemplateInstance card = await openCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
      );
      const String controls =
          '(controls: Headline, Handle, Accent Color, Name, Photo)';
      // A control the template lacks.
      await expectLater(
        card.set('Nope', 'x'),
        throwsA(
          refusedAs<NotFoundException>(
            'essential.set: no control named `Nope` $controls',
          ),
        ),
      );
      await expectLater(
        card.setMedia('Nope', red.path),
        throwsA(
          refusedAs<NotFoundException>(
            'essential.set: no control named `Nope` $controls',
          ),
        ),
      );
      await expectLater(
        engine.templates.open(
          folders.template.path,
          values: <String, Object?>{'Nope': 'x'},
        ),
        throwsA(
          refusedAs<NotFoundException>(
            'essential.set: no control named `Nope` $controls',
          ),
        ),
      );
      // A value that does not suit its control.
      await expectLater(
        card.set('Name', 5),
        throwsA(
          commandRefused(
            'essential.set',
            'invalid parameters for `prop.set`: can\'t use 5 for a text property',
          ),
        ),
      );
      await expectLater(
        card.set('Accent Color', 'notacolour'),
        throwsA(
          commandRefused(
            'essential.set',
            'invalid parameters for `prop.set`: can\'t use "notacolour" for a color property',
          ),
        ),
      );
      final Object? before = await engine.project.summary();
      await expectLater(
        engine.templates.open(
          folders.template.path,
          values: <String, Object?>{'Photo': 5},
        ),
        throwsA(
          refusedAs<InvalidParamsException>(
            'control `Photo` is a media control: give it a file path',
          ),
        ),
      );
      expect(
        await engine.project.summary(),
        before,
        reason: 'a value that does not suit is refused before any import',
      );
    });

    test('refuses a media file that does not import, in the words of the '
        'engine\'s own template runner, and sets nothing', () async {
      final TemplateInstance card = await openCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
      );
      final File notMedia = File('${folders.container}/notmedia.txt')
        ..writeAsStringSync('hello');
      final File absent = File('${folders.container}/none.png');
      await expectLater(
        card.setMedia('Photo', notMedia.path),
        throwsA(
          importRefused(
            'control `Photo`: cannot import ${notMedia.path}: '
            '"${notMedia.path}: unsupported media: notmedia.txt: '
            'unrecognised format"',
          ),
        ),
      );
      await expectLater(
        card.setMedia('Photo', absent.path),
        throwsA(
          importRefused(
            'control `Photo`: cannot import ${absent.path}: '
            '"${absent.path}: I/O error: ${absent.path}: No such file or '
            'directory (os error 2)"',
          ),
        ),
      );
      expect(
        controlNamed(await card.controls(), 'Photo').value,
        await itemNamed(engine, 'red.png'),
        reason: 'the control still shows the picture before the refusals',
      );
    });

    Future<void> undoAll() async {
      Future<num> steps() async => switch (await engine.edit.history.list()) {
        {'current': final num current} => current,
        final Object? answered => fail('the history answered $answered'),
      };
      while (await steps() > 0) {
        await engine.edit.undo();
      }
    }

    Future<TemplateInstance> open() =>
        engine.templates.open(folders.template.path);

    String saved() => '${folders.container}/saved.ecproj';

    // `TemplateInstance.setMedia` is an import and a set of the item it made, and what the docs of it
    // say of the calls the engine takes between the two is the engine's own refusal of that set.
    group('refuses the set of an item whose import was followed by', () {
      for (final (
            String what,
            Future<TemplateInstance?> Function() between,
            String words,
          )
          in <(String, Future<TemplateInstance?> Function(), String)>[
            (
              'an undo past the open',
              () async {
                await undoAll();
                return null;
              },
              'no composition',
            ),
            (
              'the same, and another open',
              () async {
                await undoAll();
                return open();
              },
              'replacement media must be footage with video',
            ),
            (
              'a new project',
              () async {
                await engine.file.newProject();
                return null;
              },
              'no composition',
            ),
            (
              'a new project, and another open',
              () async {
                await engine.file.newProject();
                return open();
              },
              'replacement media must be footage with video',
            ),
            (
              'the project opened as it was saved before the import',
              () async {
                await engine.file.open(path: saved());
                return null;
              },
              'replacement media must be footage with video',
            ),
          ]) {
        test(what, () async {
          final TemplateInstance card = await open();
          await engine.file.saveAs(path: saved());
          final Object? imported = await engine.file.import_(
            paths: <String>[red.path],
          );
          final Object? item = switch (imported) {
            {'items': [final Object? item]} => item,
            _ => fail('the import answered $imported'),
          };
          final TemplateInstance? again = await between();
          if (again != null) {
            expect(
              (again.comp, again.layer),
              (card.comp, card.layer),
              reason: 'the engine gave the ids of the first open out again',
            );
          }
          Future<Object?> photo() async =>
              controlNamed(await card.controls(), 'Photo').value;
          final Object? before = words == 'no composition'
              ? null
              : await photo();
          await expectLater(
            engine.essential.set_(
              layer: card.layer,
              control: const ItemReference.name('Photo'),
              item: item,
              extra: <String, Object?>{'comp': card.comp},
            ),
            throwsA(
              isA<CraftException>().having(
                (CraftException refusal) => refusal.message,
                'message',
                contains(words),
              ),
            ),
          );
          if (before != null) expect(await photo(), before);
        });
      }
    });

    // The one case the refusals above leave, and the one exception the docs of `setMedia` name:
    // a project in which the import's item id has been given out again. The engine took every
    // refusal above from what the footage behind the number was; here the number itself comes
    // back, on another footage, and the set that a pending fill sends lands on what it names now.
    test('lets a set naming a reused item id land on the footage the id holds by then', () async {
      final TemplateInstance card = await open();
      final Object? firstItem = switch (await engine.file.import_(
        paths: <String>[red.path],
      )) {
        {'items': [final Object? item]} => item,
        final Object? answered => fail('the import answered $answered'),
      };
      await engine.essential.set_(
        layer: card.layer,
        control: const ItemReference.name('Photo'),
        item: firstItem,
        extra: <String, Object?>{'comp': card.comp},
      );

      // The open is undone and the template opened again, as in the refusals above; what differs
      // is the import after it, which the engine gives the undone import's id again.
      await undoAll();
      final TemplateInstance again = await open();
      expect(
        (again.comp, again.layer),
        (card.comp, card.layer),
        reason: 'the engine gave the ids of the first open out again',
      );
      final Object? secondItem = switch (await engine.file.import_(
        paths: <String>[blue.path],
      )) {
        {'items': [final Object? item]} => item,
        final Object? answered => fail('the import answered $answered'),
      };
      expect(
        secondItem,
        firstItem,
        reason: 'the engine gave the item id of the undone import out again',
      );

      // The set names the number, not the footage it first saw: it lands, on what the number
      // names by then, which is all the docs of `setMedia` promise of a reused id.
      await engine.essential.set_(
        layer: card.layer,
        control: const ItemReference.name('Photo'),
        item: firstItem,
        extra: <String, Object?>{'comp': card.comp},
      );
      expect(
        controlNamed(await card.controls(), 'Photo').value,
        await itemNamed(engine, 'blue.png'),
        reason: 'the set wrote the footage the reused id had been given to',
      );
    });

    test('refuses a template the engine cannot read: one that is no template, '
        'one that is not there and one outside its folders', () async {
      final File notTemplate = File('${folders.container}/notmedia.txt')
        ..writeAsStringSync('hello');
      await expectLater(
        engine.templates.open(notTemplate.path),
        throwsA(
          commandRefused(
            'essential.importTemplate',
            'not an EffectCraft template (no manifest.json)',
          ),
        ),
      );
      final String absent = '${folders.container}/none.ectemplate';
      await expectLater(
        engine.templates.open(absent),
        throwsA(
          refusedAs<IoException>(
            'cannot read $absent: No such file or directory (os error 2)',
          ),
        ),
      );
      await expectLater(
        engine.templates.open('/etc/hosts'),
        throwsA(
          refusedAs<IoException>(
            'cannot read `/etc/hosts`: it is outside the automation roots '
            '(automation read roots: ${folders.resolvedContainer}, '
            '${folders.resolvedContainer})',
          ),
        ),
      );
    });

    test('refuses a call of the template methods that the typed calls do not '
        'make, through the generic doors, in the engine\'s words', () async {
      final String path = folders.template.path;
      for (final (Map<String, Object?> params, String words)
          in <(Map<String, Object?>, String)>[
            (<String, Object?>{}, '`template.open`: needs a `template`'),
            (
              <String, Object?>{
                'template': path,
                'values': <Object?>[1],
              },
              '`template.open`: `values` must be a JSON object mapping control '
                  'names to values',
            ),
            (
              <String, Object?>{'template': path, 'frame': <String, Object?>{}},
              '`template.open`: unknown parameter(s) `frame`',
            ),
          ]) {
        await expectLater(
          engine.request('template.open', params),
          throwsA(refusedAs<InvalidParamsException>(words)),
        );
      }
      for (final (Map<String, Object?> params, String words)
          in <(Map<String, Object?>, String)>[
            (
              <String, Object?>{'template': path},
              '`template.render`: needs an `output` request',
            ),
            (
              <String, Object?>{'template': path, 'frame': <String, Object?>{}},
              '`template.render`: unknown parameter(s) `frame`',
            ),
          ]) {
        final EngineJob job = await engine.job('template.render', params);
        await expectLater(
          job.result,
          throwsA(refusedAs<InvalidParamsException>(words)),
        );
      }
    });

    test('renders the card to a file with progress, and answers where it '
        'wrote it', () async {
      final String file = '${folders.out.path}/card.mp4';
      final EngineJob job = await renderCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
        output: <String, Object?>{'output': file, 'format': 'h264'},
      );
      expect(job.method, 'template.render');
      final List<Progress> reports = <Progress>[];
      job.progress.listen(reports.add);
      final Object? answer = await job.result;
      if (answer case {
        'rendered': [{'output': final String written}],
        'warnings': final List<Object?> warnings,
      }) {
        expect(written, file);
        expect(warnings, isEmpty);
      } else {
        fail('the render answered $answer');
      }
      expect(File(file).existsSync(), isTrue);
      expect(File(file).lengthSync(), greaterThan(0));
      expect(reports, isNotEmpty, reason: 'the engine pushed progress');
      expect(
        reports.map((Progress report) => report.total),
        contains(cardFrames),
        reason: 'a report counted the frames of the card',
      );
      for (int index = 1; index < reports.length; index++) {
        expect(
          reports[index].done,
          greaterThanOrEqualTo(reports[index - 1].done),
        );
      }
    });

    test(
      'renders the frames of the card to the files the request names',
      () async {
        final EngineJob job = await renderCard(
          engine,
          template: folders.template,
          name: 'Sam',
          photo: red.path,
          output: <String, Object?>{
            'output': '${folders.out.path}/frame.png',
            'format': 'png',
          },
        );
        await job.result;
        expect(<String>[
          for (final FileSystemEntity file in folders.out.listSync())
            if (file.path.contains('/frame_')) file.path,
        ], hasLength(cardFrames));
      },
    );

    test('a render asked to end ends as it was answered, and holds its '
        'output to nothing or the finished frames', () async {
      final EngineJob job = await renderCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
        // Four times the frames, so the render is long enough that the ask below meets it
        // writing: how long is no proof of where the ask lands against its end, and what
        // follows holds either way it lands.
        output: <String, Object?>{
          'output': '${folders.out.path}/stopped.png',
          'format': 'png',
          'fps': 120,
        },
      );
      final Completer<void> started = Completer<void>();
      job.progress.listen((Progress report) {
        if (report.done > 0 && !started.isCompleted) started.complete();
      });
      await started.future.timeout(patience);
      await job.cancel();
      await expectEndedExport(
        out: folders.out,
        name: 'stopped.png',
        endedDone: await endsDone(job.result),
        pngFrames: cardFrames * 4,
      );
    });

    test('lists a group and a comment of the template, which hold no value, '
        'in their place among the controls', () async {
      final TemplateInstance card = await openCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
      );
      final Object? read = await engine.essential.instance(
        layer: card.layer,
        extra: <String, Object?>{'comp': card.comp},
      );
      final num source = switch (read) {
        {'comp': final num comp} => comp,
        _ => fail('the instance names no source composition: $read'),
      };
      await engine.essential.addGroup(comp: source, name: 'Section');
      await engine.essential.addComment(comp: source, text: 'A note');
      final List<TemplateControl> controls = await card.controls();
      expect(controls.map((TemplateControl control) => control.kind), <String>[
        'property',
        'property',
        'property',
        'mirror',
        'media',
        'group',
        'comment',
      ]);
      for (final TemplateControl control in controls.skip(5)) {
        expect(control.type, isNull);
        expect(control.path, isNull);
        expect(control.value, isNull);
      }
    });

    test('a control\'s path and the instance\'s layer reach its property '
        'through the engine\'s own read and write', () async {
      final TemplateInstance card = await openCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
      );
      final TemplateControl headline = controlNamed(
        await card.controls(),
        'Headline',
      );
      expect(
        (await engine.get(
          path: headline.path!,
          layer: card.layer,
          comp: card.comp,
        ))['value'],
        'Sam',
      );
      final Map<String, Object?> keyed = await engine.set(
        path: headline.path!,
        layer: card.layer,
        comp: card.comp,
        value: 'Keyed',
        time: 1,
      );
      expect(keyed['animated'], isTrue);
    });

    test('a render over a file replaces it, and one asked to end leaves that '
        'name empty or holding its finished file', () async {
      final File replaced = File('${folders.out.path}/replaced.mp4')
        ..writeAsStringSync('the file before');
      final EngineJob over = await renderCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
        output: <String, Object?>{'output': replaced.path, 'format': 'h264'},
      );
      await over.result;
      // The render's own whole card stands at the name it replaced: the engine's read says so.
      await expectFinishedMovie(
        engine,
        path: replaced.path,
        width: 1080,
        height: 1080,
        frames: cardFrames,
      );

      final File removed = File('${folders.out.path}/removed.mp4')
        ..writeAsStringSync('the file before');
      final EngineJob asked = await renderCard(
        engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
        output: <String, Object?>{
          'output': removed.path,
          'format': 'h264',
          'fps': 120,
        },
      );
      final Completer<void> started = Completer<void>();
      asked.progress.listen((Progress report) {
        if (report.done > 0 && !started.isCompleted) started.complete();
      });
      await started.future.timeout(patience);
      await asked.cancel();
      // The render had reached that name — a frame was reported — so the planted file before it
      // is one the render took over, and none of it may stand. What may stand there is what the
      // helper holds, by the contract: none of the render, or the render whole; and whatever
      // stands is read back through the engine, so a part of the render — or a file that was
      // never one — fails by name.
      await expectEndedExport(
        out: folders.out,
        name: 'removed.mp4',
        endedDone: await endsDone(asked.result),
        movie: (
          engine: engine,
          width: 1080,
          height: 1080,
          frames: cardFrames * 4,
        ),
      );
    });

    test('refuses a render request the engine refuses, as the failure of the '
        'job\'s result, in its words', () async {
      final String path = folders.template.path;
      for (final (Map<String, Object?> output, Matcher refused)
          in <(Map<String, Object?>, Matcher)>[
            (
              <String, Object?>{},
              refusedAs<InvalidParamsException>(
                '`export`: `output` is required (or `queue`)',
              ),
            ),
            (
              <String, Object?>{
                'output': '${folders.out.path}/x.mp4',
                'comp': 1,
              },
              refusedAs<InvalidParamsException>(
                '`template.render`: `output` cannot name `comp`: a template '
                'renders a new instance',
              ),
            ),
            (
              <String, Object?>{'output': path},
              refusedAs<InvalidParamsException>(
                '`template.render`: `output` $path would overwrite `template` $path',
              ),
            ),
            (
              <String, Object?>{
                'output': '${folders.out.path}/x.mp4',
                'end': 'x',
              },
              refusedAs<InvalidParamsException>(
                '`export`: `end` must be a number',
              ),
            ),
            (
              <String, Object?>{'output': '/tmp/x.mp4', 'format': 'h264'},
              refusedAs<IoException>(
                'cannot write `/tmp/x.mp4`: it is outside the automation roots '
                '(automation write roots: ${folders.resolvedContainer})',
              ),
            ),
          ]) {
        final EngineJob job = await engine.templates.render(
          path,
          output: output,
        );
        await expectLater(job.result, throwsA(refused), reason: '$output');
      }
      expect(folders.out.listSync(), isEmpty);
    });
  });

  group('through a document', () {
    late CardFolders folders;
    late EffectsDocument document;
    late File red;

    setUp(() async {
      folders = await CardFolders.make();
      document = await EffectsDocument.start(
        folders: foldersIn(folders.container),
      );
      addTearDown(document.dispose);
      // A slice is read only while it is listened to.
      for (final Listenable slice in <Listenable>[
        document.project,
        document.compositions,
        document.activeComposition,
        document.history,
        document.jobs,
      ]) {
        slice.addListener(() {});
      }
      red = await folders.picture('red.png', const ui.Color(0xFFCC2222));
      await document.refresh();
    });

    /// The labels of the undo steps the history shows.
    List<String> steps() => <String>[
      for (final HistoryStep step in document.history.value!.steps) step.label,
    ];

    test('an opened template changes the document: its slices show the '
        'template\'s composition and the wrapper the instance plays in, which '
        'is the active one, and the undo steps the open made', () async {
      expect(document.compositions.value!.compositions, isEmpty);
      expect(document.project.value!.dirty, isFalse);
      expect(steps(), <String>['Original']);

      final TemplateInstance card = await document.engine.templates.open(
        folders.template.path,
        values: <String, Object?>{'Name': 'Sam'},
      );
      await document.refresh();

      final int wrapper = switch (card.comp.toJson()) {
        final int id => id,
        _ => fail('the instance\'s composition is named by its id'),
      };
      final List<CompositionSummary> compositions =
          document.compositions.value!.compositions;
      expect(compositions, hasLength(2));
      final CompositionSummary instance = compositions.singleWhere(
        (CompositionSummary composition) => composition.id == wrapper,
      );
      expect(instance.name, 'Social Square');
      expect(instance.layerCount, 1, reason: 'the wrapper holds the instance');
      final CompositionSummary template = compositions.singleWhere(
        (CompositionSummary composition) => composition.id != wrapper,
      );
      expect(template.name, 'Social Square');
      expect(template.layerCount, greaterThan(1));
      expect(document.activeComposition.value!.active, wrapper);
      expect(document.project.value!.dirty, isTrue);
      expect(
        steps(),
        containsAllInOrder(<String>[
          'Original',
          'Import Template',
          'Change Property',
        ]),
      );

      final int before = steps().length;
      await card.set('Name', 'Wilma');
      await document.refresh();
      expect(steps().length, greaterThan(before));
      expect(steps().last, 'Change Property');
      await card.setMedia('Photo', red.path);
      await document.refresh();
      expect(steps().sublist(steps().length - 2), <String>[
        'Import',
        'Replace Media',
      ]);
    });

    test(
      'a template\'s frame, which only the generic call can ask for, changes '
      'the document as an open does: with no refresh asked for, its slices '
      'show the instance and its undo steps, and a frame of that instance '
      'adds nothing more',
      () async {
        for (final FrameLayout layout in FrameLayout.values) {
          final int before = steps().length;
          final int held = document.compositions.value!.compositions.length;
          // The round that follows the call tells the history of the steps the instance took.
          final Future<void> told = nextChangeOf(document.history);
          final FrameData frame = await document.engine.frame(<String, Object?>{
            'template': folders.template.path,
            'values': <String, Object?>{'Name': 'Sam'},
            'frame': <String, Object?>{'time': 1, 'maxSide': 64},
          }, layout);
          await told;
          expect((frame.width, frame.height, frame.layout), (64, 64, layout));
          expect(
            steps().skip(before),
            containsAllInOrder(<String>['Import Template', 'Change Property']),
          );
          final List<CompositionSummary> compositions =
              document.compositions.value!.compositions;
          expect(compositions, hasLength(held + 2));
          final int? active = document.activeComposition.value!.active;
          expect(
            compositions
                .skip(held)
                .map((CompositionSummary composition) => composition.id),
            contains(active),
          );

          // The instance is what a frame of the active composition is of, and that frame is the same.
          final List<String> after = steps();
          final FrameData again = await document.engine.frame(<String, Object?>{
            'time': 1,
            'maxSide': 64,
          }, layout);
          expect(again.bytes, frame.bytes);
          await document.refresh();
          expect(steps(), after);
          expect(
            document.compositions.value!.compositions,
            hasLength(compositions.length),
          );
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('a render is an export of the jobs slice, from its start through its '
        'progress to its end, and its undo step shows once it ends', () async {
      expect(document.jobs.value!.exports, isEmpty);
      final EngineJob job = await renderCard(
        document.engine,
        template: folders.template,
        name: 'Sam',
        photo: red.path,
        output: <String, Object?>{
          'output': '${folders.out.path}/card.mp4',
          'format': 'h264',
        },
      );
      final List<ExportState> states = <ExportState>[];
      void seen() {
        final List<ExportState> exports = document.jobs.value!.exports;
        if (exports.isNotEmpty &&
            (states.isEmpty || states.last != exports.last)) {
          states.add(exports.last);
        }
      }

      document.jobs.addListener(seen);
      seen();
      await job.result;
      await document.refresh();
      seen();

      expect(states.first.id, job.id);
      expect(
        states.first.phase,
        anyOf(ExportPhase.running, ExportPhase.succeeded),
      );
      expect(states.last.phase, ExportPhase.succeeded);
      expect(document.jobs.value!.exports.single.id, job.id);
      expect(document.jobs.value!.isBusy, isFalse);
      expect(steps(), contains('Add to Render Queue'));
    });

    /// Matches the engine's own refusal of a composition that is not there.
    Matcher noComposition(TemplateInstance card) =>
        refusedAs<NotFoundException>('no composition ${card.comp.toJson()}');

    /// Undoes [count] steps of the engine's history.
    Future<void> undo(int count) async {
      for (int step = 0; step < count; step++) {
        await document.engine.edit.undo();
      }
    }

    test('an undone open is refused as the engine refuses it, and a redo '
        'brings it back', () async {
      final EffectsEngine engine = document.engine;
      final int before = steps().length;
      final TemplateInstance card = await engine.templates.open(
        folders.template.path,
      );
      await document.refresh();
      final int made = steps().length - before;
      await undo(made);
      await document.refresh();
      expect(document.compositions.value!.compositions, isEmpty);
      await expectLater(card.controls(), throwsA(noComposition(card)));

      for (int step = 0; step < made; step++) {
        await engine.edit.redo();
      }
      await card.set('Name', 'Back');
      expect(controlNamed(await card.controls(), 'Name').value, 'Back');
    });

    test('a deleted composition\'s instance is refused while another is '
        'active, and that other is untouched', () async {
      final EffectsEngine engine = document.engine;
      final TemplateInstance deleted = await engine.templates.open(
        folders.template.path,
      );
      final TemplateInstance other = await engine.templates.open(
        folders.template.path,
      );
      await engine.project.delete(items: <Object?>[deleted.comp]);
      await document.refresh();
      expect(
        document.compositions.value!.compositions.map(
          (CompositionSummary composition) => composition.id,
        ),
        isNot(contains(deleted.comp.toJson())),
      );
      await expectLater(
        deleted.set('Name', 'Gone'),
        throwsA(noComposition(deleted)),
      );
      await expectLater(deleted.controls(), throwsA(noComposition(deleted)));
      expect(controlNamed(await other.controls(), 'Name').overridden, isFalse);
    });

    test('two open instances each keep to their own composition', () async {
      final EffectsEngine engine = document.engine;
      final TemplateInstance first = await engine.templates.open(
        folders.template.path,
      );
      final TemplateInstance second = await engine.templates.open(
        folders.template.path,
      );
      expect(first.comp, isNot(second.comp));
      await first.set('Name', 'First');
      await second.set('Name', 'Second');
      expect(controlNamed(await first.controls(), 'Name').value, 'First');
      expect(controlNamed(await second.controls(), 'Name').value, 'Second');
    });

    test('an instance of an engine that ended is a typed refusal', () async {
      final TemplateInstance card = await document.engine.templates.open(
        folders.template.path,
      );
      await document.engine.shutDown();
      await expectLater(card.controls(), throwsA(isA<CraftException>()));
      await expectLater(
        card.set('Name', 'Late'),
        throwsA(isA<CraftException>()),
      );
      await expectLater(
        card.setMedia('Photo', red.path),
        throwsA(isA<CraftException>()),
      );
    });

    test('a render started while an export runs and the export both finish, '
        'and the jobs slice holds both to their ends', () async {
      final EffectsEngine engine = document.engine;
      final TemplateInstance card = await engine.templates.open(
        folders.template.path,
      );
      final EngineJob export = await engine.export(
        comp: card.comp,
        output: '${folders.out.path}/export.mp4',
        format: RenderQueueAddFormat.h264,
      );
      final EngineJob render = await engine.templates.render(
        folders.template.path,
        output: <String, Object?>{
          'output': '${folders.out.path}/render.mp4',
          'format': 'h264',
        },
      );
      // Which of the two the engine takes first is not held: each start crosses on a call of its
      // own, and the native side hands each to a thread of its own.
      await Future.wait(<Future<Object?>>[export.result, render.result]);
      expect(File('${folders.out.path}/export.mp4').existsSync(), isTrue);
      expect(File('${folders.out.path}/render.mp4').existsSync(), isTrue);
      await document.refresh();
      expect(
        document.jobs.value!.exports.map((ExportState state) => state.id),
        <int>[export.id, render.id],
      );
      expect(
        document.jobs.value!.exports.map((ExportState state) => state.phase),
        everyElement(ExportPhase.succeeded),
      );
    });
  });
}
