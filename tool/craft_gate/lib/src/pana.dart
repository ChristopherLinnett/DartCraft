import 'dart:convert';

import 'allowances.dart';
import 'copy.dart';
import 'gate.dart';
import 'gate_file.dart';
import 'host.dart';
import 'hosted.dart';

/// A point pana lost, in pana's own words.
final class _LostPoint {
  _LostPoint(
    this.section,
    this.title,
    this.point,
    this.granted,
    this.max,
    this.message,
  );

  /// The id of the section the point is lost in.
  final String section;

  /// The section's title, as pana prints it.
  final String title;

  /// The name of the point, as pana prints it.
  final String point;

  /// The points it won.
  final int granted;

  /// The points it could win.
  final int max;

  /// What pana says under the point's heading.
  final String message;
}

/// What one pana report says: its points and lost points, or why the report
/// could not be read.
final class _Report {
  _Report.scores(this.granted, this.max, this.lost) : problem = null;

  _Report.unreadable(this.problem) : granted = 0, max = 0, lost = const [];

  final String? problem;
  final int granted;
  final int max;
  final List<_LostPoint> lost;
}

/// One point of a section summary, as pana writes it:
/// `### [x] 0/10 points: Package has an example`.
final _point = RegExp(r'^### \[(.)\] (\d+)/(\d+) points: (.+)$');

