// The example editor with no device: its projects' folders, what it makes of an engine's answers,
// and its screens over an engine that stands in for one. `integration_test/editor_test.dart` runs
// it over a real one.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart_example/editor/common/app_folders.dart';
import 'package:effects_dart_example/editor/common/edit_turn.dart';
import 'package:effects_dart_example/editor/common/editor_environment.dart';
import 'package:effects_dart_example/editor/common/editor_part.dart';
import 'package:effects_dart_example/editor/common/last_name.dart';
import 'package:effects_dart_example/editor/common/leave_finishes.dart';
import 'package:effects_dart_example/editor/common/media_source.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/editor_app.dart';
import 'package:effects_dart_example/editor/common/media_importer.dart';
import 'package:effects_dart_example/editor/shell/parts.dart';
import 'package:effects_dart_example/editor/shell/workspace_layout.dart';
import 'package:effects_dart_example/editor/shell/workspace_screen.dart';
import 'package:effects_dart_example/editor/timeline/timeline_pane.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/sent_params.dart';
import '../integration_test/timeline_steps.dart';
import 'stand_in_engine.dart';
import 'timeline_fake.dart';

/// What an engine answers an import it made an item of.
const Map<String, Object?> imported = <String, Object?>{
  'items': <Object?>[1],
  'errors': <Object?>[],
};

/// The request an import of the copy [name] in the project's [media] folder sends the engine, as
/// the tests read what it was sent.
Map<String, Object?> importOf(Directory media, String name) =>
    <String, Object?>{
      'command': EngineCommandIds.fileImport,
      'params': <String, Object?>{
        FileImportKeys.paths: <String>['${media.path}/$name'],
      },
    };

/// The media [sources] name, as a source of its own offers it.
final class Offering implements MediaSource {
  const Offering(this.offered);

  final FutureOr<List<MediaOffer>> Function() offered;

  @override
  Future<List<MediaOffer>> offers() async => offered();
}

/// An offer called [name] whose copy holds one byte, and fails with what [copying] throws.
MediaOffer offerOf(String name, {FutureOr<void> Function()? copying}) =>
    MediaOffer(
      name: name,
      copyTo: (File destination) async {
        await destination.writeAsBytes(<int>[1]);
        await copying?.call();
      },
    );

