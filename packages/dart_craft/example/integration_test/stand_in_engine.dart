import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:integration_waits/waits.dart';

/// Starts a stand-in engine for a test that ends it itself, under a wait named [what]: an engine
/// that starts only after its wait gave up is shut down as it comes, since nothing of the failed
/// test is left to end it.
Future<CraftEngine> startStandIn(String what) => made(
  CraftEngine.start(standInNoun),
  what,
  end: (CraftEngine late) => late.shutDown(),
  endedByTest: true,
);
