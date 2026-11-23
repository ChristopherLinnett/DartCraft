// A hot restart for real, which no test can make: run the example in debug with this file as its target
// (`flutter run -d <device> -t tool/hot_restart.dart`), wait for the line `CORE34 STARTED`, press `R`, and read
// what the Dart that restarted prints, to `CORE34 DONE`.
//
// The first Dart starts the stand-in engine and three jobs on it:
// - one it hears the answer of, and says so to the native side, as every job's Dart does;
// - one whose answer it hears but never gets to say so, as a Dart that restarts in the moment a job ends does not;
// - one still running when it is restarted.
//
// The Dart that restarted finds the engine still running, and must find the second job, with its answer, and the
// third, whose progress goes on and whose answer arrives; the first is not found again.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'dart:async';
import 'dart:ui' as ui;

import 'package:dart_craft/dart_craft.dart';
// The bridge itself, to make one whose Dart never tells the native side that it heard an answer.
// ignore: implementation_imports
import 'package:dart_craft/src/craft_engine.dart';
import 'package:dart_craft_example/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A messenger whose Dart never gets to say that it heard a job's answer.
final class _NeverTells implements BinaryMessenger {
  _NeverTells(this.inner);

  final BinaryMessenger inner;

  @override
  Future<ByteData?> send(String channel, ByteData? message) async =>
      channel == 'dev.flutter.pigeon.dart_craft.CraftBridgeApi.forgetJob'
      ? null
      : inner.send(channel, message);

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      inner.setMessageHandler(channel, handler);

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    ui.PlatformMessageResponseCallback? callback,
  ) async {
    // What the messenger's own method has given way to.
    ui.channelBuffers.push(channel, data, callback ?? (_) {});
  }
}

Future<void> _start() async {
  final engine = await CraftEngine.start(standInNoun);
  // The Dart that never says so goes first: the bridge that listens last is the one the job events reach.
  final untold =
      await (await CraftBridge(
            binaryMessenger: _NeverTells(
              ServicesBinding.instance.defaultBinaryMessenger,
            ),
          ).runningEngines())
          .singleWhere((found) => found.handle == engine.handle)
          .startJob('count', {'beats': 2, 'ms': 10});
  await untold.result;
  final heard = await engine.startJob('count', {'beats': 1});
  await heard.result;
  final running = await engine.startJob('count', {'beats': 200, 'ms': 50});
  await running.progress.first;
  print(
    'CORE34 STARTED engine ${engine.handle}: heard and said so ${heard.id}, '
    'heard and never said so ${untold.id}, running ${running.id}',
  );
}

Future<void> _find(CraftEngine engine) async {
  final found = await engine.jobs();
  print(
    'CORE34 FOUND engine ${engine.handle}: '
    '${[for (final job in found) job.id]}',
  );
  for (final job in found) {
    final reports = <int>[];
    job.progress.listen((progress) => reports.add(progress.done));
    final Object? answer;
    try {
      answer = await job.result;
    } on CraftException catch (error) {
      print('CORE34 FAILED job ${job.id}: $error');
      continue;
    }
    final inOrder = [...reports]..sort();
    print(
      'CORE34 RESULT job ${job.id}: $answer after ${reports.length} reports '
      '${reports.isEmpty ? '' : 'from ${reports.first} to ${reports.last}, '}'
      '${'$inOrder' == '$reports' ? 'in order' : 'OUT OF ORDER'}',
    );
  }
  // What the native side has been told was heard, it lists no more.
  await Future<void>.delayed(const Duration(milliseconds: 300));
  print('CORE34 LEFT ${[for (final job in await engine.jobs()) job.id]}');
  await engine.shutDown();
  print('CORE34 DONE');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  final running = await CraftEngine.running(noun: standInNoun);
  if (running.isEmpty) {
    await _start();
  } else {
    await _find(running.last);
  }
}