void main() {
  late Directory root;
  late ProjectStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('editor-');
    store = ProjectStore(Directory('${root.path}/projects'));
  });
  tearDown(() => root.deleteSync(recursive: true));

  /// A project of the store that is open over [engine].
  Future<ProjectSession> sessionOver(StandInEngine engine) async =>
      ProjectSession.begin(
        await store.create('Open'),
        () async => EffectsDocument(engine),
      );

  /// The requests [engine] was sent, each by its command and its keys.
  List<Object?> sentTo(StandInEngine engine) => <Object?>[
    for (final String request in engine.sent)
      jsonDecode(request.substring(request.indexOf(' '))),
  ];

  /// The requests [engine] was sent that run [command], as [sentTo] gives them.
  List<Object?> asksOf(StandInEngine engine, String command) => <Object?>[
    for (final Object? request in sentTo(engine))
      if (request case {'command': final String sent} when sent == command)
        request,
  ];

  List<String> filesIn(Directory folder) => <String>[
    for (final FileSystemEntity entity in folder.listSync())
      lastNameOf(entity.path),
  ]..sort();

  group('the projects', () {
    test('a project made in the store is found again by its folder, with its '
        'name, and has a folder for its media', () async {
      final ProjectFolder made = await store.create('  Birthday  ');
      expect(made.name, 'Birthday');
      expect(made.mediaDirectory.existsSync(), isTrue);
      expect(made.projectFile.path, '${made.directory.path}/project.ecproj');

      final ProjectListing listing = await ProjectStore(store.root).list();
      expect(listing.unreadable, isEmpty);
      expect(listing.projects.single.name, 'Birthday');
      expect(listing.projects.single.directory.path, made.directory.path);
      expect(listing.projects.single.created, made.created);
    });

    test('two projects of one name are two folders', () async {
      final List<ProjectFolder> made = await Future.wait(
        <Future<ProjectFolder>>[store.create('Same'), store.create('Same')],
      );
      expect(made.first.directory.path, isNot(made.last.directory.path));
      expect((await store.list()).projects, hasLength(2));
    });

    test('the newest project is listed first', () async {
      await store.create('First');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await store.create('Second');
      expect(
        (await store.list()).projects.map((ProjectFolder p) => p.name),
        <String>['Second', 'First'],
      );
    });

    test('a name with nothing in it is refused, and a store with no folder '
        'holds no project', () async {
      expect((await store.list()).projects, isEmpty);
      await expectLater(store.create('   '), throwsArgumentError);
      expect(store.root.existsSync(), isFalse);
    });

    test('a folder that is no project is listed as unreadable with why, and '
        'never hidden', () async {
      await store.create('Good');
      Directory('${store.root.path}/half').createSync();
      Directory('${store.root.path}/broken').createSync();
      File('${store.root.path}/broken/project.json')
          .writeAsStringSync('{"name": 4}');
      File('${store.root.path}/stray.txt').writeAsStringSync('not a folder');

      final ProjectListing listing = await store.list();
      expect(listing.projects.single.name, 'Good');
      expect(
        <String, String>{
          for (final UnreadableProject p in listing.unreadable)
            p.folder: p.reason,
        },
        <String, String>{
          'half': 'the folder holds no project.json',
          'broken': 'project.json holds no name and no time: {name: 4}',
        },
      );
    });
  });

  group('opening a project', () {
    test('one with no saved document is made and saved, which names its '
        'file', () async {
      final StandInEngine engine = StandInEngine((_, _) => null);
      final ProjectFolder folder = await store.create('New');
      await ProjectSession.begin(folder, () async => EffectsDocument(engine));
      expect(sentTo(engine), <Object?>[
        <String, Object?>{
          'command': EngineCommandIds.fileNewProject,
          'params': <String, Object?>{},
        },
        <String, Object?>{
          'command': EngineCommandIds.fileSaveAs,
          'params': <String, Object?>{
            FileSaveAsKeys.path: folder.projectFile.path,
          },
        },
      ]);
    });

    /// What opening a saved project sends an engine whose project holds [items].
    Future<List<Object?>> openingOf(List<Object?> items) async {
      final StandInEngine engine = StandInEngine(
        (_, _) => <String, Object?>{'items': items},
      );
      final ProjectFolder folder = await store.create('Saved');
      folder.projectFile.writeAsStringSync('{}');
      await ProjectSession.begin(folder, () async => EffectsDocument(engine));
      expect(sentTo(engine).first, <String, Object?>{
        'command': EngineCommandIds.fileOpen,
        'params': <String, Object?>{FileOpenKeys.path: folder.projectFile.path},
      });
      return sentTo(engine).skip(1).toList();
    }

    const Map<String, Object?> summary = <String, Object?>{
      'command': EngineCommandIds.projectSummary,
      'params': <String, Object?>{},
    };

    test('a saved one is opened, and then its media is looked for, which '
        'opening it does not do', () async {
      expect(await openingOf(<Object?>[<String, Object?>{}]), <Object?>[
        summary,
        <String, Object?>{
          'command': EngineCommandIds.footageCheck,
          'params': <String, Object?>{FootageCheckKeys.wait: true},
        },
      ]);
    });

    test('one that holds nothing has no media to look for, which the engine '
        'refuses to do', () async {
      expect(await openingOf(<Object?>[]), <Object?>[summary]);
    });

    test('one the engine refuses to open leaves no document and no engine, '
        'and the refusal is thrown', () async {
      const IoException refusal = IoException('d', message: 'no such file');
      for (final String refused in <String>[
        EngineCommandIds.fileOpen,
        EngineCommandIds.footageCheck,
      ]) {
        final EffectsDocument document = EffectsDocument(
          StandInEngine(
            (_, Map<String, Object?> params) =>
                params['command'] == refused ? throw refusal : null,
          ),
        );
        final ProjectFolder folder = await store.create('Refused');
        folder.projectFile.writeAsStringSync('{}');
        await expectLater(
          ProjectSession.begin(folder, () async => document),
          throwsA(same(refusal)),
        );
        expect(await document.refresh(), RefreshOutcome.disposed);
      }
    });

    test('a project the engine does not answer for may have changes that are '
        'not saved', () async {
      final ProjectSession session = await sessionOver(
        StandInEngine((_, _) => null),
      );
      expect(await session.hasUnsavedChanges(), isTrue);
    });
  });

  group('importing media', () {
    test('copies the file into the project and hands the engine the copy, '
        'which stays', () async {
      final StandInEngine engine = StandInEngine((_, _) => imported);
      final ProjectSession session = await sessionOver(engine);
      final ImportMade made = await importMedia(session, offerOf('clip.mp4'));
      expect(made.items, <Object?>[1], reason: 'the engine answered one item');
      expect(made.merged, isFalse);
      final Directory media = session.folder.mediaDirectory;
      expect(filesIn(media), <String>['clip.mp4']);
      expect(sentTo(engine).last, importOf(media, 'clip.mp4'));
    });

    test('the import is made through its gate once the copy has ended, and '
        'one the gate refuses is not sent, its copy taken away', () async {
      final StandInEngine engine = StandInEngine((_, _) => imported);
      final ProjectSession session = await sessionOver(engine);
      final Directory media = session.folder.mediaDirectory;
      final Completer<void> copied = Completer<void>();
      final StateError refusal = StateError('the project is not as it was');
      int asked = 0;
      final Future<ImportMade> importing = importMedia(
        session,
        offerOf('clip.mp4', copying: () => copied.future),
        through: (Future<Object?> Function() call) async {
          asked++;
          throw refusal;
        },
      );
      // The copy has begun once its file stands, and is held from ending: a gate asked by then was
      // asked before the copy ended, and one that refused before it began leaves no file.
      while (asked == 0 && !File('${media.path}/clip.mp4').existsSync()) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(asked, 0, reason: 'the gate was asked before the copy ended');

      copied.complete();
      await expectLater(importing, throwsA(same(refusal)));
      expect(asked, 1);
      expect(asksOf(engine, EngineCommandIds.fileImport), isEmpty);
      expect(filesIn(media), isEmpty);
    });

    test('a name that is taken gets a number before its extension', () async {
      final ProjectSession session = await sessionOver(
        StandInEngine((_, _) => imported),
      );
      for (int copies = 0; copies < 3; copies++) {
        await importMedia(session, offerOf('clip.mp4'));
        await importMedia(session, offerOf('noextension'));
      }
      expect(filesIn(session.folder.mediaDirectory), <String>[
        'clip-2.mp4',
        'clip-3.mp4',
        'clip.mp4',
        'noextension',
        'noextension-2',
        'noextension-3',
      ]);
    });

    test('a name a source gives is the copy\'s by its last name alone, so it '
        'reaches no folder but the project\'s', () async {
      final ProjectSession session = await sessionOver(
        StandInEngine((_, _) => imported),
      );
      for (final String name in <String>[
        '../../outside.mp4',
        '/absolute/path.mp4',
        'folder/',
        '..',
        '.',
        '',
      ]) {
        await importMedia(session, offerOf(name));
      }
      expect(filesIn(session.folder.mediaDirectory), <String>[
        'folder',
        'media',
        'media-2',
        'media-3',
        'outside.mp4',
        'path.mp4',
      ]);
      expect(filesIn(root), <String>['projects']);
    });

    test('a file the engine makes nothing of is refused in its words, and the '
        'copy goes', () async {
      for (final (Object? reply, String words) in <(Object?, String)>[
        (
          <String, Object?>{
            'items': <Object?>[],
            'errors': <Object?>['unsupported media', 'and why'],
          },
          'notes.txt was not imported: unsupported media; and why',
        ),
        (
          <String, Object?>{'items': <Object?>[], 'errors': <Object?>[]},
          'notes.txt was not imported: the engine made nothing of it',
        ),
        (
          <String, Object?>{
            'items': <Object?>[],
            'errors': <Object?>[],
            'projects': <Object?>[],
          },
          'notes.txt was not imported: the engine made nothing of it',
        ),
        (
          <String, Object?>{'items': 1},
          'notes.txt was not imported: file.import answered {items: 1}, which '
              'holds no items and no errors',
        ),
        (
          null,
          'notes.txt was not imported: file.import answered null, which holds '
              'no items and no errors',
        ),
      ]) {
        final ProjectSession session = await sessionOver(
          StandInEngine((_, _) => reply),
        );
        await expectLater(
          importMedia(session, offerOf('notes.txt')),
          throwsA(
            isA<MediaRefused>().having(
              (MediaRefused refusal) => '$refusal',
              'its words',
              words,
            ),
          ),
        );
        expect(filesIn(session.folder.mediaDirectory), isEmpty);
      }
    });

    test('the copy of a project stays, which the engine merges into this one '
        'and answers with no item', () async {
      final ProjectSession session = await sessionOver(
        StandInEngine(
          (_, _) => <String, Object?>{
            'items': <Object?>[],
            'errors': <Object?>[],
            'projects': <Object?>[
              <String, Object?>{'folder': 1},
            ],
          },
        ),
      );
      final ImportMade made = await importMedia(
        session,
        offerOf('other.ecproj'),
      );
      expect(made.items, isEmpty);
      expect(made.merged, isTrue);
      expect(filesIn(session.folder.mediaDirectory), <String>['other.ecproj']);
    });

    test('a call the engine refuses, and a copy that fails, are thrown as '
        'they are, and the copy goes', () async {
      const IoException refusal = IoException('d', message: 'm');
      final ProjectSession refused = await sessionOver(
        StandInEngine(
          (_, Map<String, Object?> params) =>
              params['command'] == EngineCommandIds.fileImport
              ? throw refusal
              : null,
        ),
      );
      await expectLater(
        importMedia(refused, offerOf('a.mp4')),
        throwsA(same(refusal)),
      );
      expect(filesIn(refused.folder.mediaDirectory), isEmpty);

      final ProjectSession session = await sessionOver(
        StandInEngine((_, _) => imported),
      );
      await expectLater(
        importMedia(
          session,
          offerOf('a.mp4', copying: () => throw StateError('gone')),
        ),
        throwsStateError,
      );
      expect(filesIn(session.folder.mediaDirectory), isEmpty);
    });

    test(
      'an offer of a file is called as the file is, and copies its bytes',
      () async {
        final File original = File('${root.path}/clip.mp4')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        final MediaOffer offer = MediaOffer.file(original.path);
        expect(offer.name, 'clip.mp4');
        expect(offer.kind, isNull);
        final File copy = File('${root.path}/copy.mp4');
        await offer.copyTo(copy);
        expect(copy.readAsBytesSync(), <int>[1, 2, 3]);
      },
    );
  });

  group('the project\'s items', () {
    ProjectItem item(String type) => ProjectItem(
      id: 1,
      name: 'An item',
      type: type,
      label: 'Aqua',
      missing: false,
    );

    test('are media but for those that stand for no file, and one of a kind '
        'the editor does not know is never hidden', () {
      for (final String type in <String>['Composition', 'Folder', 'Solid']) {
        expect(isMedia(item(type)), isFalse, reason: type);
      }
      for (final String type in <String>[
        'Video',
        'Image',
        'Audio',
        'Image Sequence',
        'Data',
        '3D Model',
        'Anything new',
      ]) {
        expect(isMedia(item(type)), isTrue, reason: type);
      }
    });

    test('are told apart by the engine\'s word for them', () {
      expect(MediaKind.ofEngineType('Video'), MediaKind.video);
      expect(MediaKind.ofEngineType('Image'), MediaKind.image);
      expect(MediaKind.ofEngineType('Audio'), MediaKind.audio);
      expect(MediaKind.ofEngineType('Data'), isNull);
    });
  });

  group('the app\'s folders', () {
    void answer(Object? Function() folders) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppFolders.channel, (
            MethodCall call,
          ) async {
            expect(call.method, 'folders');
            return folders();
          });
    }

    setUp(TestWidgetsFlutterBinding.ensureInitialized);
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppFolders.channel, null),
    );

    const Map<String, String> folders = <String, String>{
      'container': '/app',
      'kept': '/app/files',
      'cache': '/app/cache',
    };

    test('are what the app\'s native code answers, and the projects and every '
        'folder the engine is given lie in them', () async {
      answer(() => folders);
      final AppFolders app = await AppFolders.ask();
      expect(app.projects, '/app/files/effects_editor/projects');
      expect(
        app.engine,
        const Folders(
          container: '/app',
          config: '/app/files/effects_editor/engine/config',
          models: '/app/files/effects_editor/engine/models',
          staged: '/app/files/effects_editor/engine/staged',
          cache: '/app/cache/effects_editor',
          fonts: <String>[],
        ),
      );
      expect(
        (await EditorEnvironment.onDevice()).store.root.path,
        app.projects,
      );
    });

    test('are refused as a missing plugin where the app has no native code to '
        'answer', () async {
      await expectLater(
        AppFolders.ask(),
        throwsA(isA<MissingPluginException>()),
      );
    });

    test('are refused by name where the answer lacks one', () async {
      for (final String name in folders.keys) {
        for (final Object? other in <Object?>[null, '', 4]) {
          answer(() => <String, Object?>{...folders, name: other});
          await expectLater(
            AppFolders.ask(),
            throwsA(
              isA<StateError>().having(
                (StateError refusal) => refusal.message,
                'message',
                'the app answers $other for its folder "$name"',
              ),
            ),
          );
        }
      }
      answer(() => null);
      await expectLater(AppFolders.ask(), throwsStateError);
    });
  });

  group('the screens', () {
    final List<EffectsDocument> started = <EffectsDocument>[];
    setUp(started.clear);

    /// An environment over a stand-in engine that answers [answer], with [offered] to import.
    EditorEnvironment environment({
      FutureOr<Object?> Function(Map<String, Object?> params)? answer,
      DocumentStarter? start,
      FutureOr<List<MediaOffer>> Function()? offered,
    }) => EditorEnvironment(
      store: store,
      startDocument:
          start ??
          () async {
            started.add(
              EffectsDocument(
                StandInEngine(
                  (_, Map<String, Object?> params) =>
                      answer?.call(params) ?? imported,
                ),
              ),
            );
            return started.last;
          },
      mediaSources: <MediaSource>[if (offered != null) Offering(offered)],
    );

    /// Waits for the files' real work and draws, until [done].
    Future<void> waitFor(WidgetTester tester, bool Function() done) async {
      for (int waits = 0; !done(); waits++) {
        if (waits > 3000) {
          fail(
            'nothing came; the screen says: ${<String?>[for (final Text text in tester.widgetList<Text>(find.byType(Text))) text.data]}',
          );
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      // A page that slides, and a sheet, are there once they rest.
      for (int frames = 0; frames < 40; frames++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> until(WidgetTester tester, Finder finder) =>
        waitFor(tester, () => finder.evaluate().isNotEmpty);

    Future<ProjectFolder> made(WidgetTester tester, String name) async =>
        await tester.runAsync(() => store.create(name)) ??
        (throw StateError('the project never came'));

    Future<void> show(WidgetTester tester, EditorEnvironment environment) =>
        tester.pumpWidget(
          EditorApp(environment: Future<EditorEnvironment>.value(environment)),
        );

    final Finder newProject = find.text('New project');
    final Finder back = find.byType(BackButton);
    final Finder spinner = find.byType(CircularProgressIndicator);

    Future<bool> hasEnded(WidgetTester tester, EffectsDocument document) async {
      RefreshOutcome? outcome;
      unawaited(
        document.refresh().then((RefreshOutcome ended) => outcome = ended),
      );
      await tester.pump();
      return outcome == RefreshOutcome.disposed;
    }

    testWidgets('an app whose folders cannot be told says why', (
      WidgetTester tester,
    ) async {
      final Completer<EditorEnvironment> asked = Completer<EditorEnvironment>();
      await tester.pumpWidget(EditorApp(environment: asked.future));
      expect(spinner, findsOneWidget);
      asked.completeError(StateError('no folders'));
      await tester.pump();
      expect(find.text('Bad state: no folders'), findsOneWidget);
    });

    testWidgets('two projects of one name are both listed, and each opens as '
        'itself', (WidgetTester tester) async {
      final List<ProjectFolder> both = <ProjectFolder>[
        await made(tester, 'Same'),
        await made(tester, 'Same'),
      ];
      final List<String> opened = <String>[];
      await show(
        tester,
        environment(
          // A project is opened from its file, or, where it was never saved, made at it: the path
          // either names is the project the engine was told to stand on.
          answer: (Map<String, Object?> params) {
            switch (params) {
              case {
                'command': EngineCommandIds.fileOpen,
                'params': final Map<String, Object?> sent,
              }:
                opened.add(SentParams(sent)[FileOpenKeys.path]! as String);
              case {
                'command': EngineCommandIds.fileSaveAs,
                'params': final Map<String, Object?> sent,
              }:
                opened.add(SentParams(sent)[FileSaveAsKeys.path]! as String);
            }
            return null;
          },
        ),
      );
      await until(tester, find.text('Same'));
      expect(find.text('Same'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Same').last);
      await until(tester, back);
      await waitFor(tester, () => opened.isNotEmpty);
      // The newest is first, so the last is the one made first.
      expect(opened.first, both.first.projectFile.path);
    });

    testWidgets('a project that cannot be made is told, and the screen goes '
        'on', (WidgetTester tester) async {
      File(store.root.path).writeAsStringSync('a file in the folder\'s place');
      await show(tester, environment());
      await until(tester, find.text('No projects yet'));
      await tester.tap(newProject);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Never');
      await tester.tap(find.text('Create'));
      await until(tester, find.textContaining('Never was not made: '));
      expect(newProject, findsOneWidget);
    });

    testWidgets('a project that was made is listed when it is left, its '
        'engine ended before its page goes', (WidgetTester tester) async {
      await show(tester, environment());
      await until(tester, find.text('No projects yet'));
      await tester.tap(newProject);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Made');
      await tester.tap(find.text('Create'));
      await until(tester, find.text('Import media'));
      await tester.tap(back);
      await until(tester, find.text('Unsaved changes'));
      await tester.tap(find.text('Discard'));
      // The dialog is answered, and nothing has moved yet.
      for (int turns = 0; turns < 20; turns++) {
        await tester.pump(Duration.zero);
      }
      expect(find.text('Import media'), findsOneWidget);
      expect(await hasEnded(tester, started.single), isTrue);
      await until(tester, find.widgetWithText(ListTile, 'Made'));
      expect(newProject, findsOneWidget);
    });

    // The leaving of a project asks its parts to finish what they hold before it asks the
    // engine anything. These screens carry one part the workspace's own list has none of: its
    // pane tells the session, for as long as it stands, how to settle for the leave, so that
    // every settling, asking and going can be heard in one list of order.

    /// The part whose pane settles for the leave as [settle] answers, saying 'settled' as it
    /// does into [order], and 'gone' when the pane goes away.
    EditorPart hookedPart(
      List<String> order,
      Future<FinishAnswer> Function() settle,
    ) => EditorPart(
      title: 'Hooked',
      pane: EditorPane(
        region: PaneRegion.details,
        icon: Icons.link,
        builder:
            (BuildContext context, ProjectSession session, EditorPart part) =>
                _HookedPane(
                  session: session,
                  settles: () async {
                    order.add('settled');
                    return await settle();
                  },
                  went: () => order.add('gone'),
                ),
      ),
    );

    /// The screen of a made project whose engine says 'asked' into [order] for every call,
    /// built of [parts].
    Future<void> hookedScreen(
      WidgetTester tester, {
      required List<String> order,
      required List<EditorPart> parts,
    }) async {
      final ProjectFolder folder = await made(tester, 'Hooked');
      await tester.pumpWidget(
        EditorScope(
          environment: environment(
            answer: (Map<String, Object?> params) {
              order.add('asked');
              return null;
            },
          ),
          child: MaterialApp(
            home: WorkspaceScreen(folder: folder, parts: parts),
          ),
        ),
      );
      await until(tester, find.widgetWithText(Tab, 'Hooked'));
    }

    testWidgets('a part settles what it holds before the project is asked what '
        'it owes, and the engine ends only once the leave has gone on', (
      WidgetTester tester,
    ) async {
      final List<String> order = <String>[];
      final Completer<FinishAnswer> standsFinished = Completer<FinishAnswer>();
      await hookedScreen(
        tester,
        order: order,
        parts: <EditorPart>[
          ...editorParts,
          hookedPart(order, () => standsFinished.future),
        ],
      );
      order.clear();
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      // The part is still answering: nothing has been asked of the engine, and the
      // engine it writes to stands open.
      expect(order, <String>[
        'settled',
      ], reason: 'the engine is asked nothing while a part is settling');
      expect(await hasEnded(tester, started.single), isFalse);
      standsFinished.complete(FinishAnswer.finished);
      // The asking of the project stands by its own words: it is the ask to save, and that
      // is standing now, after the part had finished.
      await until(tester, find.text('Unsaved changes'));
      expect(order.first, 'settled');
      await tester.tap(find.text('Discard'));
      await waitFor(
        tester,
        () => find.byType(WorkspaceScreen).evaluate().isEmpty,
      );
      expect(await hasEnded(tester, started.single), isTrue);
    });

    testWidgets('what a part cannot finish keeps the person in the project, '
        'and the next back asks again', (WidgetTester tester) async {
      final List<String> order = <String>[];
      FinishAnswer standsFinished = FinishAnswer.unfinished;
      await hookedScreen(
        tester,
        order: order,
        parts: <EditorPart>[
          ...editorParts,
          hookedPart(order, () async => standsFinished),
        ],
      );
      order.clear();
      await tester.binding.handlePopRoute();
      for (int turns = 0; turns < 20; turns++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      // The leave stopped at the part: the engine was asked nothing, and stands open.
      expect(order, <String>['settled']);
      expect(find.text('Unsaved changes'), findsNothing);
      expect(find.byType(WorkspaceScreen), findsOneWidget);
      expect(await hasEnded(tester, started.single), isFalse);
      standsFinished = FinishAnswer.finished;
      // The back that was stopped is none, not a lock: the next asks everything again.
      await tester.binding.handlePopRoute();
      await until(tester, find.text('Unsaved changes'));
      await tester.tap(find.text('Cancel'));
      await waitFor(
        tester,
        () => find.text('Unsaved changes').evaluate().isEmpty,
      );
      expect(find.byType(WorkspaceScreen), findsOneWidget);
    });

    testWidgets('a part that throws when asked to settle is answered as one '
        'that cannot finish', (WidgetTester tester) async {
      final List<String> order = <String>[];
      Exception? trouble = FormatException('the field cannot be finished');
      await hookedScreen(
        tester,
        order: order,
        parts: <EditorPart>[
          ...editorParts,
          hookedPart(order, () async {
            if (trouble case final Exception failure) throw failure;
            return FinishAnswer.finished;
          }),
        ],
      );
      order.clear();
      await tester.binding.handlePopRoute();
      for (int turns = 0; turns < 20; turns++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('Unsaved changes'), findsNothing);
      expect(find.byType(WorkspaceScreen), findsOneWidget);
      expect(await hasEnded(tester, started.single), isFalse);
      trouble = null;
      await tester.binding.handlePopRoute();
      await until(tester, find.text('Unsaved changes'));
      await tester.tap(find.text('Cancel'));
    });

    testWidgets('a part that has gone settles nothing of the leave', (
      WidgetTester tester,
    ) async {
      final List<String> order = <String>[];
      // The part stands in the list all along: what takes its way of settling off the leave
      // is its pane going away, as one does when a switch moves it to a place built anew.
      bool paneStands = true;
      final List<EditorPart> parts = <EditorPart>[
        ...editorParts,
        EditorPart(
          title: 'Hooked',
          pane: EditorPane(
            region: PaneRegion.details,
            icon: Icons.link,
            builder:
                (
                  BuildContext context,
                  ProjectSession session,
                  EditorPart part,
                ) => paneStands
                ? _HookedPane(
                    session: session,
                    settles: () async {
                      order.add('settled from a gone pane');
                      return FinishAnswer.finished;
                    },
                    went: () => order.add('gone'),
                  )
                : const SizedBox(),
          ),
        ),
      ];
      final ProjectFolder folder = await made(tester, 'Hooked');
      final EditorEnvironment screenEnvironment = environment(
        answer: (Map<String, Object?> params) {
          order.add('asked');
          return null;
        },
      );
      Widget screen() => EditorScope(
        environment: screenEnvironment,
        child: MaterialApp(
          home: WorkspaceScreen(folder: folder, parts: parts),
        ),
      );
      await tester.pumpWidget(screen());
      await until(tester, find.widgetWithText(Tab, 'Hooked'));
      order.clear();
      paneStands = false;
      await tester.pumpWidget(screen());
      expect(order, contains('gone'));
      order.clear();
      await tester.binding.handlePopRoute();
      await until(tester, find.text('Unsaved changes'));
      expect(order, isNot(contains('settled from a gone pane')));
      await tester.tap(find.text('Discard'));
      await waitFor(
        tester,
        () => find.byType(WorkspaceScreen).evaluate().isEmpty,
      );
    });

    testWidgets('a second back while the parts are settling is none, and '
        'settles them once', (WidgetTester tester) async {
      final List<String> order = <String>[];
      final Completer<FinishAnswer> standsFinished = Completer<FinishAnswer>();
      await hookedScreen(
        tester,
        order: order,
        parts: <EditorPart>[
          ...editorParts,
          hookedPart(order, () => standsFinished.future),
        ],
      );
      order.clear();
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.binding.handlePopRoute();
      for (int turns = 0; turns < 20; turns++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(
        order.where((String word) => word == 'settled'),
        hasLength(1),
        reason: 'the second back settles nothing a second time',
      );
      expect(find.text('Unsaved changes'), findsNothing);
      standsFinished.complete(FinishAnswer.finished);
      await until(tester, find.text('Unsaved changes'));
      expect(order.where((String word) => word == 'settled'), hasLength(1));
      await tester.tap(find.text('Discard'));
      await waitFor(
        tester,
        () => find.byType(WorkspaceScreen).evaluate().isEmpty,
      );
    });

    // The one list the session's asking of the parts and a pane's gathering of its fields both
    // stand on, apart from any screen: how an asking runs its asking, and what it answers.

    group('what a leave asks', () {
      test(
        'every finish that stands is asked, in the order they were added, and '
        'none that wrote nothing asks the leave to wait',
        () async {
          final LeaveFinishes asks = LeaveFinishes();
          final List<String> asked = <String>[];
          asks.add(() async {
            asked.add('first');
            return FinishAnswer.finished;
          });
          asks.add(() async {
            asked.add('second');
            return FinishAnswer.finished;
          });
          expect((await asks.finishAll()).how, FinishAnswer.finished);
          expect(asked, <String>['first', 'second']);
        },
      );

      test('the asking stops at the first that answers unfinished, and what stands '
          'after it is asked nothing', () async {
        final LeaveFinishes asks = LeaveFinishes();
        final List<String> asked = <String>[];
        asks.add(() async {
          asked.add('first');
          return FinishAnswer.unfinished;
        });
        asks.add(() async {
          asked.add('second');
          return FinishAnswer.finished;
        });
        expect((await asks.finishAll()).how, FinishAnswer.unfinished);
        expect(asked, <String>['first']);
      });

      test(
        'a finish that ends in a failure is answered as one that cannot finish',
        () async {
          final LeaveFinishes asks = LeaveFinishes();
          asks.add(() async {
            throw FormatException('the field cannot be finished');
          });
          expect((await asks.finishAll()).how, FinishAnswer.unfinished);
        },
      );

      test('a finish taken off while an earlier one is being asked is answered '
          'nothing of', () async {
        final LeaveFinishes asks = LeaveFinishes();
        final List<String> asked = <String>[];
        late VoidCallback offSecond;
        asks.add(() async {
          asked.add('first');
          // The second's part goes away while the first is being answered: its place in
          // the asking stands, but it no longer stands there to be asked.
          offSecond();
          return FinishAnswer.finished;
        });
        offSecond = asks.add(() async {
          asked.add('second');
          return FinishAnswer.finished;
        });
        expect((await asks.finishAll()).how, FinishAnswer.finished);
        expect(asked, <String>[
          'first',
        ], reason: 'what had been taken off was asked anyway');
      });

      test(
        'a finish added during a pass that finishes is not asked in that pass',
        () async {
          final LeaveFinishes asks = LeaveFinishes();
          final List<String> asked = <String>[];
          asks.add(() async {
            asked.add('first');
            asks.add(() async {
              asked.add('late');
              return FinishAnswer.finished;
            });
            return FinishAnswer.finished;
          });
          expect((await asks.finishAll()).how, FinishAnswer.finished);
          expect(asked, <String>['first']);
        },
      );

      test(
        'the asking that kept the leave answers the identity it stood under, '
        'and one that let the leave go answers none',
        () async {
          final LeaveFinishes asks = LeaveFinishes();
          const Object first = 'first';
          const Object second = 'second';
          asks.add(() async => FinishAnswer.finished, part: first);
          asks.add(() async => FinishAnswer.unfinished, part: second);
          final LeaveAnswer kept = await asks.finishAll();
          expect(kept.how, FinishAnswer.unfinished);
          expect(
            kept.heldBy,
            second,
            reason: 'the asking that kept the leave answered no identity',
          );
          final LeaveFinishes lets = LeaveFinishes();
          lets.add(() async => FinishAnswer.finished, part: first);
          expect((await lets.finishAll()).heldBy, isNull);
        },
      );
    });

    /// Opens the project called [name] over an engine that answers a save with what [saved] gives.
    Future<void> openToSave(
      WidgetTester tester,
      String name,
      FutureOr<Object?> Function() saved,
    ) async {
      await made(tester, name);
      await show(
        tester,
        environment(
          answer: (Map<String, Object?> params) =>
              params['command'] == EngineCommandIds.fileSave ? saved() : null,
        ),
      );
      await until(tester, find.text(name));
      await tester.tap(find.text(name));
      await until(tester, find.text('Import media'));
      await tester.tap(back);
      await until(tester, find.text('Unsaved changes'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await waitFor(
        tester,
        () => find.text('Unsaved changes').evaluate().isEmpty,
      );
    }

    testWidgets('while a project that is left is saved, a second back is none '
        'and nothing is asked of it', (WidgetTester tester) async {
      final Completer<Object?> saved = Completer<Object?>();
      await openToSave(tester, 'Slow save', () => saved.future);
      // The system's back, which no widget that takes no taps stops.
      await tester.binding.handlePopRoute();
      for (int frames = 0; frames < 20; frames++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('Unsaved changes'), findsNothing);
      await tester.tap(find.text('Import media'), warnIfMissed: false);
      for (int frames = 0; frames < 20; frames++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('Import file'), findsNothing);
      saved.complete();
      await until(tester, newProject);
      expect(find.byType(WorkspaceScreen), findsNothing);
      expect(await hasEnded(tester, started.single), isTrue);
    });

    testWidgets('a project whose save is refused as it is left stays open, '
        'and the refusal is told in the engine\'s words', (
      WidgetTester tester,
    ) async {
      await openToSave(
        tester,
        'Full disk',
        () => throw const IoException('d', message: 'disk full'),
      );
      await until(tester, find.text('Not saved: disk full'));
      expect(find.text('Import media'), findsOneWidget);
      expect(await hasEnded(tester, started.single), isFalse);
    });

    testWidgets('the bar\'s Save reads shut while a timeline drag holds the '
        'turn, sends nothing while it does, and saves what the drag made once '
        'the turn is free', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final FakeComposition fake = FakeComposition.named(<String>[
        'A',
        'B',
        'C',
      ]);
      // The fake the timeline's own tests drive, stood in an engine beside it:
      // file.save, which it stands in for none of, is answered here and noted
      // with where it finds the dragged layer; and a hand holds a reply — the
      // save's among them — while the test wants one call still out.
      Future<void>? waits;
      Future<void>? saveWaits;
      final List<List<double>> savedSpans = <List<double>>[];
      final StandInEngine engine = StandInEngine((
        String method,
        Map<String, Object?> params,
      ) {
        final String command = params['command']! as String;
        if (command == EngineCommandIds.fileSave) {
          final FakeLayer dragged = fake.layer(28);
          savedSpans.add(<double>[dragged.inPoint, dragged.outPoint]);
          return saveWaits?.then((_) => null);
        }
        final SentParams arguments = SentParams(
          params['params']! as Map<String, Object?>,
        );
        return waits != null && command == EngineCommandIds.layerTiming
            ? waits.then((_) => fake.run(command, arguments))
            : fake.run(command, arguments);
      }, tools: fake.read);
      final EffectsDocument document = EffectsDocument(engine);
      final ProjectFolder folder = await made(tester, 'Held drag');
      await tester.pumpWidget(
        EditorScope(
          environment: environment(start: () async => document),
          child: MaterialApp(home: WorkspaceScreen(folder: folder)),
        ),
      );
      await until(tester, find.text('Split'));
      final Finder save = find.widgetWithIcon(IconButton, Icons.save);
      // One answered step first: the project has a change to save, so the
      // bar's Save stands open before the drag and the asking means something.
      fake.run(
        EngineCommandIds.layerTiming,
        SentParams(<String, Object?>{
          LayerTimingKeys.layers: <ItemReference>[ItemReference.id(4)],
          LayerTimingKeys.start: 1.0,
        }),
      );
      await tester.runAsync(document.refresh);
      await settle(tester);
      expect(
        tester.widget<IconButton>(save).onPressed,
        isNotNull,
        reason: 'the project has a change to save',
      );
      // The drag, its one call still out: it holds the turn from finger-down.
      final Completer<void> answered = Completer<void>();
      waits = answered.future;
      final TestGesture finger = await holdFinger(
        tester,
        barOf(tester, 'B').center,
        Offset(pixelsPerSecond(tester), 0),
      );
      expect(
        <double>[fake.layer(28).inPoint, fake.layer(28).outPoint],
        <double>[0, 10],
        reason: 'the drag\'s call is still out',
      );
      expect(
        tester.widget<IconButton>(save).onPressed,
        isNull,
        reason: 'the Save reads shut while the drag has the turn',
      );
      await tester.tap(save, warnIfMissed: false);
      for (int frames = 0; frames < 20; frames++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(
        savedSpans,
        isEmpty,
        reason:
            'a Save asked while the drag holds the turn sends no file.save, '
            'and is not kept for later',
      );
      // The call answered and the finger up: the drag's last value stands in
      // the engine, and nothing came late of the ask that was shut out.
      answered.complete();
      waits = null;
      await finger.up();
      await settle(tester);
      expect(
        <double>[fake.layer(28).inPoint, fake.layer(28).outPoint],
        <double>[1, 11],
        reason: 'the drag made its last value',
      );
      expect(
        tester.widget<IconButton>(save).onPressed,
        isNotNull,
        reason: 'the turn is free again',
      );
      // The save itself, its answer held back: a save takes the turn as every
      // edit does, so it reads shut while on its way, and a second ask beside
      // it sends nothing and is not kept for later.
      final Completer<void> saveAnswered = Completer<void>();
      saveWaits = saveAnswered.future;
      await tester.tap(save);
      await tester.pump();
      await tester.pump();
      expect(savedSpans, <List<double>>[
        <double>[1, 11],
      ], reason: 'the Save saved the last value the drag made');
      expect(
        tester.widget<IconButton>(save).onPressed,
        isNull,
        reason: 'the save holds the turn while it is on its way',
      );
      await tester.tap(save, warnIfMissed: false);
      for (int frames = 0; frames < 20; frames++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      saveAnswered.complete();
      saveWaits = null;
      await settle(tester);
      expect(
        savedSpans,
        hasLength(1),
        reason: 'the ask beside the save sent nothing, and none came late',
      );
    });

    /// Opens the project called [name] in a workspace over [environment], with the editor's parts
    /// and a pane of the test's own that tells it the session the screen opened, and answers that
    /// session: the test takes the project's turn with it, as any part's edit would.
    Future<ProjectSession> openWithTheTurnAtHand(
      WidgetTester tester,
      String name,
      EditorEnvironment environment,
    ) async {
      ProjectSession? open;
      final EditorPart turnPart = EditorPart(
        title: 'Turn',
        pane: EditorPane(
          region: PaneRegion.details,
          icon: Icons.timelapse,
          builder: (BuildContext context, ProjectSession session, _) {
            open = session;
            return const SizedBox();
          },
        ),
      );
      final ProjectFolder folder = await made(tester, name);
      await tester.pumpWidget(
        EditorScope(
          environment: environment,
          child: MaterialApp(
            home: WorkspaceScreen(
              folder: folder,
              parts: <EditorPart>[...editorParts, turnPart],
            ),
          ),
        ),
      );
      await until(tester, find.text('Import media'));
      return open ?? (throw StateError('the test\'s own pane was never built'));
    }

    testWidgets('the leave\'s Save asked while an edit holds the turn waits '
        'for the turn, then saves once, never beside the edit', (
      WidgetTester tester,
    ) async {
      final StandInEngine engine = StandInEngine(
        (String method, Map<String, Object?> params) => null,
      );
      final ProjectSession open = await openWithTheTurnAtHand(
        tester,
        'Waiting save',
        environment(start: () async => EffectsDocument(engine)),
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await until(tester, find.text('Unsaved changes'));
      // An edit takes the turn while the dialog stands, and the person's Save
      // is asked before it lets go.
      final EditHold held = open.edits.take()!;
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      for (int frames = 0; frames < 20; frames++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      List<Object?> saveAsks() => asksOf(engine, EngineCommandIds.fileSave);
      expect(
        saveAsks(),
        isEmpty,
        reason:
            'the Save waits for the turn it was asked into, and sends nothing '
            'beside the edit that has it',
      );
      held.giveBack();
      await waitFor(
        tester,
        () => find.byType(WorkspaceScreen).evaluate().isEmpty,
      );
      expect(
        saveAsks(),
        hasLength(1),
        reason:
            'it saves once the turn is free, once only, and the leave goes on',
      );
    });

    testWidgets('on a phone held sideways the keyboard covers the panes, and '
        'none overflows', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await made(tester, 'Keyboard');
      await show(tester, environment());
      await until(tester, find.text('Keyboard'));
      await tester.tap(find.text('Keyboard'));
      await until(tester, find.text('Import media'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a person who stays goes on with the project, and can leave '
        'afterwards', (WidgetTester tester) async {
      await made(tester, 'Stay');
      await show(tester, environment());
      await until(tester, find.text('Stay'));
      await tester.tap(find.text('Stay'));
      await until(tester, find.text('Import media'));
      for (final String choice in <String>['Cancel', 'Discard']) {
        await tester.tap(back);
        await until(tester, find.text('Unsaved changes'));
        await tester.tap(find.text(choice));
        await tester.pumpAndSettle();
      }
      await until(tester, newProject);
    });

    testWidgets('a project that is left while it opens is left at once, and '
        'its engine ends as soon as it has opened', (
      WidgetTester tester,
    ) async {
      await made(tester, 'Slow');
      final Completer<EffectsDocument> start = Completer<EffectsDocument>();
      await show(tester, environment(start: () => start.future));
      await until(tester, find.text('Slow'));
      await tester.tap(find.text('Slow'));
      await until(tester, back);
      await tester.tap(back);
      await until(tester, newProject);
      final EffectsDocument document = EffectsDocument(
        StandInEngine((_, _) => null),
      );
      start.complete(document);
      bool ended = false;
      for (int turns = 0; turns < 2000 && !ended; turns++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        ended = await hasEnded(tester, document);
      }
      expect(ended, isTrue);
    });

    testWidgets('a project that does not open says why in the engine\'s '
        'words, and can be left', (WidgetTester tester) async {
      await made(tester, 'Broken');
      await show(
        tester,
        environment(
          answer: (_) => throw const IoException('d', message: 'disk full'),
        ),
      );
      await until(tester, find.text('Broken'));
      await tester.tap(find.text('Broken'));
      await until(tester, find.text('disk full'));
      await tester.tap(back);
      await until(tester, newProject);
    });

    /// Opens the import sheet of a project over [environment].
    Future<void> openSheet(
      WidgetTester tester,
      EditorEnvironment environment,
    ) async {
      await made(tester, 'Import');
      await show(tester, environment);
      await until(tester, find.text('Import'));
      await tester.tap(find.text('Import'));
      await until(tester, find.text('Import media'));
      await tester.tap(find.text('Import media'));
      await until(tester, find.text('Import file'));
    }

    testWidgets('a source that fails says so in the sheet', (
      WidgetTester tester,
    ) async {
      await openSheet(
        tester,
        environment(offered: () => throw StateError('no library')),
      );
      expect(find.text('Bad state: no library'), findsOneWidget);
    });

    testWidgets('whatever an import fails with is told in the sheet, which '
        'takes another after it, and two offers may have one name', (
      WidgetTester tester,
    ) async {
      int attempts = 0;
      MediaOffer failing() => offerOf(
        'clip.mp4',
        copying: () => attempts++ == 0 ? throw StateError('unplugged') : null,
      );
      await openSheet(
        tester,
        environment(offered: () => <MediaOffer>[failing(), failing()]),
      );
      expect(find.text('clip.mp4'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      // The second tap comes before the first has drawn anything, and is none.
      await tester.tap(find.text('clip.mp4').first);
      await tester.tap(find.text('clip.mp4').first);
      await until(tester, find.text('Bad state: unplugged'));
      expect(attempts, 1);
      await tester.tap(find.text('clip.mp4').last);
      await until(tester, find.text('Imported clip.mp4'));
      expect(find.text('Import file'), findsNothing);
    });

    for (final (String how, StateError? failure, String told)
        in <(String, StateError?, String)>[
          ('ends', null, 'Imported clip.mp4'),
          ('fails', StateError('unplugged'), 'Bad state: unplugged'),
        ]) {
      testWidgets('an import that $how as its sheet slides away is told, and '
          'the project stays open', (WidgetTester tester) async {
        final Completer<void> copied = Completer<void>();
        await openSheet(
          tester,
          environment(
            offered: () => <MediaOffer>[
              offerOf(
                'clip.mp4',
                copying: () async {
                  await copied.future;
                  if (failure != null) throw failure;
                },
              ),
            ],
          ),
        );
        await tester.tap(find.text('clip.mp4'));
        await tester.pump();
        await tester.tapAt(const Offset(20, 20));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(
          find.text('Import file'),
          findsOneWidget,
          reason: 'it slides still',
        );
        copied.complete();
        // The words stand in the messenger, which outlasts the sheet; the sheet's own line, which
        // goes with it, is no telling.
        final Finder inMessenger = find.descendant(
          of: find.byType(SnackBar),
          matching: find.text(told),
        );
        for (
          int turns = 0;
          turns < 2000 && inMessenger.evaluate().isEmpty;
          turns++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
          await tester.pump(Duration.zero);
        }
        expect(
          find.text('Import file'),
          findsOneWidget,
          reason: 'it slides still',
        );
        await until(tester, inMessenger);
        await tester.pumpAndSettle();
        expect(find.text('Import media'), findsOneWidget);
        expect(newProject, findsNothing);
      });
    }

    testWidgets('an import asked from the sheet while another edit has the '
        'project\'s turn copies nothing, sends no file.import and says why in '
        'the one wording of an edit that was not made, and the same import is '
        'made once the turn is free', (WidgetTester tester) async {
      final StandInEngine engine = StandInEngine((_, _) => imported);
      final ProjectSession session = await openWithTheTurnAtHand(
        tester,
        'Held import',
        environment(
          start: () async => EffectsDocument(engine),
          offered: () => <MediaOffer>[offerOf('clip.mp4')],
        ),
      );
      final Directory media = session.folder.mediaDirectory;
      await tester.tap(find.text('Import media'));
      await until(tester, find.text('Import file'));
      final EditHold held = session.edits.take()!;
      await tester.tap(find.text('clip.mp4'));
      await until(tester, find.text(anotherEdit));
      expect(
        asksOf(engine, EngineCommandIds.fileImport),
        isEmpty,
        reason: 'an import asked while another edit has the turn sends nothing',
      );
      expect(filesIn(media), isEmpty, reason: 'nor copies anything');
      held.giveBack();
      await tester.tap(find.text('clip.mp4'));
      await until(tester, find.text('Imported clip.mp4'));
      expect(asksOf(engine, EngineCommandIds.fileImport), <Object?>[
        importOf(media, 'clip.mp4'),
      ], reason: 'the same import, made once the turn is free');
      expect(filesIn(media), <String>['clip.mp4']);
    });

    testWidgets('what a part puts in the bar stands there over the open '
        'project', (WidgetTester tester) async {
      final ProjectFolder folder = await made(tester, 'Bar');
      await tester.pumpWidget(
        EditorScope(
          environment: environment(),
          child: MaterialApp(
            home: WorkspaceScreen(
              folder: folder,
              parts: <EditorPart>[
                ...editorParts,
                EditorPart(
                  title: 'Later',
                  actions: (_, ProjectSession session) => <Widget>[
                    Text('later, over ${session.folder.name}'),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      expect(spinner, findsOneWidget);
      await until(
        tester,
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('later, over Bar'),
        ),
      );
    });
  });

  group('the workspace', () {
    test('has a pane in each region, and no two parts of one title', () {
      expect(<PaneRegion>{
        for (final EditorPart part in editorParts) ?part.pane?.region,
      }, PaneRegion.values.toSet());
      expect(<String>{
        for (final EditorPart part in editorParts) part.title,
      }, hasLength(editorParts.length));
    });

    Future<void> layOut(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ProjectSession session =
          await tester.runAsync(
            () => sessionOver(
              FakeComposition.named(<String>['A', 'B', 'C']).engine(),
            ),
          ) ??
          (throw StateError('the project never opened'));
      await tester.pumpWidget(
        EditorScope(
          environment: EditorEnvironment(store: store),
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(),
              body: WorkspaceLayout(parts: editorParts, session: session),
            ),
          ),
        ),
      );
    }

    // What a part that is built shows in its pane, where the title is not it.
    const Map<String, String> shows = <String, String>{
      'Media': 'Import media',
      'Timeline': 'Split',
      'Inspector': 'Select a layer to see its properties',
      'Preview': '0.00 s / 10.00 s',
    };

    final List<EditorPart> withPane = <EditorPart>[
      for (final EditorPart part in editorParts)
        if (part.pane != null) part,
    ];

    for (final (String screen, Size size) in <(String, Size)>[
      ('a phone', const Size(360, 640)),
      ('a phone held sideways', const Size(640, 360)),
      ('a tablet', const Size(1280, 800)),
    ]) {
      testWidgets('on $screen every pane has its place, and none overflows', (
        WidgetTester tester,
      ) async {
        await layOut(tester, size);
        for (final EditorPart part in withPane) {
          final Finder tab = find.widgetWithText(Tab, part.title);
          if (tab.evaluate().isNotEmpty) {
            await tester.ensureVisible(tab);
            await tester.tap(tab);
            await tester.pump();
            await tester.pump(const Duration(seconds: 1));
          }
          await settle(tester);
          expect(
            find.descendant(
              of: find.byType(Card),
              matching: find.text(shows[part.title] ?? part.title),
            ),
            findsOneWidget,
            reason: part.title,
          );
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a pane the switch of the layout moves keeps what it holds '
        'across the switch', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ProjectSession session =
          await tester.runAsync(
            () => sessionOver(
              FakeComposition.named(<String>['A', 'B', 'C']).engine(),
            ),
          ) ??
          (throw StateError('the project never opened'));
      Future<void> onScreen() => tester.pumpWidget(
        EditorScope(
          environment: EditorEnvironment(store: store),
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(),
              body: WorkspaceLayout(parts: editorParts, session: session),
            ),
          ),
        ),
      );
      await onScreen();
      await settle(tester);
      // The rows are scrolled along their time, and a layer stands selected:
      // what the pane holds of its own, and what the project holds beside it.
      final ScrollableState across = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(CompositionTimeline),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // Zoomed wide enough that both ways of the layout hold the same scroll.
      for (int turns = 0; turns < 6; turns++) {
        if (across.position.maxScrollExtent < 160) {
          await tester.tap(find.byTooltip('Zoom in'));
          await tester.pump();
        }
      }
      expect(
        across.position.maxScrollExtent,
        greaterThanOrEqualTo(160),
        reason: 'the rows are wide enough to scroll down time',
      );
      across.position.jumpTo(120);
      await tester.pump();
      final double scrolled = across.position.pixels;
      expect(scrolled, greaterThan(0), reason: 'the rows really scrolled');
      await tester.runAsync(() async {
        await session.document.engine.layer.select(
          layers: <ItemReference>[const ItemReference.id(28)],
        );
        await session.document.refresh();
      });
      await tester.pump();
      expect(
        find.text('Select a layer to see its properties'),
        findsNothing,
        reason: 'the selected layer shows its properties',
      );
      final Element timeline = tester.element(find.byType(CompositionTimeline));
      // The narrow way, where the same pane stands among the tabs of every region.
      tester.view.physicalSize = const Size(820, 1180);
      await tester.pump(const Duration(milliseconds: 20));
      await settle(tester);
      expect(
        tester.element(find.byType(CompositionTimeline, skipOffstage: false)),
        same(timeline),
        reason: 'the out-of-place timeline is the same pane',
      );
      expect(across.position.pixels, scrolled);
      await tester.tap(find.widgetWithText(Tab, 'Timeline'));
      await settle(tester);
      expect(tester.element(find.byType(CompositionTimeline)), same(timeline));
      expect(across.position.pixels, scrolled);
      // And back to the wide way, holding all of it.
      tester.view.physicalSize = const Size(1180, 820);
      await tester.pump(const Duration(milliseconds: 20));
      await settle(tester);
      expect(tester.element(find.byType(CompositionTimeline)), same(timeline));
      expect(across.position.pixels, scrolled);
      expect(find.text('Select a layer to see its properties'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a pane that stands behind the one looked at takes no focus, '
        'on the walk or by ask', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ProjectSession session =
          await tester.runAsync(
            () => sessionOver(
              FakeComposition.named(<String>['A', 'B', 'C']).engine(),
            ),
          ) ??
          (throw StateError('the project never opened'));
      // Two parts one region deep, each with a field the focus could be given to:
      // the one the tabs look at, and one standing behind it.
      final FocusNode inSight = FocusNode();
      final FocusNode behind = FocusNode();
      addTearDown(inSight.dispose);
      addTearDown(behind.dispose);
      EditorPart fieldedPart(String title, FocusNode node) => EditorPart(
        title: title,
        pane: EditorPane(
          region: PaneRegion.details,
          icon: Icons.title,
          builder: (_, _, _) => TextField(
            focusNode: node,
            decoration: InputDecoration(labelText: title),
          ),
        ),
      );
      await tester.pumpWidget(
        EditorScope(
          environment: EditorEnvironment(store: store),
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(),
              body: WorkspaceLayout(
                parts: <EditorPart>[
                  fieldedPart('In sight', inSight),
                  fieldedPart('Behind', behind),
                ],
                session: session,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(Tab, 'In sight'));
      await tester.pump(const Duration(seconds: 1));
      inSight.requestFocus();
      await tester.pump();
      expect(
        inSight.hasFocus,
        isTrue,
        reason: 'the field looked at took nothing',
      );
      // The walk of a keyboard, over every place the focus can be given from here.
      for (int steps = 0; steps < 40; steps++) {
        final FocusNode? here = FocusManager.instance.primaryFocus;
        FocusScope.of(here!.context!).nextFocus();
        await tester.pump();
        expect(
          behind.hasFocus,
          isFalse,
          reason:
              'the walk landed in the pane standing behind the one looked at',
        );
        if (identical(FocusManager.instance.primaryFocus, here)) break;
      }
      // And a focus the hidden field itself asks for is none: what stands behind
      // the tabs takes no focus at all, by the walk or by ask.
      behind.requestFocus();
      await tester.pump();
      expect(
        behind.hasFocus,
        isFalse,
        reason: 'the pane standing behind took the focus it asked for',
      );
      expect(tester.takeException(), isNull);
    });

    // Two parts of one place, so the tabs of that place have a pane to bring forward and
    // a pane of the person's own standing behind it. Each says in its own words who it is.
    final EditorPart firstPart = EditorPart(
      title: 'First',
      pane: EditorPane(
        region: PaneRegion.library,
        icon: Icons.title,
        builder: (_, _, _) => const Text('where the person put themselves'),
      ),
    );
    final EditorPart keptPart = EditorPart(
      title: 'Kept',
      pane: EditorPane(
        region: PaneRegion.library,
        icon: Icons.notes,
        builder: (_, _, _) => const Text('what the refusal had to say'),
      ),
    );

    /// The layout, wide or narrow as the screen stands, over the two parts, with [reveal]
    /// as its saying of a refused leave.
    Future<void> twoPanesOnScreen(
      WidgetTester tester,
      ProjectSession session,
      LeaveReveal? reveal,
    ) => tester.pumpWidget(
      EditorScope(
        environment: EditorEnvironment(store: store),
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(),
            body: WorkspaceLayout(
              parts: <EditorPart>[firstPart, keptPart],
              session: session,
              revealing: reveal,
            ),
          ),
        ),
      ),
    );

    testWidgets('a refusal built in the same frame as a switch to the narrow way '
        'brings its pane to the front', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ProjectSession session =
          await tester.runAsync(
            () => sessionOver(
              FakeComposition.named(<String>['A', 'B', 'C']).engine(),
            ),
          ) ??
          (throw StateError('the project never opened'));
      await twoPanesOnScreen(tester, session, null);
      await settle(tester);
      expect(find.text('where the person put themselves'), findsOneWidget);
      // The refusal and the change of the way are made together, in one frame: the
      // narrow way builds its tabs there, and a refusal built in that frame is shown by
      // the tabs built with it — not only by tabs that happened to be standing when it
      // came.
      tester.view.physicalSize = const Size(360, 640);
      await twoPanesOnScreen(tester, session, LeaveReveal(keptPart, 1));
      await settle(tester);
      expect(
        find.text('what the refusal had to say'),
        findsOneWidget,
        reason:
            'the tabs built at the switch opened on the pane the refusal named',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a width change with no new refusal leaves the tabs where the '
        'person put them', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ProjectSession session =
          await tester.runAsync(
            () => sessionOver(
              FakeComposition.named(<String>['A', 'B', 'C']).engine(),
            ),
          ) ??
          (throw StateError('the project never opened'));
      await twoPanesOnScreen(tester, session, null);
      await settle(tester);
      // The refusal comes with the change to the narrow way, and is shown.
      tester.view.physicalSize = const Size(360, 640);
      await twoPanesOnScreen(tester, session, LeaveReveal(keptPart, 1));
      await settle(tester);
      expect(find.text('what the refusal had to say'), findsOneWidget);
      // The person puts the tabs where they want them.
      await tester.tap(find.widgetWithText(Tab, 'First'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('where the person put themselves'), findsOneWidget);
      // The same saying, unchanged, stands there as the width changes again. It has
      // been shown already; a refusal already shown drags nobody back from where they
      // put themselves, whoever is building panes at the change.
      tester.view.physicalSize = const Size(1180, 820);
      await twoPanesOnScreen(tester, session, LeaveReveal(keptPart, 1));
      await settle(tester);
      expect(
        find.text('where the person put themselves'),
        findsOneWidget,
        reason: 'the wide way replayed a refusal it had already shown',
      );
      // And back to the narrow way: the same unchanged saying, still moving nothing.
      tester.view.physicalSize = const Size(360, 640);
      await twoPanesOnScreen(tester, session, LeaveReveal(keptPart, 1));
      await settle(tester);
      expect(
        find.text('where the person put themselves'),
        findsOneWidget,
        reason: 'the narrow way replayed a refusal it had already shown',
      );
      expect(tester.takeException(), isNull);
    });
  });
}

/// A pane that tells [session] how to settle for the leave, for as long as it stands: the
/// settling answers as [settles] does, and [went] is told when the pane goes away and its way
/// of settling is taken off the leave with it.
class _HookedPane extends StatefulWidget {
  const _HookedPane({
    required this.session,
    required this.settles,
    required this.went,
  });

  final ProjectSession session;
  final Future<FinishAnswer> Function() settles;
  final VoidCallback went;

  @override
  State<_HookedPane> createState() => _HookedPaneState();
}

class _HookedPaneState extends State<_HookedPane> {
  late final VoidCallback _offTheLeave;

  @override
  void initState() {
    super.initState();
    _offTheLeave = widget.session.onLeaving(widget.settles);
  }

  @override
  void dispose() {
    _offTheLeave();
    widget.went();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('Hooked');
}
