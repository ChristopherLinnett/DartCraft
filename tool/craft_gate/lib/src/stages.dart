import 'dart:io';

import 'package:path/path.dart' as p;

import 'gate.dart';
import 'generators.dart';
import 'packages.dart';

/// One check of the gate.
final class Stage {
  /// The stage called [name], which [run] carries out.
  const Stage(this.name, this.what, this.run);

  /// What the command line calls it.
  final String name;

  /// What it checks, in a sentence.
  final String what;

  /// Does the check, and answers whether it passed.
  final Future<bool> Function(Gate gate) run;
}

/// Every stage, in the order a full run takes them. `generated` comes after
/// `analyze`, which has resolved every package a generator may run on, and
/// before `test`, which runs against the files the generators own.
const allStages = [
  Stage(
    'format',
    'every Dart file is formatted as `dart format` writes it',
    _format,
  ),
  Stage('analyze', 'the analyzer finds nothing, an info included', _analyze),
  Stage(
    'generated',
    'every generated file is byte for byte what its generator writes',
    _generated,
  ),
  Stage('test', "every package's tests pass", _test),
  Stage(
    'publish',
    'pub.dev would take every published package as it stands',
    _publish,
  ),
];

Future<bool> _format(Gate gate) async =>
    await gate.shell.run('dart', [
      'format',
      '--output=none',
      '--set-exit-if-changed',
      '.',
    ], directory: gate.root) ==
    0;

Future<bool> _analyze(Gate gate) async {
  for (final package in gate.packages) {
    if (!await gate.resolve(package)) return false;
  }
  // One run from the top reads every package below it, each by its own rules.
  return await gate.shell.run('dart', [
        'analyze',
        '--fatal-infos',
      ], directory: gate.root) ==
      0;
}

/// The rules of AGENTS.md §3, over the whole tree: every generated file is what
/// its generator writes, in a place a generator owns, held by a commit, and
/// named on its first line by the generator that wrote it.
Future<bool> _generated(Gate gate) async {
  final problems = await checkGenerators(root: gate.root, shell: gate.shell);
  for (final problem in problems) {
    gate.say('gate: generated: $problem');
  }
  return problems.isEmpty;
}

Future<bool> _test(Gate gate) async {
  var passed = true;
  for (final package in gate.packages.where((package) => package.hasTests)) {
    if (!await gate.resolve(package) ||
        await gate.shell.run(package.tool, [
              'test',
            ], directory: package.directory) !=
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
Future<bool> _publish(Gate gate) async {
  final published = gate.packages.where((package) => package.published);
  if (published.isEmpty) return true;
  final copy = await Directory.systemTemp.createTemp('craft-gate-publish-');
  try {
    for (final file in await filesOf(gate.root, gate.shell)) {
      final target = File(p.join(copy.path, file));
      await target.parent.create(recursive: true);
      await File(p.join(gate.root.path, file)).copy(target.path);
    }
    var passed = true;
    for (final package in published) {
      final folder = Directory(
        p.normalize(
          p.join(
            copy.path,
            p.relative(package.directory.path, from: gate.root.path),
          ),
        ),
      );
      final resolved = await gate.shell.run(package.tool, [
        'pub',
        'get',
        '--enforce-lockfile',
      ], directory: folder);
      if (resolved != 0 ||
          await gate.shell.run(package.tool, [
                'pub',
                'publish',
                '--dry-run',
              ], directory: folder) !=
              0) {
        gate.say(
          'gate: publish: pub.dev would not take ${package.name} as it stands',
        );
        passed = false;
      }
    }
    return passed;
  } finally {
    await copy.delete(recursive: true);
  }
}
