import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft_example/main.dart';
import 'package:integration_waits/waits.dart';

/// Starts a stand-in engine for a test that ends it itself, under a wait named [what], and hands
/// back the engine beside its own shut down: an [endsOnce] guard that the engine, the test and
/// the tear-down [made] registers all reach through once and once only. An engine that starts
/// only after its wait gave up is shut down as it comes, since nothing of the failed test is
/// left to end it; an engine a body fails before its own end is shut down by that tear-down,
/// and by nobody again.
Future<(CraftEngine, Future<void> Function(CraftEngine))> startStandIn(
  String what,
) async {
  final shutDown = endsOnce((CraftEngine late) => late.shutDown());
  final engine = await made(
    CraftEngine.start(standInNoun),
    what,
    end: shutDown,
  );
  return (engine, shutDown);
}
