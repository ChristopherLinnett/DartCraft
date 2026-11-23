import 'dart:io';

import 'packages.dart';
import 'shell.dart';
import 'stages.dart';

/// What a stage is given to do its work with.
final class Gate {
  /// The gate over the repository at [root], run in [environment], the
  /// process's own when none is given.
  Gate({
    required this.root,
    required this.packages,
    required this.shell,
    required this.say,
    Map<String, String>? environment,
  }) : environment = environment ?? Platform.environment;

  /// The repository's top folder.
  final Directory root;

  /// Its packages, the root's own first.
  final List<Package> packages;

  /// The tools.
  final Shell shell;

  /// Where the gate's own lines go.
  final void Function(String line) say;

  /// The variables the run was started with: where a stage finds what a
  /// machine has and a repository does not hold, the folder of built parents
  /// among them. No file of the repository is read for any of it.
  final Map<String, String> environment;

  /// The packages the repository publishes: the ones pub.dev would hold, and
  /// so the ones the stages that speak for pub.dev judge.
  List<Package> get published => [
    for (final package in packages)
      if (package.published) package,
  ];

  final Set<String> _resolved = {};

  /// Resolves [package]'s dependencies exactly as its lock file names them,
  /// once in a run however many stages need them.
  Future<bool> resolve(Package package) async {
    if (_resolved.contains(package.directory.path)) return true;
    final code = await shell.run(package.tool, [
      'pub',
      'get',
      '--enforce-lockfile',
    ], directory: package.directory);
    if (code != 0) {
      say(
        'gate: ${package.name}: its dependencies do not resolve as '
        'pubspec.lock names them',
      );
      return false;
    }
    _resolved.add(package.directory.path);
    return true;
  }
}

/// The exit code of a command line one of the gate's own programs cannot take.
const usageError = 64;

/// How the gate runs the analyzer: every info fatal, each package read by its
/// own options. The analyze stage runs it over the whole tree once; the docs
/// stage runs this same command over each published package's library, so
/// the two can never drift into holding the rules, the documentation rule
/// among them, to different bars.
const analyzeArguments = ['analyze', '--fatal-infos'];

/// Shows what a tool printed among the gate's own lines, so a finding reads
/// as it does when the tool is run by hand.
void echoRun(Gate gate, RunResult result) {
  for (final printed in [result.stdout, result.stderr]) {
    final words = printed.trim();
    if (words.isEmpty) continue;
    for (final line in words.split('\n')) {
      gate.say(line);
    }
  }
}

/// Runs the stages [arguments] name, or every stage when they name none, over
/// the repository at [root], and answers the exit code: 0 when every stage
/// passed, 1 when one failed, [usageError] when the command line is wrong.
///
/// Every named stage runs even after one fails, so one run names every stage
/// that fails. The stages read [environment], the process's own when none is
/// given.
Future<int> runGate(
  List<String> arguments, {
  required Directory root,
  required Shell shell,
  required void Function(String line) say,
  List<Stage> stages = allStages,
  Map<String, String>? environment,
}) async {
  final unknown = arguments.where(
    (argument) => stages.every((stage) => stage.name != argument),
  );
  if (unknown.isNotEmpty) {
    say('gate: no stage is called ${unknown.join(', ')}');
    say('usage: dart run craft_gate:gate [stage…]');
    for (final stage in stages) {
      say('  ${stage.name}: ${stage.what}');
    }
    return usageError;
  }
  final gate = Gate(
    root: root,
    packages: await packagesOf(root, shell),
    shell: shell,
    say: say,
    environment: environment,
  );
  final failed = <String>[];
  for (final stage in stages) {
    if (arguments.isNotEmpty && !arguments.contains(stage.name)) continue;
    say('gate: ${stage.name}: ${stage.what}');
    if (await stage.run(gate)) {
      say('gate: ${stage.name}: passed');
    } else {
      say('gate: ${stage.name}: FAILED');
      failed.add(stage.name);
    }
  }
  if (failed.isEmpty) {
    say('gate: passed');
    return 0;
  }
  say('gate: failed: ${failed.join(' ')}');
  return 1;
}
