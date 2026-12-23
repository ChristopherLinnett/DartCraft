// A measuring program's run as a host test sees it: what it printed, and the rows it kept. And what every program of
// one fixed measurement is held to, declared once for the programs of both examples.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_craft/dart_craft.dart' show IoException;
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'measuring_run.dart';

/// Runs of one measuring program on the host, in a temporary folder of their own that stands in for the app's, so
/// that nothing a program keeps is another run's. The running test's tear-down removes it.
final class ProgramRun {
  /// Runs of the program that keeps its rows in the file [rowsFile] of the app's temporary folder.
  ProgramRun(this.rowsFile) {
    addTearDown(() => _temporary.deleteSync(recursive: true));
  }

  /// The name of the program's rows' file.
  final String rowsFile;

  final Directory _temporary = Directory.systemTemp.createTempSync(
    'program_run-',
  );

  /// Every line the program printed.
  final List<String> printed = <String>[];

  /// Told each line as the program prints it.
  void Function(String line)? onPrinted;

  /// The rows' file, whether or not the program has begun it.
  File get rows => File('${_temporary.path}/$rowsFile');

  /// The names of the files the program keeps, and of the folders it made.
  Set<String> get files => <String>{
    for (final FileSystemEntity kept in _temporary.listSync())
      kept.uri.pathSegments.lastWhere((String part) => part.isNotEmpty),
  };

  /// Every line the program kept in its rows' file.
  List<String> get kept => rows.readAsLinesSync();

  /// Runs [program], its lines kept in [printed] and what it writes in the folder of these runs.
  Future<void> of(Future<void> Function() program) => IOOverrides.runZoned(
    () => runZoned(
      program,
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, String line) {
          printed.add(line);
          onPrinted?.call(line);
        },
      ),
    ),
    getSystemTempDirectory: () => _temporary,
  );
}

/// The deadline a run of these tests is given: long enough for a busy machine to reach the call that is held.
const Duration heldRunLimit = Duration(seconds: 1);

/// Declares what the program [name] of one fixed measurement ([measureFixed]), which [measure] runs, is held to, over
/// a stand-in host: a call that never answers, the engine's start or the first request not in [answered], ends it at
/// its deadline by the name of the step, `the engine's start` or [waitsOn], and its last word; and a refusal ends it
/// with the words its readers wait for. [answered] gives the JSON text of each request that is answered, by its
/// method, and [ends] what the program writes for the end's own row of a kind, which is the row with its kind as its
/// `part` where none is given.
void testFixedProgram(
  String name,
  Future<void> Function({Duration limit}) measure, {
  required String waitsOn,
  Map<String, String> answered = const <String, String>{},
  Object? Function(String kind, Map<String, Object?> row)? ends,
}) => group(name, () {
  late StandInHost host;
  late ProgramRun program;
  setUp(() {
    host = StandInHost()
      ..install(
        TestWidgetsFlutterBinding.ensureInitialized()
            .defaultBinaryMessenger
            .setMockMessageHandler,
      )
      ..onStart((_) => 7)
      ..onRequest(
        (RequestCall request) =>
            answered[request.method] ?? Completer<String>().future,
      );
    program = ProgramRun('${name.toLowerCase()}_rows.jsonl');
  });
  tearDown(() => host.uninstall());

  /// Holds that the program, begun over an older run's rows, ends as one whose exit is 0, with the row [row] of [kind]
  /// and then the line [last], and that what it kept is what it printed of its rows. And that it exits in the turn of
  /// the event loop it says that line in: an answer comes in a turn of its own, so none reaches a program that has
  /// ended.
  Future<void> endsWith(
    String kind,
    Map<String, Object?> row,
    String last,
  ) async {
    program.rows.writeAsStringSync('a row of an older run\n');
    bool turned = false;
    program.onPrinted = (String line) {
      if (line == '$name $last') {
        Timer.run(() => turned = true);
      }
    };
    expect(
      await exitCodeAfter(program.of(() => measure(limit: heldRunLimit)))
          .timeout(heldRunLimit * 10),
      0,
    );
    expect(turned, isFalse);
    final Object? written = ends == null
        ? <String, Object?>{'part': kind, ...row}
        : ends(kind, row);
    expect(program.kept.last, jsonEncode(written));
    expect(program.printed, <String>[
      for (final String line in program.kept) '$name $line',
      '$name $last',
    ]);
  }

  Map<String, Object?> waiting(String step) => <String, Object?>{
    'limitSeconds': heldRunLimit.inMilliseconds / 1000,
    'waitingOn': <String>[step],
  };

  test('ends at its deadline where the engine never starts', () async {
    host.onStart((_) => Completer<int>().future);
    await endsWith('overdue', waiting('the engine\'s start'), 'DONE');
  });

  test('ends at its deadline where a step never answers, naming it', () async {
    await endsWith('overdue', waiting(waitsOn), 'DONE');
  });

  test('ends by the refusal of a step that is refused', () async {
    const IoException refusal = IoException('/c', message: 'no start');
    host.onStart((_) => throw refusal);
    await endsWith('failed', <String, Object?>{
      'error': '$refusal',
    }, 'FAILED $refusal');
  });
});
