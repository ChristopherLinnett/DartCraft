import 'allowances.dart';
import 'changelog.dart';
import 'copy.dart';
import 'docs.dart';
import 'gate.dart';
import 'gate_file.dart';
import 'generators.dart';
import 'native.dart';
import 'packages.dart';
import 'pana.dart';
import 'pins.dart';

/// One check of the gate.
final class Stage {
  /// The stage called [name], which [run] carries out on every run that can
  /// make the check, as [missing] answers.
  const Stage(this.name, this.what, this.run, {this.missing, this.beforehand});

  /// What the command line calls it.
  final String name;

  /// What it checks, in a sentence.
  final String what;

  /// Does the check, and answers whether it passed.
  final Future<bool> Function(Gate gate) run;

  /// Why this run cannot make the check at all, in words that say which case
  /// it is, or null where it can. The gate asks before [run]: on an answer it
  /// says the stage is skipped and why, and does not run it, so a stage is
  /// never skipped silently and never fails for what a run cannot have.
  ///
  /// Only what nothing done to the machine would supply is such a reason: a
  /// run that says it cannot reach the built parent, or a system the
  /// toolchain does not run on. A tool the machine can have and lacks is
  /// none, and fails [run] with the fix: a machine that could make the check
  /// never passes without making it. A stage every run can make has none.
  final Future<String?> Function(Gate gate)? missing;

  /// What the stage asks of the machine before it builds anything, which
  /// [gateReady] asks without running the stage: whether it holds, having
  /// said, in the words [run] fails with, what does not. A stage with none is
  /// asked nothing beforehand, and what it lacks is named only when it runs.
  final Future<bool> Function(Gate gate)? beforehand;
}

/// Every stage, in the order a full run takes them. `pins` comes after
/// `analyze`, which has resolved the package whose resolution it reads, and
/// before every stage that builds on the pin: a generator writes its files
/// from the pin, so a pin that is malformed or disagrees is named by the stage
/// that owns the rule before `generated` runs a generator on it. `generated`
/// comes after `analyze`, which has resolved every package a generator may
/// run on, and before `test`, which runs against the files the generators own.
/// `docs` follows `test`: it judges comments of code that already analyses
/// and passes. `publish` and `pana` judge the package as pub.dev would take it,
/// and both ask pub.dev, the dry run for the versions it already holds, so
/// they come after every stage that needs no network: `publish`, the cheaper,
/// before `pana`. The native stages, `android` and `ios`, come last. They
/// alone need more of a machine than Flutter, so a run on a machine without
/// it has held everything else before it says what it skipped, or what the
/// machine lacks; and they are the stages that build in the tree, into
/// folders git ignores, so every stage that reads the tree, or copies it,
/// has done so before they write there. `android` is first of the two as
/// the cheaper.
const allStages = [
  Stage(
    'format',
    'every Dart file is formatted as `dart format` writes it',
    _format,
  ),
  Stage(
    'analyze',
    'the analyzer finds nothing, an info included, and no code reaches a '
        'process it did not start',
    _analyze,
  ),
  Stage(
    'pins',
    'one well formed parent.yaml at the root, no override file anywhere, '
        'and no sibling edge between the packages',
    pinsStage,
  ),
  Stage(
    'generated',
    'every generated file is byte for byte what its generator writes',
    _generated,
  ),
  Stage('test', "every package's tests pass", _test),
  Stage(
    'docs',
    'every published package documents all its public names, and dart doc '
        'finds no warning',
    docsStage,
  ),
  Stage(
    'publish',
    'pub.dev would take every published package as it stands, giving no hint '
        '$gateFile does not name, and every line a change adds to a changelog '
        'stands under the version its package declares',
    _publish,
  ),
  Stage(
    'pana',
    'pana, the tool pub.dev scores with, loses no point of a published '
        'package that $gateFile does not name',
    panaStage,
  ),
  Stage(
    'android',
    "each app's Kotlin and its plugins' compile against the parent at the "
        'pin, and their JVM unit tests run and pass',
    androidStage,
    missing: androidMissing,
  ),
  Stage(
    'ios',
    "every plugin's Swift is formatted and linted as the parent's and builds "
        "against the parent at the pin, each app's project reaches its plugin's "
        "sibling packages and builds every test file written, each app's tests "
        'run and pass with every suite reported, and what a person wrote holds '
        'in Swift 6 mode',
    iosStage,
    missing: iosMissing,
    beforehand: iosBeforehand,
  ),
];

