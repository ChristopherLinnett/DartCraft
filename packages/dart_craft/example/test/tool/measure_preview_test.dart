// How a script of the preview measuring program ends, run on the host over the program's own commands, with the
// example's native probe standing in for a command that answers, fails or never answers: one deadline ends the
// script however a command it waits on stands, naming that command; `DONE` is the last thing it prints and keeps,
// whatever answers late, and no command and no picture comes after it; and the program's exit says when that end could
// not be kept.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_trip/measuring_run.dart' show doneWord, exitCodeAfter;
import 'package:app_trip/program_run.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show RepaintBoundary;
import 'package:flutter_test/flutter_test.dart';

import '../../tool/measure_preview.dart'
    show MeasuringScreen, followScript, scriptLimit;

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const probe = MethodChannel('dart_craft_example/probe');

  late ProgramRun program;
  setUp(() => program = ProgramRun('core56_rows.jsonl'));
  tearDown(() => messenger.setMockMethodCallHandler(probe, null));

  /// Answers each `probe` command by its `what`, as [answers] says.
  void probeAnswers(Map<String, Future<Object?> Function()> answers) =>
      messenger.setMockMethodCallHandler(
        probe,
        (call) => answers[(call.arguments as Map)['what']]!(),
      );

  Future<void> follow(String script, {Duration within = heldRunLimit}) =>
      program.of(() => followScript(script, limit: within));

  for (final (how, answer) in <(String, void Function(Completer<Object?>))>[
    ('answers', (held) => held.complete(2)),
    ('fails', (held) => held.completeError(PlatformException(code: 'late'))),
  ]) {
    test('a command that never answers ends the script at its deadline, by the '
        'name of that command; and where it $how after the last word, no line '
        'and no command follows it', () async {
      final held = Completer<Object?>();
      var after = 0;
      probeAnswers({
        'ready': () async => 1,
        'held': () => held.future,
        'after': () async => after++,
      });
      final took = Stopwatch()..start();
      await follow('probe?what=ready; probe?what=held; probe?what=after')
          .timeout(heldRunLimit * 10);
      expect(took.elapsed, greaterThanOrEqualTo(heldRunLimit));
      final lines = [
        'BEGIN probe?what=ready',
        jsonEncode({
          'kind': 'step',
          'step': 'probe?what=ready',
          'ok': true,
          'probe': 1,
        }),
        'BEGIN probe?what=held',
        jsonEncode({
          'kind': 'overdue',
          'limitSeconds': heldRunLimit.inMilliseconds / 1000,
          'waitingOn': ['probe?what=held'],
        }),
        'DONE',
      ];
      expect(program.kept, lines);
      expect(program.printed, [for (final line in lines) 'CORE56 $line']);

      // As one may in the moments before the program exits. Nothing between this answer and the ask of the command
      // after it waits for more than the events that already stand in the queue.
      answer(held);
      await pumpEventQueue();
      expect(after, 0);
      expect(program.kept, lines);
      expect(program.printed, hasLength(lines.length));
    });
  }

  testWidgets('a picture in flight at the deadline is not kept, as one taken '
      'in time is', (tester) async {
    await tester.pumpWidget(const MeasuringScreen());
    await tester.runAsync(() async {
      final second = Completer<void>();
      program.onPrinted = (line) {
        if (line == 'CORE56 BEGIN shot?name=late') second.complete();
      };
      final followed = follow('shot?name=taken;shot?name=late');
      // A picture waits for the end of a frame, which only a pump draws here: the first gets its own, and the second
      // none before the deadline.
      await tester.pump();
      await second.future.timeout(heldRunLimit * 10);
      await followed.timeout(heldRunLimit * 10);
      expect(program.printed.last, 'CORE56 DONE');
      await tester.pump();
      // A picture of the same screen, asked for after the late one: the engine makes them in turn, so the late one has
      // reached the program once this one is here.
      final image = await tester
          .renderObject<RenderRepaintBoundary>(
            find.byType(RepaintBoundary).first,
          )
          .toImage();
      await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await pumpEventQueue();
      expect(program.files, {'core56_rows.jsonl', 'core56_taken.png'});
    });
  });

  test('a script whose commands all end is done: one that fails is a row that '
      'says so, and the next one runs', () async {
    probeAnswers({
      'broken': () async => throw PlatformException(code: 'broken'),
      'unwritable': () async => double.nan,
      'ready': () async => 1,
    });
    await follow(
      'nothing;;http://[;probe?what=broken;probe?what=unwritable;'
      'probe?what=ready;',
      within: scriptLimit,
    ).timeout(heldRunLimit * 10);
    final lines = program.kept;
    expect(lines.last, doneWord);
    expect(
      [
        for (final line in lines)
          if (line.startsWith('{'))
            switch (jsonDecode(line)) {
              {'kind': 'step', 'step': final step, 'ok': final ok} => (
                step,
                ok,
              ),
              {'kind': final kind} => kind,
              final other => other,
            },
      ],
      [
        ('nothing', false),
        ('http://[', false),
        ('probe?what=broken', false),
        ('probe?what=unwritable', false),
        ('probe?what=ready', true),
        'done',
      ],
    );
  });

  test('a program whose end could not be kept says its last word all the same, '
      'and its exit tells', () async {
    probeAnswers({'ready': () async => 1});
    expect(await exitCodeAfter(follow('probe?what=ready')), 0);
    expect(program.printed.last, 'CORE56 $doneWord');
    program.printed.clear();
    // A folder stands where the rows' file goes, so no line of the next script can be kept.
    program.rows.deleteSync();
    Directory(program.rows.path).createSync();
    expect(
      await exitCodeAfter(follow('probe?what=ready'))
          .timeout(heldRunLimit * 10),
      1,
    );
    expect(program.printed.last, 'CORE56 $doneWord');
  });
}
