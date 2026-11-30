// One run of an app under `flutter run --machine`, the protocol Flutter gives a tool that runs an
// app, shared by the programs that prove on a device what no test can: a hot restart, and an
// export that outlives its app. It imports nothing of Flutter, since the programs run on the
// plain Dart VM.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// How long a run that was asked to stop is given before it is killed.
const Duration stopLimit = Duration(seconds: 30);

/// How long what a run printed last is waited for once the run has ended. Its exit can be told before
/// the last of its output has been read, on a machine under load long before. Nothing Flutter starts
/// holds that output open, so a run that has ended is seldom waited for at all; a program that does
/// hold it is waited for this long, and what it prints afterwards is not heard.
const Duration drainLimit = Duration(seconds: 30);

/// How a program is started, in the shape of [Process.start], so that a test can hand over a run
/// that ends and prints in the order it says.
typedef RunStarter = Future<Process> Function(
  String executable,
  List<String> arguments,
);

/// Proves what the command line [arguments] asks [program] for: a device after `-d` and the names of some of
/// [proofs], or of none, which is all of them, in their order. Each is made by [prove], whatever the ones before
/// it came to, and the last line printed, which starts with [word], says whether all of them held. Answers the code
/// the program is to end with: 0 when they did, 1 when one did not, and 64 for a command line that is no such.
Future<int> proveEach(
  List<String> arguments, {
  required String program,
  required List<String> proofs,
  required String word,
  required Future<bool> Function(String device, String proof) prove,
}) async {
  final int deviceFlag = arguments.indexOf('-d');
  if (deviceFlag < 0 || deviceFlag + 1 >= arguments.length) {
    stderr.writeln(
      'usage: dart run $program -d <device> [${proofs.join('] [')}]',
    );
    return 64;
  }
  final String device = arguments[deviceFlag + 1];
  final List<String> named = <String>[...arguments]
    ..removeRange(deviceFlag, deviceFlag + 2);
  final List<String> unknown = named
      .where((String proof) => !proofs.contains(proof))
      .toList();
  if (unknown.isNotEmpty) {
    stderr.writeln('no such proof: ${unknown.join(', ')}');
    return 64;
  }
  bool held = true;
  for (final String proof in named.isEmpty ? proofs : named) {
    held = await prove(device, proof) && held;
  }
  print('$word ${held ? 'all held' : 'FAILED'}');
  return held ? 0 : 1;
}

/// What a proof's reader of the app's lines can ask of the run it reads.
abstract interface class MachineRun {
  /// Asks for the full restart of the app.
  void restart();

  /// Ends the proof: [held] says whether it held. Only the first call counts.
  void end(bool held);
}