/// Formats, without writing, the Dart files the tree lists. `dart format`
/// handed a folder walks everything in it, git's ignored folders among them,
/// where Flutter leaves a copy of the plugin as it stood when Flutter last
/// resolved: a file mended since would fail there, on a copy no commit holds.
/// A tree with more files than one command line holds is formatted in
/// several commands, each run, so one run names every file that fails.
Future<bool> _format(Gate gate) async {
  final dart = filesOfKind(
    gate.root,
    await filesOf(gate.root, gate.shell),
    '.dart',
  );
  var passed = true;
  for (final batch in inBatches(dart)) {
    final code = await gate.shell.run('dart', [
      'format',
      '--output=none',
      '--set-exit-if-changed',
      ...batch,
    ], directory: gate.root);
    if (code != 0) passed = false;
  }
  return passed;
}

/// The analyzer over the whole tree, and the process rule over every Dart file
/// of it, which a program of the gate's own holds, whatever the analysis
/// options of a package say. Both run, so one run names every fault.
Future<bool> _analyze(Gate gate) async {
  for (final package in gate.packages) {
    if (!await gate.resolve(package)) return false;
  }
  // One run from the top reads every package below it, each by its own rules.
  final analyzed = await gate.shell.run(
    'dart',
    analyzeArguments,
    directory: gate.root,
  );
  final reached = await gate.shell.run('dart', [
    'run',
    'craft_gate:foreign_processes',
  ], directory: gate.root);
  return analyzed == 0 && reached == 0;
}

/// The rules of AGENTS.md §3, over the whole tree: every generated file is what
/// its generator writes, in a place a generator owns, held by a commit, and
/// named on its first line by the generator that wrote it. A generator the
/// run could not hand the parent it needs is named in a line of its own, and
/// fails the stage on every run but the one that says it has no parent.
///
/// Every package is resolved first, as `analyze` resolves it, and for the
/// same reason a run is told of a lock that no longer matches its manifest
/// before anything else: a generator command run through `dart run` would
/// otherwise resolve while it ran, and the comparison that follows would
/// blame it for the lock the run rewrote. Resolution as the gate runs it
/// takes each lock strictly, so it says plainly when one must move, and
/// moves none of its own accord.
Future<bool> _generated(Gate gate) async {
  // The gate file is read first, and refused before anything runs, as every
  // refusal is: the resolve below is a tool too.
  final registry = GeneratorRegistry.read(gate.root);
  if (!registry.isSound) {
    for (final problem in registry.problems) {
      gate.say('gate: generated: $problem');
    }
    return false;
  }
  // What a generator would resolve on the quiet is resolved here first,
  // strictly by the lock, so the comparison below sees the tree the run
  // meant and no generator is blamed for a lock pub had to write.
  var resolved = true;
  for (final package in gate.packages) {
    resolved = await gate.resolve(package) && resolved;
  }
  if (!resolved) return false;
  final problems = await checkGenerators(
    root: gate.root,
    shell: gate.shell,
    environment: gate.environment,
    skipped: (line) => gate.say('gate: generated: $line'),
  );
  for (final problem in problems) {
    gate.say('gate: generated: $problem');
  }
  return problems.isEmpty;
}

Future<bool> _test(Gate gate) async {
  var passed = true;
  for (final package in gate.packages.where((package) => package.hasTests)) {
    // Flutter runs get `-j 4`: the test files of a package say nothing of
    // what each costs to run, and one bound of four testers is what every
    // `flutter test` of the gate works within — so a run stopped mid-test
    // ends no more of a tool's testers than that, and the machine never
    // meets more of them than it was told to hold. Dart's own `dart test`
    // starts as it starts.
    final arguments = package.usesFlutter
        ? const ['test', '-j', '4']
        : const ['test'];
    if (!await gate.resolve(package) ||
        await gate.shell.run(
              package.tool,
              arguments,
              directory: package.directory,
            ) !=
            0) {
      gate.say('gate: test: ${package.name} failed');
      passed = false;
    }
  }
  return passed;
}

