/// What the `ios` stage holds of each app's Xcode project, beyond what building
/// and running it shows: that a plugin's example reaches the plugin's sibling
/// Swift packages, and that every test file and suite written was built and
/// run.
///
/// Xcode takes a project file's object ids as unique and says nothing when a
/// merge leaves one twice: one declaration wins and the file the other stood
/// for drops out of its target, so a build and a test run pass with fewer
/// tests. And Flutter writes a plugin's own package into its example's project
/// where the plugin's manifest cannot see the folders beside it, so each of
/// those needs a reference of its own. Both are read from the project by
/// `plutil` (see `xcode_project.dart`), the manifest by `swift package
/// dump-package`, and the tests by the Swift language server and
/// `xcresulttool` (`swift_tests.dart`).
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'gate.dart';
import 'packages.dart';
import 'shell.dart';
import 'swift_tests.dart';
import 'xcode_project.dart';

/// Where Flutter links each plugin of an app for its build, from the folder of
/// the app's Xcode project: the places a plugin's sibling packages have in the
/// build, and so the places the project must hold a reference to each at.
const linkedPackages = 'Flutter/ephemeral/Packages/.packages';

/// The Xcode project of the app [app], where Flutter's template puts it.
File projectFileOf(Package app) => File(
  p.join(app.directory.path, 'ios', 'Runner.xcodeproj', 'project.pbxproj'),
);

/// What SwiftPM reads of the manifest of the package in [folder], decoded, or
/// null when it reads none. SwiftPM keeps its state of the read in [scratch],
/// and the manifest sees the folder of built parents through [environment].
/// Says what SwiftPM said where it failed.
Future<Map<String, Object?>?> dumpedManifest(
  Gate gate,
  String folder,
  Directory scratch,
  Map<String, String> environment,
) async {
  final RunResult read;
  try {
    read = await gate.shell.capture(
      'swift',
      [
        'package',
        '--package-path',
        folder,
        '--scratch-path',
        p.join(scratch.path, 'manifest'),
        'dump-package',
      ],
      directory: gate.root,
      environment: environment,
    );
  } on ProcessException {
    return null;
  }
  if (read.exitCode != 0) {
    echoRun(gate, read);
    return null;
  }
  try {
    if (jsonDecode(read.stdout) case final Map<String, Object?> dumped) {
      return dumped;
    }
  } on FormatException {
    // No JSON: SwiftPM has answered nothing that says what the manifest holds.
  }
  return null;
}

/// Takes [scratch], a folder of an app's build folder that a check works in,
/// out, and the folder that holds the scratch of each package once it is
/// empty. A build folder is ignored, so what cannot be removed is left for the
/// next run, which starts by removing it.
void removeScratch(Directory scratch) {
  try {
    if (scratch.existsSync()) scratch.deleteSync(recursive: true);
    final resting = scratch.parent;
    if (resting.existsSync() && resting.listSync().isEmpty) {
      resting.deleteSync();
    }
  } on FileSystemException {
    // Nothing reads what is left: the next run removes it before it builds.
  }
}

/// The plugin of the repository that Flutter takes [app] for the example of,
/// and so writes into its project, or null for an app that is none: the app's
/// folder has a name that ends in `example`, the folder above it is a plugin
/// for iOS that has an `example` folder, and the app takes that plugin.
Package? pluginExampleOf(Gate gate, Package app) {
  final above = app.directory.parent.path;
  if (!app.directory.path.endsWith('example') ||
      !Directory(p.join(above, 'example')).existsSync()) {
    return null;
  }
  for (final package in gate.packages) {
    if (package.pluginPlatforms.contains('ios') &&
        p.equals(package.directory.path, above) &&
        app.directDependencies.containsKey(package.name)) {
      return package;
    }
  }
  return null;
}

/// The folders the manifest [dumped] names at a path beside the folder of its
/// own package [folder], each by its name: the siblings Flutter links beside
/// the plugin, which the manifest reaches as `../<name>`. Null where [dumped]
/// lists no dependencies, which a manifest SwiftPM read always does.
List<String>? siblingPackages(Map<String, Object?> dumped, String folder) {
  final dependencies = dumped['dependencies'];
  if (dependencies is! List<Object?>) return null;
  final beside = _canonical(p.dirname(folder));
  return [
    for (final dependency in dependencies)
      if (dependency case {'fileSystem': final List<Object?> local})
        for (final package in local)
          if (package case {'path': final String path})
            if (_canonical(p.dirname(path)) == beside) p.basename(path),
  ];
}

String _canonical(String folder) {
  try {
    return Directory(folder).resolveSymbolicLinksSync();
  } on FileSystemException {
    return p.normalize(folder);
  }
}

