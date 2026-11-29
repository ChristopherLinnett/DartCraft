// The Xcode project as `plutil` reads it: what an app's targets build, where
// its groups place each reference, and which id a list holds twice. The tool
// is a Mac's, so the tests that run it are skipped elsewhere, by name.

import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'test_tree.dart';
import 'xcode_fixture.dart';

/// A project file in the form Xcode writes, with the three files `Kept.swift`
/// (built by the test target), `Unbuilt.swift` (listed in its group, built by
/// no target), and the local package `dart_craft`, and where [children] says,
/// the group's list of ids. `PLACE` is replaced by the package's own path.
String _project({
  String children = '',
  String package = 'Flutter/x/dart_craft',
}) =>
    '''
// !\$*UTF8*\$!
{
	archiveVersion = 1;
	classes = {
	};
	objectVersion = 54;
	objects = {
		B1 /* Kept.swift in Sources */ = {isa = PBXBuildFile; fileRef = F1 /* Kept.swift */; };
		F1 /* Kept.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Kept.swift; sourceTree = "<group>"; };
		F2 /* Unbuilt.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Unbuilt.swift; sourceTree = "<group>"; };
		F3 /* dart_craft */ = {isa = PBXFileReference; lastKnownFileType = wrapper; name = dart_craft; path = $package; sourceTree = "<group>"; };
		G1 = {
			isa = PBXGroup;
			children = (
				G2 /* RunnerTests */,
				F3 /* dart_craft */,
			);
			sourceTree = "<group>";
		};
		G2 /* RunnerTests */ = {
			isa = PBXGroup;
			children = (
				F1 /* Kept.swift */,
				F2 /* Unbuilt.swift */,$children
			);
			path = RunnerTests;
			sourceTree = "<group>";
		};
		P1 /* Sources */ = {
			isa = PBXSourcesBuildPhase;
			files = (
				B1 /* Kept.swift in Sources */,
			);
		};
		T1 /* RunnerTests */ = {
			isa = PBXNativeTarget;
			buildPhases = (
				P1 /* Sources */,
			);
			name = RunnerTests;
			productType = "com.apple.product-type.bundle.unit-test";
		};
		R1 /* Project object */ = {
			isa = PBXProject;
			mainGroup = G1;
			targets = (
				T1 /* RunnerTests */,
			);
		};
	};
	rootObject = R1 /* Project object */;
}
''';