/// Asks pub whether it would publish each published package, without
/// publishing: `pub publish --dry-run` exits 0 only when it has no warning.
///
/// The dry run reads git too, and warns about every file a commit does not
/// hold yet. A change under review is uncommitted, so the dry run is given a
/// copy of the tree as a commit of it would be, outside any repository: what
/// it then judges is the package, the same before the commit as after it.
///
/// A hint is not a warning: it never fails pub's own verdict. But a hint is
/// something to have understood before publishing, so a hint passes only when
/// the gate file names it, with its reason, and a name in the file that no
/// live hint matches fails in turn, so the file cannot leave unread things
/// lying in it.
///
/// Of a changelog the dry run asks only that it names the version pub.dev
/// would show it beside, so that what stands there is of that version is held
/// here first ([changelogsStand]), and a run names a fault of either. A tree
/// a link leads out of is judged no further than that: no copy is made of it
/// ([cleanCopy]), and no file of it is asked after.
Future<bool> _publish(Gate gate) async {
  final published = gate.published;
  if (published.isEmpty) return true;
  final allowances = await allowancesFor(gate, 'publish');
  if (allowances == null) return false;
  final copy = await cleanCopy(gate, 'publish');
  if (copy == null) return false;
  try {
    var passed = await changelogsStand(gate);
    for (final package in published) {
      final folder = packageFolder(gate, copy, package);
      final resolved = await gate.shell.run(package.tool, [
        'pub',
        'get',
        '--enforce-lockfile',
      ], directory: folder);
      final dryRun = resolved == 0
          ? await gate.shell.capture(package.tool, [
              'pub',
              'publish',
              '--dry-run',
            ], directory: folder)
          : null;
      if (dryRun == null) {
        gate.say(
          'gate: publish: pub.dev would not take ${package.name} as it stands',
        );
        passed = false;
        continue;
      }
      echoRun(gate, dryRun);
      if (dryRun.exitCode != 0) {
        gate.say(
          'gate: publish: pub.dev would not take ${package.name} as it stands',
        );
        passed = false;
        continue;
      }
      final hints = dryRunHints(dryRun.stdout);
      final counted = dryRunHintCount(dryRun.stdout);
      if (counted == null) {
        gate.say(
          'gate: publish: ${package.name}: the dry run prints no count of its '
          'hints, so the gate cannot tell it read them all.',
        );
        passed = false;
        continue;
      }
      if (counted != hints.length) {
        gate.say(
          'gate: publish: ${package.name}: the dry run counts $counted '
          '${counted == 1 ? 'hint' : 'hints'} and the gate reads '
          '${hints.length}: pub words its hints in a way the gate does not '
          'read, and a hint it cannot read never passes.',
        );
        passed = false;
        continue;
      }
      final judged = judge(
        hints,
        allowances.hintsOf(package.name),
        (hint, allowance) => hintMatches(hintFirstLine(hint), allowance.hint),
      );
      for (final (hint, allowance) in judged.allowed) {
        gate.say(
          'gate: publish: ${package.name}: the hint named '
          '${hintFirstLine(hint)} is allowed by name, with its reason, in '
          '$gateFile: ${allowance.reason}',
        );
      }
      for (final hint in judged.unallowed) {
        gate.say(
          'gate: publish: ${package.name}: the dry run gives a hint the '
          'allowances do not name:',
        );
        for (final line in hint.split('\n')) {
          gate.say('  $line');
        }
        gate.say(
          'gate: publish: ${package.name}: understand the hint, then name '
          'it under publish in $gateFile with its reason, or mend the '
          'package.',
        );
      }
      for (final stale in judged.stale) {
        gate.say(
          'gate: publish: ${package.name}: the allowance for the hint '
          '"${stale.hint}" is stale: the dry run gives it no more; take the '
          'line out of $gateFile.',
        );
      }
      if (!judged.passes) passed = false;
    }
    return passed;
  } finally {
    await copy.delete(recursive: true);
  }
}