/// Holds what the project of each of [apps] must hold, and says what it does
/// not, naming the app. [environment] is what every command of a native stage
/// is handed, which the manifests read the built parent through.
///
/// - Each sibling package of a plugin's manifest that the app, as the plugin's
///   example, builds must have a folder reference its groups place at
///   [linkedPackages]`/<name>`, in no build phase.
/// - No object id may stand twice in the project's lists, which is what two
///   declarations of one id leave.
/// - No Swift file under a test target's folder may hold tests and be built by
///   no test target.
Future<bool> projectsHeld(
  Gate gate,
  Map<String, String> environment,
  List<Package> apps,
) async {
  var held = true;
  for (final app in apps) {
    held = await _projectHeld(gate, environment, app) && held;
  }
  return held;
}

/// The path of [file] from the repository's root, in the form the gate names
/// files in.
String _named(Gate gate, FileSystemEntity file) =>
    p.relative(file.path, from: gate.root.path);

Future<bool> _projectHeld(
  Gate gate,
  Map<String, String> environment,
  Package app,
) async {
  final file = projectFileOf(app);
  final project = await XcodeProject.read(gate.shell, file);
  if (project == null) {
    gate.say(
      'gate: ios: ${app.name}: plutil cannot read ${_named(gate, file)}, so '
      'which files its targets build and which packages it references are '
      'not known',
    );
    return false;
  }
  var held = true;
  if (pluginExampleOf(gate, app) case final plugin?) {
    held = await _siblingsHeld(gate, environment, app, plugin, project);
  }
  return await _testFilesHeld(gate, app, project) && held;
}

Future<bool> _siblingsHeld(
  Gate gate,
  Map<String, String> environment,
  Package app,
  Package plugin,
  XcodeProject project,
) async {
  final folder = p.join(plugin.directory.path, 'ios', plugin.name);
  final scratch = Directory(
    p.join(app.directory.path, 'build', 'ios', 'siblings', plugin.name),
  );
  final List<String>? siblings;
  try {
    if (scratch.existsSync()) scratch.deleteSync(recursive: true);
    scratch.createSync(recursive: true);
    final dumped = await dumpedManifest(
      gate,
      folder,
      Directory(scratch.resolveSymbolicLinksSync()),
      environment,
    );
    siblings = dumped == null ? null : siblingPackages(dumped, folder);
  } on FileSystemException catch (error) {
    gate.say(
      'gate: ios: ${app.name}: the scratch to read the manifest of '
      '${_named(gate, Directory(folder))} in could not be made: '
      '${error.message}',
    );
    return false;
  } finally {
    removeScratch(scratch);
  }
  if (siblings == null) {
    gate.say(
      'gate: ios: ${app.name}: SwiftPM could not read the manifest of '
      '${_named(gate, Directory(folder))}, so the packages beside it that '
      'the example must reference are not known: swift package dump-package '
      'names why',
    );
    return false;
  }
  var held = true;
  for (final sibling in siblings) {
    final fault = _referenceFault(project, sibling);
    if (fault != null) {
      gate.say(
        'gate: ios: ${app.name}: ${_named(gate, project.file)} $fault for '
        '$sibling, a package the manifest of ${plugin.name} names beside its '
        'own folder: Flutter writes the plugin\'s own package into the '
        'example\'s project at ../../ios/${plugin.name}, so read from there '
        '../$sibling is a folder that does not exist, and Xcode needs the '
        'folder at $linkedPackages/$sibling as a local package of its own',
      );
      held = false;
    }
  }
  return held;
}

/// What is wrong with how [project] references the sibling package [name], or
/// null when it is referenced as a local package.
String? _referenceFault(XcodeProject project, String name) {
  final place = '$linkedPackages/$name';
  final references = project.referencesAt(place);
  if (references.isEmpty) {
    final elsewhere = project.placesNamed(name);
    return 'has no reference that its groups place at $place'
        '${elsewhere.isEmpty ? '' : ' (it places references named $name at ${elsewhere.join(', ')})'}';
  }
  final folders = references.where(project.isFolderReference).toList();
  if (folders.isEmpty) {
    return 'holds a reference at $place that is no folder reference '
        '(a folder is a reference of the file type wrapper)';
  }
  if (references.any(project.inABuildPhase)) {
    return 'holds a folder reference at $place that a build phase takes in '
        'as a file';
  }
  return null;
}

/// The Swift files of the tree under the folder of [project], each by its
/// place from there.
Future<List<String>> _swiftFilesOf(Gate gate, XcodeProject project) async {
  final listing = await filesOf(gate.root, gate.shell);
  return [
    for (final file in filesOfKind(gate.root, listing, '.swift'))
      if (p.isWithin(project.folder.path, p.join(gate.root.path, file)))
        p.posix.joinAll(
          p.split(
            p.relative(p.join(gate.root.path, file), from: project.folder.path),
          ),
        ),
  ];
}