/// Runs the app of [target] on [device] with the `--dart-define`s [defines], hands each line the
/// app printed to [onLog] with the run, and answers whether the proof ended held, which is what
/// [onLog] says through [MachineRun.end]. A run that is not ended within [limit], build included,
/// counts as failed, and so does an app that stops while the proof is open, unless [onAppStop] is
/// given: it is told of the stop, with the run and the reason Flutter gave, and the proof is then its
/// to end, though the run may be gone. However the run ends, what it printed before its end is heard
/// first, for [drainLimit] at most: its last line may be what says how the proof ended.
///
/// [failedLine] is the line printed when the proof fails here rather than in the app. [start] starts
/// `flutter`, which a test of this one stands in for.
Future<bool> proveOnDevice({
  required String device,
  required String target,
  required Map<String, String> defines,
  required String label,
  required String failedLine,
  required Duration limit,
  required void Function(String log, MachineRun run) onLog,
  void Function(MachineRun run, Object? reason)? onAppStop,
  RunStarter start = Process.start,
}) async {
  final Process run = await start('flutter', <String>[
    'run',
    '--machine',
    '-d',
    device,
    '-t',
    target,
    for (final MapEntry<String, String> define in defines.entries)
      '--dart-define=${define.key}=${define.value}',
  ]);
  final Completer<bool> ended = Completer<bool>();
  String? appId;
  int nextId = 0;
  bool stopTold = false;
  // A run that has ended, or is ending, has no input to write to, and what it was asked then fails on
  // the input itself: there is nobody left to ask, and the run's own end is what is waited for.
  run.stdin.done.ignore();
  void send(String method, Map<String, Object?> params) => run.stdin.writeln(
    jsonEncode(<Object?>[
      <String, Object?>{'id': nextId++, 'method': method, 'params': params},
    ]),
  );

  final _Control control = _Control(
    ended,
    () => send('app.restart', <String, Object?>{
      'appId': appId,
      'fullRestart': true,
      'pause': false,
      'reason': 'manual',
    }),
  );

  // A line that no encoding reads is a line all the same: a driver that failed on one would leave the
  // run it started behind, which does not end when its input does.
  const Utf8Decoder decoder = Utf8Decoder(allowMalformed: true);
  final Completer<void> outRead = Completer<void>();
  final Completer<void> errorsRead = Completer<void>();
  final StreamSubscription<String> out = run.stdout
      .transform(decoder)
      .transform(const LineSplitter())
      .listen((String line) {
        // What the app prints comes as an event on some devices and as a plain line on others.
        final List<Map<String, Object?>> messages = _messagesOf(line);
        if (messages.isEmpty) {
          onLog(line, control);
        }
        for (final Map<String, Object?> message in messages) {
          final Object? params = message['params'];
          if (params is! Map<String, Object?>) {
            continue;
          }
          switch (message['event']) {
            case 'app.start':
              appId = params['appId'] as String?;
            case 'app.log':
              onLog('${params['log']}', control);
            case 'app.stop':
              if (ended.isCompleted) {
                break;
              }
              if (onAppStop != null) {
                stopTold = true;
                onAppStop(control, params['error']);
              } else {
                print('$failedLine the app stopped: ${params['error']}');
                control.end(false);
              }
          }
        }
      }, onDone: outRead.complete);
  final StreamSubscription<String> errors = run.stderr
      .transform(decoder)
      .transform(const LineSplitter())
      .listen(stderr.writeln, onDone: errorsRead.complete);
  // The run has ended, and what it printed has been heard: its output is closed, or is held by a
  // program it started and no longer waited for.
  final Future<void> heard = run.exitCode.then(
    (int _) =>
        Future.wait(<Future<void>>[outRead.future, errorsRead.future]).timeout(
          drainLimit,
          onTimeout: () {
            stderr.writeln(
              '`flutter run` ended, and its output was still open $drainLimit '
              'later: what is printed from here on is not heard',
            );
            // The bound was told as the whole of it: past it nothing more of the run is
            // heard, whichever way the proof stands. Both subscriptions end here, so what
            // a program the run started prints from here on neither reaches whoever reads
            // the lines nor ends the proof. The proof keeps its own ends: the stop told
            // through onAppStop, the limit, and the run's own going.
            unawaited(out.cancel());
            unawaited(errors.cancel());
            return const <void>[];
          },
        ),
  );
  unawaited(
    heard.then((void _) {
      if (!stopTold) {
        control.end(false);
      }
    }),
  );

  final bool held = await ended.future.timeout(
    limit,
    onTimeout: () {
      print('$failedLine $label did not end within $limit');
      return false;
    },
  );
  if (appId != null) {
    send('app.stop', <String, Object?>{'appId': appId});
  }
  bool gone = await _endsWithin(run);
  if (!gone) {
    run.kill();
    gone = await _endsWithin(run);
  }
  if (gone) {
    await heard;
  } else {
    stderr.writeln('`flutter run` did not end when told to: left alone');
  }
  await out.cancel();
  await errors.cancel();
  return held;
}

final class _Control implements MachineRun {
  _Control(this._ended, this._restart);

  final Completer<bool> _ended;
  final void Function() _restart;

  @override
  void restart() => _restart();

  @override
  void end(bool held) {
    if (!_ended.isCompleted) {
      _ended.complete(held);
    }
  }
}

/// Whether [run], which this program started, ends within [stopLimit].
Future<bool> _endsWithin(Process run) => run.exitCode
    .then((int _) => true)
    .timeout(stopLimit, onTimeout: () => false);

/// The messages of one line of the protocol, which holds a JSON list of them; a line that is none,
/// as the build's own output is, holds no message.
List<Map<String, Object?>> _messagesOf(String line) {
  if (!line.startsWith('[')) {
    return const <Map<String, Object?>>[];
  }
  try {
    final Object? decoded = jsonDecode(line);
    return decoded is List<Object?>
        ? decoded.whereType<Map<String, Object?>>().toList()
        : const <Map<String, Object?>>[];
  } on FormatException {
    return const <Map<String, Object?>>[];
  }
}
