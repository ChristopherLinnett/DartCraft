// An Android activity that finishes while the process lives, for real, which no test can make: the plugin's detach
// must end the engines its Flutter engine started, and the next activity's plugin instance must find none running.
//
// Install the app built with this file as its target, start it, finish its activity (the back key), start it again,
// and read what the device's log says under `LC2 ACTIVITY`: the first Dart starts one engine, and the Dart of the
// next activity finds none running and the engine the first started ended, by the example's own count.

// The lines are this program's output.
// ignore_for_file: avoid_print

import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:dart_craft_example/second_engine.dart';
import 'package:flutter/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox());
  final counts = (await enginesChannel.invokeMapMethod<String, int>(
    'standIns',
  ))!;
  final running = [
    for (final engine in await CraftEngine.running()) engine.handle,
  ];
  print(
    'LC2 ACTIVITY found running $running; the process has started '
    '${counts['started']} stand-in engines and ended ${counts['ended']}',
  );
  if (counts['started'] == 0) {
    final engine = await CraftEngine.start(standInNoun);
    print('LC2 ACTIVITY started engine ${engine.handle}');
  }
}