/// The `pana` stage: every published package scored by the very tool pub.dev
/// scores with, losing no point, or losing only points the gate file
/// names with their reasons.
///
/// An allowance may depend on a package of the repository not being on
/// pub.dev yet ([PointAllowance.unpublished]), since pana cannot resolve a
/// package whose dependency pub.dev does not hold. The stage asks pub.dev, or
/// the stand-in of it the run names ([hostedStandIn]), whether it holds that
/// package at the version its manifest gives ([hostedHolds]). Where it does,
/// the allowance is none any more, so the point it named must be earned and
/// nobody edits the gate file. Where it does not, the allowance applies as
/// any other, and one that names no point pana loses is stale.
///
/// The pana run is the one the lock file pins, so a run scores as its
/// neighbours score and a scoring change arrives as a lock-file change. It
/// needs the network, and takes several times as long as the publish
/// stage's dry run. pana exits 0
/// whatever it scores and prints its report as one JSON object when asked
/// with `--json`, so the report is what the stage judges. Each section's
/// points are numbers in it; the names of the points within a section are
/// only the headings of the section's summary, so the stage reads those
/// headings and holds them to the section's own numbers.
///
/// `--no-dartdoc` because pana's own dartdoc step can run no dartdoc this
/// repository allows: by default it installs one with
/// `dart pub global activate`, which installs machine-wide, and given a
/// command instead it passes flags only the dartdoc package knows, which the
/// SDK's `dart doc` refuses. A second dartdoc pinned beside the SDK's would
/// judge the documentation by another tool than the docs stage runs. So pana
/// leaves out the points it gives for the share of the API that is
/// documented, the score says so, and the docs stage holds that bar instead,
/// and higher: every public name documented, not a share of them.
Future<bool> panaStage(Gate gate) async {
  final published = gate.published;
  if (published.isEmpty) return true;
  final allowances = await allowancesFor(gate, 'pana');
  if (allowances == null) return false;
  // `dart run pana` finds pana through the root package's resolution, and the
  // root's lock file pins pana as surely as it pins everything else.
  if (!await gate.resolve(gate.packages.first)) return false;
  // pana resolves and builds where it points, so it is pointed at the same
  // clean copy the publish stage judges, never at the tree under review.
  final copy = await cleanCopy(gate, 'pana');
  if (copy == null) return false;
  try {
    var passed = true;
    final standIn = hostedStandIn(gate.environment);
    if (standIn != null) {
      gate.say(
        'gate: pana: $standIn stands in for pub.dev on this run, as '
        '$hostedUrlSetting names it.',
      );
    }
    final onPubDev = <String, bool>{};
    for (final package in published) {
      final applying = await _applying(
        gate,
        allowances.pointsOf(package.name),
        package.name,
        onPubDev,
        hosted: standIn ?? 'pub.dev',
      );
      if (applying == null) {
        passed = false;
        continue;
      }
      final folder = packageFolder(gate, copy, package);
      final run = await gate.shell.capture('dart', [
        'run',
        'pana',
        '--json',
        '--no-dartdoc',
        // pana tells pub which hosted repository to take packages from, and
        // that is pub.dev unless it is named here.
        if (standIn != null) ...['--hosted-url', standIn],
        folder.path,
      ], directory: gate.root);
      if (run.exitCode != 0) {
        gate.say(
          'gate: pana: pana itself failed on ${package.name}, exit '
          '${run.exitCode}.',
        );
        echoRun(gate, run);
        passed = false;
        continue;
      }
      final report = _read(run.stdout, package.name);
      if (report.problem != null) {
        gate.say('gate: pana: ${package.name}: ${report.problem}');
        echoRun(gate, run);
        passed = false;
        continue;
      }
      gate.say(
        'gate: pana: ${package.name}: ${report.granted}/${report.max} points, '
        'scored without dartdoc: pub.dev also scores how much of the API is '
        'documented, which the docs stage holds instead.',
      );
      final judged = judge(
        report.lost,
        applying,
        (lost, allowance) =>
            allowance.section == lost.section && allowance.point == lost.point,
      );
      for (final (lost, allowance) in judged.allowed) {
        gate.say(
          'gate: pana: ${package.name}: ${lost.point} scores '
          '${lost.granted}/${lost.max} points, allowed by name, with its '
          'reason, in $gateFile: ${allowance.reason}',
        );
      }
      for (final lost in judged.unallowed) {
        gate.say(
          'gate: pana: ${package.name} lost points nothing allows: '
          '${lost.title}: ${lost.point}, ${lost.granted}/${lost.max}.',
        );
        for (final line in lost.message.split('\n')) {
          gate.say('  $line');
        }
      }
      if (judged.unallowed.isNotEmpty) {
        gate.say(
          'gate: pana: ${package.name}: name each lost point under pana in '
          '$gateFile, with why the package cannot earn it yet.',
        );
      }
      for (final stale in judged.stale) {
        gate.say(
          'gate: pana: ${package.name}: the allowance for ${stale.point} in '
          '${stale.section} is stale: pana gives that point now; take the '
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

/// The [allowances] of the package [name] that apply now, or null after
/// saying that pub.dev could not be asked what one of them depends on.
///
/// [onPubDev] holds each answer of this run, so that pub.dev is asked once
/// for each package however many allowances name it. [hosted] is what the
/// lines call the hosted repository that was asked.
Future<List<PointAllowance>?> _applying(
  Gate gate,
  List<PointAllowance> allowances,
  String name,
  Map<String, bool> onPubDev, {
  required String hosted,
}) async {
  final applying = <PointAllowance>[];
  for (final allowance in allowances) {
    final depends = allowance.unpublished;
    if (depends == null) {
      applying.add(allowance);
      continue;
    }
    final version = gate.packages
        .where((package) => package.name == depends)
        .map((package) => package.version)
        .firstOrNull;
    if (version == null) {
      gate.say(
        'gate: pana: $name: the allowance for ${allowance.point} depends on '
        '$depends being unpublished, and the manifest of $depends gives no '
        'version to ask pub.dev for.',
      );
      return null;
    }
    if (!onPubDev.containsKey(depends)) {
      try {
        onPubDev[depends] = await hostedHolds(
          depends,
          version,
          environment: gate.environment,
        );
      } on HostUnanswered catch (unanswered) {
        gate.say(
          'gate: pana: $name: whether $depends $version is on $hosted is not '
          'known, and the allowance for ${allowance.point} depends on it: '
          '$unanswered.',
        );
        return null;
      }
    }
    if (onPubDev[depends]!) {
      gate.say(
        'gate: pana: $name: $depends $version is on $hosted, so the '
        'allowance for ${allowance.point} applies no longer.',
      );
    } else {
      applying.add(allowance);
    }
  }
  return applying;
}

/// What pana's [json] report says about [packageName].
_Report _read(String json, String packageName) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    return _Report.unreadable('pana printed no report to read');
  }
  if (decoded is! Map) {
    return _Report.unreadable('pana printed no report to read');
  }
  final scored = decoded.cast<Object?, Object?>();
  if ('${scored['packageName']}' != packageName) {
    return _Report.unreadable(
      'the report scores ${scored['packageName']}, not $packageName',
    );
  }
  final graded = scored['report'];
  if (graded is! Map) {
    return _Report.unreadable('the report holds no graded report');
  }
  final sections = graded.cast<Object?, Object?>()['sections'];
  if (sections is! List) {
    return _Report.unreadable('the report holds no sections');
  }
  var granted = 0;
  var max = 0;
  final lost = <_LostPoint>[];
  for (final section in sections) {
    if (section is! Map) {
      return _Report.unreadable('the report holds a section that is none');
    }
    final words = section.cast<Object?, Object?>();
    final title = '${words['title']}';
    final points = words['grantedPoints'];
    final ceiling = words['maxPoints'];
    final summary = words['summary'];
    if (points is! int || ceiling is! int || summary is! String) {
      return _Report.unreadable(
        'the section $title holds no points or no summary',
      );
    }
    granted += points;
    max += ceiling;
    var named = 0;
    final lines = summary.split('\n');
    for (var line = 0; line < lines.length; line++) {
      final found = _point.firstMatch(lines[line]);
      if (found == null) continue;
      final won = int.parse(found.group(2)!);
      final whole = int.parse(found.group(3)!);
      if (won >= whole) continue;
      named += whole - won;
      var end = line + 1;
      while (end < lines.length && !lines[end].startsWith('### ')) {
        end++;
      }
      lost.add(
        _LostPoint(
          '${words['id']}',
          title,
          found.group(4)!,
          won,
          whole,
          lines.sublist(line + 1, end).join('\n').trim(),
        ),
      );
    }
    // A heading pana words otherwise is one the gate cannot read, and its
    // lost points would pass unnamed; the section's own numbers catch that.
    if (named != ceiling - points) {
      return _Report.unreadable(
        'the section $title loses ${ceiling - points} points and its '
        'summary names $named of them lost: pana words its points in a way '
        'the gate does not read, so it cannot tell which points those are.',
      );
    }
  }
  return _Report.scores(granted, max, lost);
}
