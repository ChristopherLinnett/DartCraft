// What leaving the project does while the preview has the project's turn.
//
// A play and a settling scrub each hold the project's turn until the document has read where they
// left the playhead (preview_part's header says the hold; preview_test proves it). A back that
// comes while one of those stands must not close over it: what a leave asks of the engine — has it
// changed, end — would be asked beside a write the engine is still answering, or one the document
// has not read yet. So the leave waits for the turn to come back before it closes anything, and it
// waits through the asking that already stands: the parts finish first as ever, and the turn's
// return is what the asking then stands on.

import 'dart:async';
import 'dart:io';

import 'package:effects_dart_example/editor/common/editor_environment.dart';
import 'package:effects_dart_example/editor/common/project_session.dart';
import 'package:effects_dart_example/editor/common/project_store.dart';
import 'package:effects_dart_example/editor/shell/workspace_layout.dart';
import 'package:effects_dart_example/editor/shell/workspace_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../test/support/preview_rig.dart';
import 'drawing.dart';

/// The seconds a play the stands runs through before it reaches its last frame: the rig's own
/// figures decide it, and a short composition keeps the wait for a natural end short.
const double shortPlay = 1;

void main() {
  late Directory root;
  late ProjectStore store;
  late PreviewRig rig;

  setUp(() async {
    // A tap that meets nothing of what it was meant for shows nothing of what that does.
    WidgetController.hitTestWarningShouldBeFatal = true;
    root = Directory.systemTemp.createTempSync('preview-leave-');
    store = ProjectStore(Directory('${root.path}/projects'));
    rig = PreviewRig()..duration = shortPlay;
  });

  tearDown(() async {
    await rig.end();
    root.deleteSync(recursive: true);
  });

  /// The workspace of a made project over the rig's engine, wide enough that every pane stands,
  /// with the preview's picture on the screen.
  Future<ProjectSession> openWorkspace(WidgetTester tester) async {
    await rig.start();
    final ProjectFolder folder =
        await tester.runAsync(() => store.create('Stage')) ??
        (throw StateError('the project never came'));
    await tester.pumpWidget(
      EditorScope(
        environment: EditorEnvironment(
          store: store,
          startDocument: () async => rig.document,
        ),
        child: MaterialApp(home: WorkspaceScreen(folder: folder)),
      ),
    );
    await drawUntil(tester, () => find.byType(Texture).evaluate().isNotEmpty);
    return tester.widget<WorkspaceLayout>(find.byType(WorkspaceLayout)).session;
  }

  /// Plays from the bar and waits until the play runs.
  Future<void> play(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('preview-play')));
    await drawUntil(
      tester,
      () => find.byIcon(Icons.pause).evaluate().isNotEmpty,
    );
  }

  /// Stands the screen still, the leave not gone through: no page popped, no dialog yet, and the
  /// project still open with its turn.
  void leaveStands(WidgetTester tester, ProjectSession session) {
    expect(
      find.byType(WorkspaceScreen),
      findsOneWidget,
      reason: 'the leave waits for the preview to give the turn back',
    );
    expect(find.text('Unsaved changes'), findsNothing);
    expect(
      session.edits.value,
      isFalse,
      reason: 'the preview still has the turn',
    );
  }

  testWidgets(
    'a back while the preview plays waits for the play to end it before the project closes',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ProjectSession session = await openWorkspace(tester);
      await play(tester);
      // The engine has where the play put the playhead; the play holds the turn until it has ended
      // and its last place stands read. A back comes now, and the page must stand through all of
      // the play: to close while the pause still stands is to end the engine beside a live edit.
      await drawUntil(tester, () => rig.playhead != null);
      await tester.binding.handlePopRoute();
      bool played = false;
      bool pauseLast = true;
      for (int beats = 0; beats < 500; beats++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (find.byType(WorkspaceScreen).evaluate().isEmpty) {
          expect(
            pauseLast,
            isFalse,
            reason: 'the page closed while the play still ran',
          );
          played = true;
          break;
        }
        expect(find.text('Unsaved changes'), findsNothing);
        pauseLast = find.byIcon(Icons.pause).evaluate().isNotEmpty;
      }
      expect(played, isTrue, reason: 'the page never closed');
      // The play ran out to its end and gave the turn back, and only then did the leave ask and
      // close: no save ask met the play (the engine makes no step of a playhead), the preview ends
      // with the page, and the turn stands free.
      expect(
        session.edits.value,
        isTrue,
        reason: 'the play ended and gave the turn back',
      );
      expect(
        rig.asked,
        contains('end'),
        reason: 'the preview ends with the page, after the play',
      );
    },
  );

  testWidgets('a back while the document has not read where the last scrub put the playhead closes only '
      'once it has', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1180, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ProjectSession session = await openWorkspace(tester);
    // A drag of the bar, lifted while its last write stands unread: the rounds answer no more, so
    // the settling scrub keeps the turn with the place the engine has and the document has not read.
    final Rect strip = tester.getRect(find.byKey(const Key('preview-scrub')));
    Offset at(double fraction) =>
        Offset(strip.left + strip.width * fraction, strip.center.dy);
    final TestGesture finger = await tester.startGesture(at(0.2));
    await finger.moveTo(at(0.6));
    await tester.pump(const Duration(milliseconds: 20));
    rig.round = Completer<void>();
    await finger.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(
      rig.playhead,
      isNotNull,
      reason: 'the engine has where the drag put the playhead',
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    // The leave stands at the unread write: it asks the engine nothing of the project until the
    // read has gone through and the turn is back.
    leaveStands(tester, session);
    rig.round!.complete();
    await drawUntil(
      tester,
      () => find.byType(WorkspaceScreen).evaluate().isEmpty,
    );
    expect(session.edits.value, isTrue);
  });
}
