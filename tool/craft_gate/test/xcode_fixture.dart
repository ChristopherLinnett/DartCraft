import 'package:craft_gate/craft_gate.dart';

/// A local package of an app's Xcode project, as Flutter writes one: a folder
/// reference, by default at the place the project must hold it.
final class LinkedPackage {
  /// A reference named [name], at [path] (the place [linkedPackages] gives it
  /// by default) inside [group], a group of that path in the project's main
  /// group (the main group itself when it is empty). It is of the file type
  /// [type], and a build phase takes it in as a file when [inPhase] is true.
  /// The project has it under [id], which two references of one name do not
  /// share.
  LinkedPackage(
    this.name, {
    String? path,
    String? id,
    this.group = '',
    this.type = 'wrapper',
    this.inPhase = false,
  }) : path = path ?? '$linkedPackages/$name',
       id = id ?? 'L_$name';

  /// The folder's name.
  final String name;

  /// The id the project has it under.
  final String id;

  /// The reference's own path.
  final String path;

  /// The path of the group the reference is in.
  final String group;

  /// The reference's file type.
  final String type;

  /// Whether a build phase takes it in as a file.
  final bool inPhase;
}

/// The JSON `plutil` writes of the Xcode project Flutter's template makes for
/// an app: the `Runner` target building `AppDelegate.swift`, and, when
/// [tests] or [testTarget] says so, the `RunnerTests` target building those
/// files from its group. A file of [unbuilt] stands in that group and is built
/// by no target, and one of [builtByApp] by the `Runner` target alone. Each
/// name of [listedTwice] is a file the group and the build phase list a second
/// time under the id it already has, and each of [listedInRunner] one the
/// `Runner` group lists too, which is what two declarations of one id leave
/// once Xcode has read them as one object. Each of [packages] is a reference
/// placed as it says.
Map<String, Object?> xcodeProject({
  List<String> tests = const [],
  bool testTarget = false,
  List<String> unbuilt = const [],
  List<String> builtByApp = const [],
  List<String> listedTwice = const [],
  List<String> listedInRunner = const [],
  List<LinkedPackage> packages = const [],
}) {
  final objects = <String, Object?>{};
  Map<String, Object?> fileReference(
    String path, {
    String type = 'sourcecode.swift',
  }) => {
    'isa': 'PBXFileReference',
    'lastKnownFileType': type,
    'path': path,
    'sourceTree': '<group>',
  };
  final testFiles = [...tests, ...unbuilt, ...builtByApp];
  for (final file in testFiles) {
    objects['F_$file'] = fileReference(file);
  }
  for (final file in [...tests, ...builtByApp]) {
    objects['B_$file'] = {'isa': 'PBXBuildFile', 'fileRef': 'F_$file'};
  }
  objects['F_AppDelegate.swift'] = fileReference('AppDelegate.swift');
  objects['B_AppDelegate.swift'] = {
    'isa': 'PBXBuildFile',
    'fileRef': 'F_AppDelegate.swift',
  };
  final mainChildren = <String>['G_Runner'];
  objects['G_Runner'] = {
    'isa': 'PBXGroup',
    'path': 'Runner',
    'sourceTree': '<group>',
    'children': [
      'F_AppDelegate.swift',
      for (final file in listedInRunner) 'F_$file',
    ],
  };
  if (testFiles.isNotEmpty || testTarget) {
    mainChildren.add('G_RunnerTests');
    objects['G_RunnerTests'] = {
      'isa': 'PBXGroup',
      'path': 'RunnerTests',
      'sourceTree': '<group>',
      'children': [
        for (final file in testFiles) 'F_$file',
        for (final file in listedTwice) 'F_$file',
      ],
    };
  }
  final phaseFiles = <String>[];
  for (final package in packages) {
    final id = package.id;
    objects[id] = fileReference(package.path, type: package.type);
    if (package.group.isEmpty) {
      mainChildren.add(id);
    } else {
      objects['G_${package.group}'] = {
        'isa': 'PBXGroup',
        'path': package.group,
        'sourceTree': '<group>',
        'children': [id],
      };
      mainChildren.add('G_${package.group}');
    }
    if (package.inPhase) {
      objects['B_$id'] = {'isa': 'PBXBuildFile', 'fileRef': id};
      phaseFiles.add('B_$id');
    }
  }
  objects['MAIN'] = {
    'isa': 'PBXGroup',
    'sourceTree': '<group>',
    'children': mainChildren,
  };
  objects['P_App'] = {
    'isa': 'PBXSourcesBuildPhase',
    'files': ['B_AppDelegate.swift', for (final file in builtByApp) 'B_$file'],
  };
  objects['P_Frameworks'] = {
    'isa': 'PBXFrameworksBuildPhase',
    'files': phaseFiles,
  };
  objects['T_Runner'] = {
    'isa': 'PBXNativeTarget',
    'name': 'Runner',
    'productType': 'com.apple.product-type.application',
    'buildPhases': ['P_App', 'P_Frameworks'],
  };
  final targets = ['T_Runner'];
  if (tests.isNotEmpty || testTarget) {
    objects['P_Tests'] = {
      'isa': 'PBXSourcesBuildPhase',
      'files': [
        for (final file in tests) 'B_$file',
        for (final file in listedTwice) 'B_$file',
      ],
    };
    objects['T_Tests'] = {
      'isa': 'PBXNativeTarget',
      'name': 'RunnerTests',
      'productType': 'com.apple.product-type.bundle.unit-test',
      'buildPhases': ['P_Tests'],
    };
    targets.add('T_Tests');
  }
  objects['ROOT'] = {
    'isa': 'PBXProject',
    'mainGroup': 'MAIN',
    'targets': targets,
  };
  return {
    'archiveVersion': '1',
    'classes': <String, Object?>{},
    'objectVersion': '54',
    'objects': objects,
    'rootObject': 'ROOT',
  };
}