Future<bool> _testFilesHeld(
  Gate gate,
  Package app,
  XcodeProject project,
) async {
  final targets = project.targets;
  final swift = await _swiftFilesOf(gate, project);
  String file(String place) =>
      _named(gate, File(p.join(project.folder.path, place)));
  var held = true;
  // An id listed twice stood for two files: the one Xcode kept, and the one it
  // dropped, which no target builds. The dropped one is where the kept one is
  // or where the lists put it, and anywhere only where neither place has one.
  final unbuilt = [
    for (final place in swift)
      if (!targets.any((target) => target.builds(place))) place,
  ];
  project.repeatedIds.forEach((id, holders) {
    final kept = project.fileOf(id);
    final folders = {
      if (kept != null) p.posix.dirname(kept),
      for (final holder in holders) ?project.places[holder],
    };
    final beside = [
      for (final place in unbuilt)
        if (folders.contains(p.posix.dirname(place))) place,
    ];
    final dropped = beside.isEmpty ? unbuilt : beside;
    gate.say(
      'gate: ios: ${app.name}: ${_named(gate, project.file)} lists the id $id '
      'twice, as two declarations of one id leave it: Xcode keeps one, '
      '${kept == null ? project.nameOf(id) : file(kept)}, and drops the '
      'other, '
      '${dropped.isEmpty ? 'of which nothing is left to name' : 'so no target builds ${dropped.map(file).join(' or ')}'}'
      ': give each an id of its own',
    );
    held = false;
  });
  final tests = [
    for (final target in targets)
      if (target.holdsTests) target,
  ];
  final unheld = [
    for (final place in swift)
      if (tests.any(
            (target) =>
                target.folders.any((folder) => p.posix.isWithin(folder, place)),
          ) &&
          !tests.any((target) => target.builds(place)))
        place,
  ];
  if (unheld.isEmpty) return held;
  final (
    :files,
    :classes,
    :xctest,
    :nested,
    :classesIn,
    :problem,
  ) = await testsDeclaredIn(gate.shell, [
    for (final place in unheld) File(p.join(project.folder.path, place)),
  ], gate.root);
  if (files == null) {
    gate.say(
      'gate: ios: ${app.name}: no test target builds '
      '${unheld.map(file).join(', ')}, and whether any holds tests is not '
      'known: $problem',
    );
    return false;
  }
  for (final (at, declared) in files.indexed) {
    // The suites leave out the tests of a class inside a type or an extension,
    // which only the run comparison does without: a file holds tests where it
    // declares a suite or such a class.
    if (declared.isEmpty && nested![at].isEmpty) continue;
    gate.say(
      'gate: ios: ${app.name}: ${file(unheld[at])} holds tests and is built by '
      'no test target of ${_named(gate, project.file)}, so no run of them is '
      'made: add it to the test target',
    );
    held = false;
  }
  return held;
}

