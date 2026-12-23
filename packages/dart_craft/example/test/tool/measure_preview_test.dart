// How a script of the preview measuring program ends, run on the host over the program's own commands, with the
// example's native probe standing in for a command that answers, fails or never answers: one deadline ends the
// script however a command it waits on stands, naming that command; `DONE` is the last thing it prints and keeps,
// whatever answers late; and the program's exit says when that end could not be kept.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_trip/measuring_run.dart' show doneWord, exitCodeAfter;
import 'package:app_trip/program_run.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/measure_preview.dart' show followScript, scriptLimit;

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

  test('a command that never answers ends the script at its deadline, by the '
      'name of that command, and nothing comes after the last word', () async {
    final held = Completer<Object?>();
    final next = Completer<void>();
    probeAnswers({
      'ready': () async => 1,
      'held': () => held.future,
      'after': () async => next.complete(),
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

    // The command answers after the end, as one may in the moments before the program exits: once the command after
    // it has been asked, its row and that command's first line have had their turn to be written.
    held.complete(2);
    await next.future.timeout(heldRunLimit * 10);
    expect(program.kept, lines);
    expect(program.printed, hasLength(lines.length));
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
