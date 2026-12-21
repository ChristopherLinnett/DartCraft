// A throwaway package that holds generated files beside the package's own hand-written sources, so a
// facade written from a small model is analyzed under the repository's rules and run.

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:craft_gate/craft_gate.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../../tool/generator/plan.dart';
import '../../tool/generator/scope.dart';

/// The package folder the tests run in: pub starts a package's tests there.
Directory get repositoryRoot => Directory.current;

/// The folder of the controllers, from the package's root.
const String controllersFolder = 'lib/src/controllers';

/// The workspace root, where the one pin and pub's one lock file sit: the
/// pin reaches every package of the repository from there.
Directory get workspaceRoot =>
    pinRepositoryFrom(Directory.current) ??
    (throw StateError('no parent.yaml above ${Directory.current.path}'));

/// The Dart SDK of the Flutter the tests run on: the analyzer cannot find it from the test runner, which
/// is not the Dart VM.
String get dartSdkPath =>
    p.join(Platform.environment['FLUTTER_ROOT']!, 'bin', 'cache', 'dart-sdk');

/// The scope of the repository the tests run in, as the generator reads it.
Future<GenerationScope> readRepositoryScope() =>
    readScope(repositoryRoot, sdkPath: dartSdkPath);

/// A package in a temporary folder: the hand-written sources the generated files import (linked, never
/// copied), the generated files, and a package configuration that resolves what the repository does.
final class Workbench {
  Workbench._(this.directory);

  /// Makes a package that holds [generated] as `lib/src/generated/`, and the hand-written sources
  /// the generated files import, or those [from] names and what they reach.
  ///
  /// A source reached under `lib/src/generated/` is not linked: the folder holds [generated] alone,
  /// and a write through a link would overwrite the repository's own generated file.
  static Workbench create(Map<String, String> generated, {List<String>? from}) {
    final Directory directory = Directory.systemTemp.createTempSync(
      'facade-workbench-',
    );
    final Workbench bench = Workbench._(directory);
    final String generatedFolder = p.join('lib', 'src', 'generated');
    for (final String source in sourceClosure(from ?? importedSources)) {
      if (p.isWithin(generatedFolder, source)) continue;
      final File target = File(p.join(directory.path, source))
        ..parent.createSync(recursive: true);
      Link(target.path)
          .createSync(p.join(repositoryRoot.absolute.path, source));
    }
    final String generatedHere = p.join(directory.path, generatedFolder);
    for (final MapEntry<String, String> file in generated.entries) {
      final String target = p.normalize(p.join(generatedHere, file.key));
      if (!p.isWithin(generatedHere, target)) {
        directory.deleteSync(recursive: true);
        throw ArgumentError.value(
          file.key,
          'generated',
          'leads out of the generated folder, where a linked source would be written through',
        );
      }
      File(target)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(file.value);
    }
    File(
      p.join(directory.path, 'analysis_options.yaml'),
    ).writeAsStringSync('include: package:craft_gate/analysis_options.yaml\n');
    _writePackageConfig(directory);
    return bench;
  }

  /// Its folder.
  final Directory directory;

  /// Removes it.
  void dispose() => directory.deleteSync(recursive: true);

  /// What `dart analyze --fatal-infos` says of it: the exit code and the text.
  Future<(int, String)> analyze() async {
    final ProcessResult result = await Process.run('dart', <String>[
      'analyze',
      '--fatal-infos',
    ], workingDirectory: directory.path);
    return (result.exitCode, '${result.stdout}${result.stderr}');
  }

  /// Runs [driver], a program that imports the package's files by their paths from its `test/`
  /// folder, and answers how the run ended, everything it said, and each line the program printed.
  ///
  /// The sources the generated files import are built on Flutter, so the program runs where
  /// `dart:ui` is, which the plain Dart VM is not: as the one test of a `flutter test`. That run is
  /// started in the repository, whose resolved packages are the ones the sources name, and answers
  /// in the test runner's own JSON protocol, where a line the program prints is an event of its
  /// own.
  Future<(int, String, List<String>)> run(String driver) async {
    final Directory tests = Directory(p.join(directory.path, 'test'))
      ..createSync();
    File(p.join(tests.path, _driverProgram)).writeAsStringSync(driver);
    final File test = File(p.join(tests.path, 'driver_test.dart'))
      ..writeAsStringSync(_driverTest);
    final ProcessResult result = await Process.run('flutter', <String>[
      'test',
      '--no-pub',
      '--reporter',
      'json',
      test.path,
    ], workingDirectory: repositoryRoot.path);
    final List<String> printed = <String>[];
    for (final String line in const LineSplitter().convert(
      '${result.stdout}',
    )) {
      final Object? event;
      try {
        event = jsonDecode(line);
      } on FormatException {
        // The tool may say something of its own between the runner's events.
        continue;
      }
      if (event case {'type': 'print', 'message': final String message}) {
        printed.add(message);
      }
    }
    return (result.exitCode, '${result.stdout}${result.stderr}', printed);
  }
}

/// The file a driver is written as, beside the test that runs it.
const String _driverProgram = 'driver.dart';

/// The test a driver runs as: the program's own `main`, and nothing else.
const String _driverTest =
    """
import 'package:flutter_test/flutter_test.dart';

import '$_driverProgram' as driver;

void main() => test('the driver runs', driver.main);
""";

/// The files the sources [from] import, export or hold as a part by a relative path, and those,
/// from the repository's root.
Set<String> sourceClosure(List<String> from) {
  final Set<String> seen = <String>{};
  final List<String> pending = <String>[...from];
  while (pending.isNotEmpty) {
    final String source = pending.removeLast();
    if (!seen.add(source)) continue;
    final CompilationUnit unit = parseString(
      content: File(p.join(repositoryRoot.path, source)).readAsStringSync(),
    ).unit;
    for (final Directive directive in unit.directives) {
      if (directive is! UriBasedDirective) continue;
      final String? uri = directive.uri.stringValue;
      if (uri == null || uri.contains(':')) continue;
      pending.add(p.normalize(p.join(p.dirname(source), uri)));
    }
  }
  return seen;
}

void _writePackageConfig(Directory directory) {
  final File real = File(
    p.join(workspaceRoot.path, '.dart_tool', 'package_config.json'),
  );
  final Map<String, Object?> config =
      jsonDecode(real.readAsStringSync()) as Map<String, Object?>;
  final List<Object?> packages = <Object?>[
    for (final Object? entry in config['packages']! as List<Object?>)
      if ((entry! as Map<String, Object?>)['name'] != 'effects_dart')
        <String, Object?>{
          ...(entry as Map<String, Object?>),
          'rootUri': real.parent.uri
              .resolve((entry['rootUri']! as String))
              .toString(),
        },
    <String, Object?>{
      'name': 'facade_workbench',
      'rootUri': '../',
      'packageUri': 'lib/',
      'languageVersion': '3.14',
    },
  ];
  File(p.join(directory.path, '.dart_tool', 'package_config.json'))
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(
      jsonEncode(<String, Object?>{...config, 'packages': packages}),
    );
}
