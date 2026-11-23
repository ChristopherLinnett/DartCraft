// What the example's integration tests run in a second Flutter engine of the same process, to see that each
// Flutter engine has engines of its own. The app itself shows one Flutter engine and never runs this.

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'main.dart' show standInNoun;

/// The channel the example's native side answers on the first Flutter engine: `spawn` starts a second Flutter
/// engine on [secondEngine] and answers what it found, `destroy` ends it, and `standIns` counts the stand-in
/// engines the process has started and ended.
const enginesChannel = MethodChannel('dart_craft_example/engines');

/// The entry point of the second Flutter engine: it starts a stand-in engine of its own, calls it, and tells
/// the native side the handle it got and the handles it sees running.
@pragma('vm:entry-point')
Future<void> secondEngine() async {
  WidgetsFlutterBinding.ensureInitialized();
  const second = MethodChannel('dart_craft_example/second');
  try {
    final engine = await CraftEngine.start(standInNoun);
    final echoed = await engine.request('echo', {'from': 'second'});
    final running = await CraftEngine.running();
    await second.invokeMethod<void>('found', {
      'handle': engine.handle,
      'echoed': echoed,
      'running': [for (final found in running) found.handle],
    });
  } on CraftException catch (error) {
    await second.invokeMethod<void>('failed', error.message);
  }
}
