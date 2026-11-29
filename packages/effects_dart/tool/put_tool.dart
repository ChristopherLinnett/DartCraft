// What the commands that put a part of the parent where the integration tests read it have in
// common: the usage line, the package they run in, the repository whose pin they read, the words of
// a refusal, and the file that names the parent a part was put there for. `birthday_card.dart` and
// `conformance_corpus.dart` each hold only what they put there.

import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;

/// Puts a part of the parent the repository pins, as the environment names the folder of built
/// parents, into the example of the package, or throws a [PinRefusal].
typedef PutPart = void Function({
  required Directory repository,
  required Directory package,
  required Map<String, String> environment,
});

/// Runs [put] for the tool [name] (`tool/<name>.dart`) in the package its script is in, for the
/// repository that package lies in, and says a [PinRefusal] it throws, ending 1. A command line with
/// any argument is refused with the usage, ending 64: nothing here takes a folder, so no other
/// parent's part can be put there.
void runPutTool(String name, List<String> arguments, PutPart put) {
  if (arguments.isNotEmpty) {
    stderr.writeln('usage: dart run tool/$name.dart');
    exitCode = 64;
    return;
  }
  final Directory package = Directory(
    p.dirname(p.dirname(Platform.script.toFilePath())),
  );
  final Directory? repository = pinRepositoryFrom(package);
  if (repository == null) {
    stderr.writeln(
      'tool/$name.dart: ${package.path} lies in no repository with a $parentFile',
    );
    exitCode = 1;
    return;
  }
  try {
    put(
      repository: repository,
      package: package,
      environment: Platform.environment,
    );
  } on PinRefusal catch (refusal) {
    stderr.writeln('tool/$name.dart: ${refusal.message}');
    exitCode = 1;
  }
}

/// Writes the file [path], which names the parent of [pin] as the one a part was put there for: the
/// integration tests refuse a part whose file names another.
void writeStamp(Parent pin, String path) =>
    File(path).writeAsStringSync('${pin.shortCommit}\n');
