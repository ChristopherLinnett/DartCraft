// Runs the real hot restart of `hot_restart.dart` on a device, by one command, from the example's
// folder:
//
//   dart run tool/run_hot_restart.dart -d <device> [succeed] [cancel] [ended]
//
// With no flavor named it proves every one. It drives `flutter run --machine`, the protocol Flutter
// gives a tool that runs an app: it asks for the full restart when the app says its export is
// under way, prints the proof's lines, and ends 0 only when every flavor ended `ok`. Nothing here
// asks which platform the device is.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'hot_restart_lines.dart';

/// How long one flavor may take, its build included, before it counts as failed: an export on a
/// busy machine takes minutes, and nothing here is allowed to wait for good.
const Duration flavorLimit = Duration(minutes: 40);

/// How long a run that was asked to stop is given before it is killed.
const Duration stopLimit = Duration(seconds: 30);

Future<void> main(List<String> arguments) async {
  final int deviceFlag = arguments.indexOf('-d');
  if (deviceFlag < 0 || deviceFlag + 1 >= arguments.length) {
    stderr.writeln(
      'usage: dart run tool/run_hot_restart.dart -d <device> '
      '[${flavors.join('] [')}]',
    );
    exit(64);
  }
  final String device = arguments[deviceFlag + 1];
  final List<String> named = <String>[...arguments]
    ..removeRange(deviceFlag, deviceFlag + 2);
  final List<String> unknown = named
      .where((String flavor) => !flavors.contains(flavor))
      .toList();
  if (unknown.isNotEmpty) {
    stderr.writeln('no such flavor: ${unknown.join(', ')}');
    exit(64);
  }
  bool held = true;
  for (final String flavor in named.isEmpty ? flavors : named) {
    held = await _prove(device, flavor) && held;
  }
  print('$proofWord ${held ? 'all held' : 'FAILED'}');
  exit(held ? 0 : 1);
}

/// Runs one [flavor] on [device], and answers whether it ended `ok`.
Future<bool> _prove(String device, String flavor) async {
  final Process run = await Process.start('flutter', <String>[
    'run',
    '--machine',
    '-d',
    device,
    '-t',
    'tool/hot_restart.dart',
    '--dart-define=$flavorDefine=$flavor',
  ]);
  final Completer<bool> ended = Completer<bool>();
  void end(bool held) {
    if (!ended.isCompleted) {
      ended.complete(held);
    }
  }

  String? appId;
  int nextId = 0;
  bool restarted = false;
  void send(String method, Map<String, Object?> params) => run.stdin.writeln(
    jsonEncode(<Object?>[
      <String, Object?>{'id': nextId++, 'method': method, 'params': params},
    ]),
  );

  void onLog(String log) {
    if (!log.contains(proofWord)) {
      return;
    }
    print(log.substring(log.indexOf(proofWord)));
    if (log.contains(restartNow) && !restarted) {
      restarted = true;
      send('app.restart', <String, Object?>{
        'appId': appId,
        'fullRestart': true,
        'pause': false,
        'reason': 'manual',
      });
    } else if (log.contains(proofDone)) {
      end(log.contains(proofHeld(flavor)));
    } else if (log.contains(proofFailed)) {
      end(false);
    }
  }

  final StreamSubscription<String> out = run.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((String line) {
        // What the app prints comes as an event on some devices and as a plain line on others.
        final List<Map<String, Object?>> messages = _messagesOf(line);
        if (messages.isEmpty) {
          onLog(line);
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
              onLog('${params['log']}');
            case 'app.stop':
              if (!ended.isCompleted) {
                print('$proofFailed the app stopped: ${params['error']}');
                end(false);
              }
          }
        }
      });
  final StreamSubscription<String> errors = run.stderr
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(stderr.writeln);
  unawaited(run.exitCode.then((int _) => end(false)));

  final bool held = await ended.future.timeout(
    flavorLimit,
    onTimeout: () {
      print('$proofFailed $flavor did not end within $flavorLimit');
      return false;
    },
  );
  if (appId != null) {
    send('app.stop', <String, Object?>{'appId': appId});
  }
  if (!await _endsWithin(run)) {
    run.kill();
    if (!await _endsWithin(run)) {
      stderr.writeln('`flutter run` did not end when told to: left alone');
    }
  }
  await out.cancel();
  await errors.cancel();
  return held;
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