/// Whether every suite of the files that the test targets of [app] build ran:
/// of the tests a file declares in a suite, and of each it declares in none,
/// the run must report one that ran. [results] reads what `xcresulttool`
/// reports of the run's tests. Says which suite did not, with the file that
/// declares it. And the same list is read the other way round: the bundle of
/// the run may list no test these files did not declare, or what ran there is
/// another tree's build — that is said too, with the test's name and the
/// app's.
///
/// An XCTest class a file declares inside a type or an extension is refused
/// by name instead, the tests that class itself holds (by where the language
/// server places them, never by a name) with it: a run names it by its
/// runtime name, which no reading of the file gives, so none of its tests
/// could be held to the run. And each result of the run whose suite is such a
/// runtime name is refused under its own demangled name, module included,
/// whether or not a file declares tests of it (a subclass that inherits all
/// its tests declares none).
///
/// A suite is asked after in each file that declares tests of it, so one that
/// two files share, or two that share a name, are each held: what ran of the
/// one says nothing of the other.
Future<bool> suitesRan(
  Gate gate,
  Package app,
  Future<Object?> Function() results,
) async {
  final project = await XcodeProject.read(gate.shell, projectFileOf(app));
  if (project == null) {
    gate.say(
      'gate: ios: ${app.name}: plutil cannot read '
      '${_named(gate, projectFileOf(app))}, so the suites its test targets '
      'build are not known',
    );
    return false;
  }
  final targets = project.targets.where((target) => target.holdsTests);
  final places = {
    for (final target in targets)
      for (final source in target.sources)
        if (p.posix.extension(source) == '.swift') source,
    for (final place in await _swiftFilesOf(gate, project))
      if (targets.any((target) => target.builds(place))) place,
  }.toList();
  if (places.isEmpty) return true;
  final built = [
    for (final place in places) File(p.join(project.folder.path, place)),
  ];
  final (:files, :classes, :xctest, :nested, :classesIn, :problem) =
      await testsDeclaredIn(gate.shell, built, gate.root);
  if (files == null) {
    gate.say(
      'gate: ios: ${app.name}: the suites its test targets build are not '
      'known: $problem',
    );
    return false;
  }
  final read = await results();
  final ran = testsThatRan(read);
  if (ran == null) {
    gate.say(
      'gate: ios: ${app.name}: its result bundle holds no list of tests '
      'xcresulttool can read, so which suites ran is not known',
    );
    return false;
  }
  final declared = {
    for (final suites in files)
      for (final suite in suites) ...suite.tests,
  };
  final refused = nested!;
  var held = true;
  for (final (at, suites) in files.indexed) {
    for (final nesting in refused[at]) {
      gate.say(
        'gate: ios: ${app.name}: the XCTest class $nesting, declared in '
        '${_named(gate, built[at])}, stands inside a type or an extension, '
        'which a run names by its runtime name, so no test of it can be '
        'matched to what the run reports: declare it at file scope',
      );
      held = false;
    }
    for (final (:name, :tests) in suites) {
      if (tests.any(ran.contains)) continue;
      gate.say(
        'gate: ios: ${app.name}: the '
        '${tests.contains(name) ? 'test' : 'suite'} $name, declared in '
        '${_named(gate, built[at])} and built by a test target, did not run: '
        'the run reports no test of it that ran',
      );
      held = false;
    }
  }
  final unmatched = [
    for (final id in testsListed(read)!.difference(declared))
      if (!_inherits(id, classes!, xctest!)) id,
  ];
  // A run names a class inside a type or an extension by its runtime name,
  // whatever declares it and whatever its module, so a result whose suite
  // Apple's demangler reads as a Swift name is itself a refusal, under the
  // name the demangler gives it. The demangler is asked for that wording only:
  // no result is ever left unsaid.
  final runtimeNamed = await demangledNames(gate.shell, gate.root, {
    for (final id in unmatched) _suiteOf(id),
  });
  // The module of a result is the name of the test target that builds the
  // file, so a result is tied to a file only by that module and the class's
  // whole path together, and only where exactly one file has both; the file
  // is added to the line and nothing is ever matched by less.
  final declaredBy = <String, Set<String>>{};
  for (final (at, inFile) in classesIn!.indexed) {
    for (final target in targets.where((each) => each.builds(places[at]))) {
      for (final path in inFile) {
        declaredBy
            .putIfAbsent(
              '${target.name}.${path.replaceAll('/', '.')}',
              () => {},
            )
            .add(_named(gate, built[at]));
      }
    }
  }
  final refusedInRun = <String>{};
  for (final id in unmatched) {
    final named = runtimeNamed[_suiteOf(id)];
    if (named != null) {
      if (refusedInRun.add(named)) {
        final files = declaredBy[named] ?? const <String>{};
        gate.say(
          'gate: ios: ${app.name}: the run names $named by its runtime name: '
          'an XCTest class nested in a type or an extension'
          '${files.length == 1 ? ', declared in ${files.single}' : ''}, which '
          'the gate refuses; declare it at file scope',
        );
        held = false;
      }
      continue;
    }
    gate.say(
      'gate: ios: ${app.name}: the test $id, listed by the result bundle '
      'of the run, is declared in no Swift file its test targets build: what '
      'ran there is another build, and its passing says nothing of this tree',
    );
    held = false;
  }
  return held;
}

/// The suite of the listed test [id]: all of it before its last slash.
String _suiteOf(String id) {
  final at = id.lastIndexOf('/');
  return at < 0 ? id : id.substring(0, at);
}

/// Whether the listed test [id] is one a declared class inherits rather than
/// declares: a run of XCTest lists each class by the tests it runs under it,
/// its own and those taken from its superclasses alike, while the language
/// server reads syntax alone and names no test at all of a class of none of
/// its own. The one is held to the other when both halves of the pair stand
/// as these files declare them — the class of `C/t()` is a class these files
/// name, and `t()` is a test these files declare of a class, XCTest style —
/// for that is the shape inheritance leaves and nothing else: no name
/// outside it is passed, and Swift Testing knows no inheritance, its suites
/// being each declared or none. What these files cannot show is descent: an
/// other build's XCTest that borrows a real class's name and a real test's
/// name alike reads as this tree's own, the one shape this check cannot see
/// through.
bool _inherits(String id, Set<String> classes, Set<String> xctest) {
  final at = id.lastIndexOf('/');
  if (at < 0) return false;
  final (suite, test) = (id.substring(0, at), id.substring(at + 1));
  return classes.contains(suite) &&
      xctest.any((each) => each.endsWith('/$test'));
}
