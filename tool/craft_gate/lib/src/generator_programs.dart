import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'gate.dart';
import 'generators.dart';
import 'parent.dart';
import 'pin_files.dart';
import 'shell.dart';

/// The generators every Craft Dart repository registers in its
/// `tool/gate.yaml` for what it takes from its parent and from Pigeon. Each is
/// a program the gate runs with the place to write into as its last argument,
/// and each answers its exit code: 0 when it wrote, [usageError] when its
/// command line is wrong, and 1 when it could not write.
///
/// `--name` is the name the registry gives the generator, which its files'
/// first line names; the `generated` stage holds the two to each other.
ArgParser _named() => ArgParser()
  ..addOption(
    'name',
    mandatory: true,
    help: "The generator's name in tool/gate.yaml.",
  );

/// Runs `dart run craft_gate:craftbridge_properties`: writes the one
/// `craftbridge.properties` into the folder it is handed, which a plugin keeps
/// at `android/generated`: it holds the plugin's `--modules` of the parent's
/// Kotlin libraries to the pinned version.
Future<int> runCraftbridgeProperties(
  List<String> arguments, {
  required Directory root,
  required void Function(String line) say,
}) async {
  final parser = _named()
    ..addOption(
      'modules',
      mandatory: true,
      help: 'The CraftBridge modules the plugin reaches, separated by commas.',
    );
  return _withOutput(parser, arguments, say, (results, file) {
    final text = craftbridgeProperties(
      Parent.read(root),
      generator: results.option('name')!,
      modules: results.option('modules')!.split(','),
    );
    final target = File(p.join(file, 'craftbridge.properties'));
    target.parent.createSync(recursive: true);
    target.writeAsStringSync(text);
  });
}

/// Runs `dart run craft_gate:swift_package`: writes a plugin's
/// `ios/<package>/Package.swift`.
Future<int> runSwiftPackage(
  List<String> arguments, {
  required Directory root,
  required void Function(String line) say,
}) async {
  final parser = _named()
    ..addOption('package', mandatory: true, help: "The package's name.")
    ..addOption(
      'modules',
      mandatory: true,
      help: 'The CraftBridge modules the plugin reaches, separated by commas.',
    )
    ..addOption(
      'core-plugin',
      help: 'The Craft core plugin the package is built on, if it is.',
    )
    ..addFlag(
      pigeonSwiftOption,
      negatable: false,
      help: "The package holds Pigeon's generated Swift.",
    );
  return _withOutput(parser, arguments, say, (results, file) {
    final text = swiftPackage(
      Parent.read(root),
      generator: results.option('name')!,
      package: results.option('package')!,
      modules: results.option('modules')!.split(','),
      pigeonSwift: results.flag(pigeonSwiftOption),
      corePlugin: results.option('core-plugin'),
    );
    File(file).writeAsStringSync(text);
  });
}

/// The languages Pigeon writes, by the word the command line names one by.
const pigeonLanguages = {'dart', 'kotlin', 'swift'};

/// Runs `dart run craft_gate:pigeon`: has Pigeon write the `--language` side
/// of the definition `--input` as the one file `--file` of the folder it is
/// handed, whose first line names the generator, as a generated file's must.
///
/// Pigeon writes to a file of its own choosing and starts it with its own
/// notice, which stays beneath the generator's: the gate wants its notice first,
/// and Pigeon has no way to put one there that names the generator.
Future<int> runPigeon(
  List<String> arguments, {
  required Directory root,
  required Shell shell,
  required void Function(String line) say,
}) async {
  final parser = _named()
    ..addOption(
      'language',
      mandatory: true,
      allowed: pigeonLanguages,
      help: 'The language to write.',
    )
    ..addOption(
      'input',
      mandatory: true,
      help: "The Pigeon definition, from the repository's root.",
    )
    ..addOption(
      'file',
      mandatory: true,
      help: 'The name of the file to write in the folder.',
    );
  final ArgResults results;
  try {
    results = parser.parse(arguments);
  } on FormatException catch (error) {
    return _usage(parser, error.message, say);
  }
  if (results.rest.length != 1) {
    return _usage(parser, 'name the place to write as the last argument', say);
  }
  final folder = Directory(results.rest.single);
  final scratch = await Directory.systemTemp.createTemp('craft-gate-pigeon-');
  try {
    final language = results.option('language')!;
    final written = p.join(scratch.path, results.option('file')!);
    final code = await shell.run('dart', [
      'run',
      'pigeon',
      '--input',
      results.option('input')!,
      '--${language}_out',
      written,
    ], directory: root);
    if (code != 0) {
      say('pigeon: Pigeon failed with exit code $code');
      return 1;
    }
    final file = File(written);
    // Pigeon's Dart is not written as `dart format` writes it, and the gate's `format` stage holds every Dart file
    // to that.
    if (language == 'dart' &&
        file.existsSync() &&
        await shell.run('dart', ['format', written], directory: root) != 0) {
      say('pigeon: dart format failed on the Dart Pigeon wrote');
      return 1;
    }
    if (!file.existsSync()) {
      say('pigeon: Pigeon wrote no ${results.option('file')}');
      return 1;
    }
    final target = File(p.join(folder.path, results.option('file')!));
    final header = generatedHeader(results.option('name')!, target.path);
    if (header == null) {
      say('pigeon: no comment form is known for ${results.option('file')}');
      return 1;
    }
    await target.parent.create(recursive: true);
    await target.writeAsString('$header\n${await file.readAsString()}');
    return 0;
  } finally {
    await scratch.delete(recursive: true);
  }
}

/// Parses [arguments] with [parser], which every generator program gives one
/// place to write as its last argument, and runs [write] with it.
int _withOutput(
  ArgParser parser,
  List<String> arguments,
  void Function(String line) say,
  void Function(ArgResults results, String file) write,
) {
  final ArgResults results;
  try {
    results = parser.parse(arguments);
  } on FormatException catch (error) {
    return _usage(parser, error.message, say);
  }
  if (results.rest.length != 1) {
    return _usage(parser, 'name the place to write as the last argument', say);
  }
  try {
    write(results, results.rest.single);
  } on PinRefusal catch (refusal) {
    // The pin's one reader has said what is wrong with it, naming the file.
    say('${results.option('name')}: ${refusal.message}');
    return 1;
  } on FormatException catch (error) {
    say('${results.option('name')}: ${error.message}');
    return 1;
  }
  return 0;
}

int _usage(ArgParser parser, String problem, void Function(String) say) {
  say(problem);
  say(parser.usage);
  return usageError;
}