void main() {
  final onMac = Platform.isMacOS
      ? null
      : 'plutil, which reads a project file, is a Mac\'s';
  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('xcode-project-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  Future<XcodeProject?> read(String text) async {
    final file = File(
      p.join(scratch.path, 'ios', 'Runner.xcodeproj', 'project.pbxproj'),
    )..createSync(recursive: true);
    file.writeAsStringSync(text);
    return XcodeProject.read(SystemShell(), file);
  }

  group('read by plutil,', skip: onMac, () {
    test('a project holds the files its test target builds, the place its '
        'groups give each reference, and no id twice', () async {
      final project = (await read(_project()))!;
      expect(project.targets.single.holdsTests, isTrue);
      expect(project.targets.single.sources, {'RunnerTests/Kept.swift'});
      expect(project.targets.single.builds('RunnerTests/Kept.swift'), isTrue);
      expect(
        project.targets.single.builds('RunnerTests/Unbuilt.swift'),
        isFalse,
      );
      expect(project.referencesAt('RunnerTests/Unbuilt.swift'), ['F2']);
      expect(project.referencesAt('Flutter/x/dart_craft'), ['F3']);
      expect(project.isFolderReference('F3'), isTrue);
      expect(project.isFolderReference('F1'), isFalse);
      expect(project.placesNamed('dart_craft'), ['Flutter/x/dart_craft']);
      expect(project.repeatedIds, isEmpty);
    });

    test('an id a group lists twice is one object plutil keeps once, and the '
        'project names it with the file it stands for', () async {
      final project = (await read(
        _project(children: '\n\t\t\t\tF1 /* Other.swift */,'),
      ))!;
      expect(project.repeatedIds, {
        'F1': ['G2', 'G2'],
      });
      expect(project.fileOf('F1'), 'RunnerTests/Kept.swift');
      expect(project.fileOf('B1'), 'RunnerTests/Kept.swift');
      expect(project.fileOf('G2'), isNull);
    });

    test(
      'an id declared twice in the objects, which plutil reads as the '
      'last of them, leaves the file of the first with no object at all',
      () async {
        final text = _project().replaceFirst(
          '\t\tF2 /* Unbuilt.swift */ =',
          '\t\tF1 /* Other.swift */ = {isa = PBXFileReference; path = Other.swift; sourceTree = "<group>"; };\n'
              '\t\tF2 /* Unbuilt.swift */ =',
        );
        final project = (await read(text))!;
        expect(project.nameOf('F1'), 'Other.swift');
        // The lists alone tell that an id was declared twice.
        expect(project.repeatedIds, isEmpty);
      },
    );

    test('a reference is at the place its own path gives, and nowhere '
        'else', () async {
      final project = (await read(_project(package: 'dart_craft')))!;
      expect(project.referencesAt('dart_craft'), ['F3']);
      expect(project.referencesAt('Flutter/x/dart_craft'), isEmpty);
    });

    test(
      'a file that is no project, or none at all, is read as nothing',
      () async {
        expect(await read('this is no project'), isNull);
        expect(
          await XcodeProject.read(
            SystemShell(),
            File(p.join(scratch.path, 'none', 'project.pbxproj')),
          ),
          isNull,
        );
      },
    );

    test('the example of the effects plugin holds a folder reference for the '
        'core beside it, as Flutter writes it, and its test file in the '
        'test target', () async {
      final file = File(
        p.join(
          coreRepository().path,
          'packages/effects_dart/example/ios/Runner.xcodeproj/project.pbxproj',
        ),
      );
      final project = (await XcodeProject.read(SystemShell(), file))!;
      final references = project.referencesAt('$linkedPackages/dart_craft');
      expect(references, hasLength(1));
      expect(project.isFolderReference(references.single), isTrue);
      expect(project.inABuildPhase(references.single), isFalse);
      expect(project.repeatedIds, isEmpty);
      final tests = project.targets.singleWhere((target) => target.holdsTests);
      expect(
        tests.sources,
        contains('RunnerTests/EffectsDartPluginTests.swift'),
      );
    });
  });

  group('the manifest of the effects plugin, read by SwiftPM,', () {
    // A reading that found no sibling would hold nothing of an example.
    test('names the core among the packages beside it', () async {
      final folder = p.join(
        coreRepository().path,
        'packages',
        'effects_dart',
        'ios',
        'effects_dart',
      );
      final shell = SystemShell();
      final dumped = await dumpedManifest(
        Gate(
          root: coreRepository(),
          packages: const [],
          shell: shell,
          say: printOnFailure,
        ),
        folder,
        scratch,
        const {},
      );
      expect(siblingPackages(dumped!, folder), contains('dart_craft'));
    });
  }, skip: onMac ?? runWithoutParent());

  group('read from the JSON plutil writes,', () {
    test('a project that is no project is read as nothing', () {
      final file = File('/none/Runner.xcodeproj/project.pbxproj');
      expect(XcodeProject.fromJson(file, '[]'), isNull);
      expect(XcodeProject.fromJson(file, 'no json'), isNull);
      expect(
        XcodeProject.fromJson(file, '{"objects": {}, "rootObject": "R"}'),
        isNull,
      );
    });

    /// The project with a `PBXProject` and the objects [objects] gives.
    XcodeProject project(String objects, {String folder = '/app/ios'}) =>
        XcodeProject.fromJson(
          File('$folder/Runner.xcodeproj/project.pbxproj'),
          '{"rootObject": "R", "objects": {$objects}}',
        )!;

    test('an id in two lists is listed twice, whichever lists they are', () {
      for (final (one, two) in [
        ('"isa": "PBXGroup", "children"', '"isa": "PBXGroup", "children"'),
        (
          '"isa": "PBXSourcesBuildPhase", "files"',
          '"isa": "PBXResourcesBuildPhase", "files"',
        ),
        (
          '"isa": "PBXNativeTarget", "buildPhases"',
          '"isa": "PBXNativeTarget", "dependencies"',
        ),
        (
          '"isa": "XCConfigurationList", "buildConfigurations"',
          '"isa": "PBXGroup", "children"',
        ),
      ]) {
        expect(
          project(
            '"R": {"isa": "PBXProject", "targets": ["T"]}, '
            '"A": {$one: ["X", "Y"]}, "B": {$two: ["Z", "X"]}',
          ).repeatedIds,
          {
            'X': ['A', 'B'],
          },
          reason: '$one, $two',
        );
      }
    });

    test('an id named where it is no part, as a target names the folder it '
        'takes whole, is not listed twice', () {
      expect(
        project(
          '"R": {"isa": "PBXProject", "mainGroup": "M", "targets": ["T"]}, '
          '"M": {"isa": "PBXGroup", "sourceTree": "<group>", "children": ["S"]}, '
          '"S": {"isa": "PBXFileSystemSynchronizedRootGroup", "path": "S", "sourceTree": "<group>"}, '
          '"T": {"isa": "PBXNativeTarget", "fileSystemSynchronizedGroups": ["S"], '
          '"packageProductDependencies": ["D"]}, '
          '"U": {"isa": "PBXNativeTarget", "packageProductDependencies": ["D"]}',
        ).repeatedIds,
        isEmpty,
      );
    });

    test('a reference two groups lead to is at the one of the two places '
        'where the file is', () {
      for (final folder in ['One', 'Two']) {
        final ios = Directory(p.join(scratch.path, folder, 'ios'));
        File(p.join(ios.path, folder, 'A.swift')).createSync(recursive: true);
        expect(
          project(
            '"R": {"isa": "PBXProject", "mainGroup": "M", "targets": []}, '
            '"M": {"isa": "PBXGroup", "sourceTree": "<group>", "children": ["G", "H"]}, '
            '"G": {"isa": "PBXGroup", "path": "One", "sourceTree": "<group>", "children": ["F"]}, '
            '"H": {"isa": "PBXGroup", "path": "Two", "sourceTree": "<group>", "children": ["F"]}, '
            '"F": {"isa": "PBXFileReference", "path": "A.swift", "sourceTree": "<group>"}',
            folder: ios.path,
          ).fileOf('F'),
          '$folder/A.swift',
        );
      }
    });

    test('a target keeps its files where those it builds are and in the '
        'group of its own name, built from or not', () {
      final target = project(
        '"R": {"isa": "PBXProject", "mainGroup": "M", "targets": ["T"]}, '
        '"M": {"isa": "PBXGroup", "sourceTree": "<group>", "children": ["G", "H"]}, '
        '"G": {"isa": "PBXGroup", "path": "RunnerTests", "sourceTree": "<group>", "children": []}, '
        '"H": {"isa": "PBXGroup", "path": "More", "sourceTree": "<group>", "children": ["F"]}, '
        '"F": {"isa": "PBXFileReference", "path": "A.swift", "sourceTree": "<group>"}, '
        '"B": {"isa": "PBXBuildFile", "fileRef": "F"}, '
        '"P": {"isa": "PBXSourcesBuildPhase", "files": ["B"]}, '
        '"T": {"isa": "PBXNativeTarget", "name": "RunnerTests", "buildPhases": ["P"], '
        '"productType": "com.apple.product-type.bundle.ui-testing"}',
      ).targets.single;
      expect(target.holdsTests, isTrue);
      expect(target.sources, {'More/A.swift'});
      expect(target.folders, {'More', 'RunnerTests'});
    });

    test('a file left out of a synchronized folder is built by no target but '
        'the one that takes it out of it', () {
      final [tests, app] = project(
        '"R": {"isa": "PBXProject", "mainGroup": "M", "targets": ["T", "A"]}, '
        '"M": {"isa": "PBXGroup", "sourceTree": "<group>", "children": ["S"]}, '
        '"S": {"isa": "PBXFileSystemSynchronizedRootGroup", "path": "RunnerTests", '
        '"sourceTree": "<group>", "exceptions": ["X", "Y"]}, '
        '"X": {"isa": "PBXFileSystemSynchronizedBuildFileExceptionSet", '
        '"target": "T", "membershipExceptions": ["Out.swift"]}, '
        '"Y": {"isa": "PBXFileSystemSynchronizedBuildFileExceptionSet", '
        '"target": "A", "membershipExceptions": ["Out.swift", "In/Both.swift"]}, '
        '"T": {"isa": "PBXNativeTarget", "name": "RunnerTests", "fileSystemSynchronizedGroups": ["S"], '
        '"productType": "com.apple.product-type.bundle.unit-test"}, '
        '"A": {"isa": "PBXNativeTarget", "name": "Runner", '
        '"productType": "com.apple.product-type.application"}',
      ).targets;
      expect(tests.builds('RunnerTests/Out.swift'), isFalse);
      expect(tests.builds('RunnerTests/In/Both.swift'), isTrue);
      expect(app.builds('RunnerTests/Out.swift'), isTrue);
      expect(app.builds('RunnerTests/In/Both.swift'), isTrue);
      expect(app.builds('RunnerTests/Other.swift'), isFalse);
      expect(app.holdsTests, isFalse);
    });

    test('a synchronized folder is every file under it built by the target '
        'that takes it', () {
      final file = File('/app/ios/Runner.xcodeproj/project.pbxproj');
      final project = XcodeProject.fromJson(file, '''
{"rootObject": "R", "objects": {
  "R": {"isa": "PBXProject", "mainGroup": "M", "targets": ["T"]},
  "M": {"isa": "PBXGroup", "sourceTree": "<group>", "children": ["S"]},
  "S": {"isa": "PBXFileSystemSynchronizedRootGroup", "path": "RunnerTests", "sourceTree": "<group>"},
  "T": {"isa": "PBXNativeTarget", "name": "RunnerTests", "buildPhases": [], "fileSystemSynchronizedGroups": ["S"], "productType": "com.apple.product-type.bundle.unit-test"}
}}''')!;
      final target = project.targets.single;
      expect(target.builds('RunnerTests/Deep/Any.swift'), isTrue);
      expect(target.builds('Runner/Any.swift'), isFalse);
    });
  });

  test('the fixture the native stage tests read is a project too', () {
    final project = XcodeProject.fromJson(
      File('/app/ios/Runner.xcodeproj/project.pbxproj'),
      jsonEncode(xcodeProject(tests: ['A.swift'])),
    )!;
    expect(project.targets.map((target) => target.name), [
      'Runner',
      'RunnerTests',
    ]);
  });
}
