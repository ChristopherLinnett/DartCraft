import 'dart:io';

import 'package:path/path.dart' as p;

import 'gate.dart';

/// The line dartdoc ends with, naming what it found. dartdoc exits 0 even
/// after warnings, so this line is the verdict, and it goes to stderr.
final _summary = RegExp(r'^Found (\d+) warnings? and (\d+) errors?\.$');

/// The `docs` stage: the documentation is complete, and what is written holds
/// up.
///
/// Two official tools answer this, and neither answers it alone. The analyzer
/// holds the rule that every public name carries a doc comment, the rule
/// `public_member_api_docs` states in the gate's own analysis options; it
/// runs as the analyze stage runs it, over each published package's library.
/// dartdoc judges the comments that exist: an unresolved doc reference, or
/// anything else it calls a warning or an error, fails the stage. Neither the
/// output folder's being filled nor dartdoc's exit code says anything about
/// warnings, so the stage reads the tool's own summary line, and shows the
/// tool's own lines when it finds a finding.
Future<bool> docsStage(Gate gate) async {
  var passed = true;
  // dartdoc writes a whole generated site where it is pointed; the stage
  // wants the verdict and nothing else, so it is pointed at a scratch folder
  // of its own, gone when the stage is done, as publish's copy is.
  final scratch = await Directory.systemTemp.createTemp('craft-gate-docs-');
  try {
    for (final package in gate.published) {
      if (!await gate.resolve(package)) return false;
      // The package's own library holds its public names; a package nested
      // below it is no part of what is published, and the analyze stage
      // holds that one.
      final analysis = await gate.shell.capture('dart', [
        ...analyzeArguments,
        'lib',
      ], directory: package.directory);
      if (analysis.exitCode != 0) {
        gate.say(
          'gate: docs: ${package.name}: the analyzer finds something in lib, and '
          'the rule that every public name is documented is the analyzer\'s '
          'rule.',
        );
        echoRun(gate, analysis);
        passed = false;
      }
      final out = Directory(p.join(scratch.path, package.name));
      await out.create(recursive: true);
      // No --validate-links: that flag counts a broken link to any file of
      // the repository that the documentation points at but does not
      // generate, so it condemns a README for naming its own LICENSE; the
      // references of the documentation itself, the [names] Dart writes,
      // dartdoc checks whatever the flags.
      final docs = await gate.shell.capture('dart', [
        'doc',
        '--output',
        out.path,
      ], directory: package.directory);
      if (docs.exitCode != 0) {
        gate.say(
          'gate: docs: ${package.name}: dart doc itself failed, exit '
          '${docs.exitCode}.',
        );
        echoRun(gate, docs);
        passed = false;
        continue;
      }
      final found = _lastSummary(docs.stderr);
      if (found == null) {
        gate.say(
          'gate: docs: ${package.name}: dart doc answered no summary of its '
          'warnings and errors, so it did not finish judging them.',
        );
        echoRun(gate, docs);
        passed = false;
        continue;
      }
      final (warnings, errors) = found;
      if (warnings > 0 || errors > 0) {
        gate.say(
          'gate: docs: ${package.name}: dart doc found $warnings '
          '${warnings == 1 ? 'warning' : 'warnings'} and $errors '
          '${errors == 1 ? 'error' : 'errors'}.',
        );
        echoRun(gate, docs);
        passed = false;
      }
    }
    return passed;
  } finally {
    await scratch.delete(recursive: true);
  }
}

/// dartdoc's last summary line in [output], with its counts, or null when it
/// printed none.
(int, int)? _lastSummary(String output) {
  RegExpMatch? last;
  for (final line in output.split('\n')) {
    final found = _summary.firstMatch(line.trim());
    if (found != null) last = found;
  }
  if (last == null) return null;
  return (int.parse(last.group(1)!), int.parse(last.group(2)!));
}
