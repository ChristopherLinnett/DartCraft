// Puts the parent's Birthday Card template where the example's integration tests read it,
// `example/assets/templates/`, which git ignores, so the template is never committed and the
// package never publishes it.
//
//   dart run tool/birthday_card.dart
//
// The template is the parent's own: the built parent of the pin holds it, made by CraftBridge's
// `tools/birthday-card.sh` from its recipe with the official EffectCraft command line at the pin
// (`dart run craft_gate:parent build` makes it, and adds it to a parent built before it held one),
// and no copy of it, or of the recipe, is kept here. It is taken from the parent the repository
// pins at the moment it is run, never from a folder somebody names, so a move of the pin cannot
// leave an older parent's template behind it. A recipe that changes is a new parent,
// so the pinned parent's commit is written beside the template, and the integration tests refuse
// a template that names another.

import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;

import '../example/integration_test/card_files.dart';

/// Copies the Birthday Card the built parent of the pin of [repository] holds, as [environment]
/// names the folder of built parents, into the example of [package], with the file beside it that
/// names the parent it is put there for. Throws a [PinRefusal] where the pin cannot be
/// read, no parent of it is built, or the parent built before it held a template lacks one.
void putCard({
  required Directory repository,
  required Directory package,
  required Map<String, String> environment,
}) {
  final Parent pin = Parent.read(repository);
  final File template = pin.madePart(
    pin.built(environment),
    builtParentBirthdayCard,
  );
  final String folder = p.join(package.path, 'example', cardFolder);
  template.copySync(p.join(folder, cardTemplate));
  File(p.join(folder, cardStamp)).writeAsStringSync('${pin.shortCommit}\n');
}

void main(List<String> arguments) {
  if (arguments.isNotEmpty) {
    stderr.writeln('usage: dart run tool/birthday_card.dart');
    exitCode = 64;
    return;
  }
  final Directory package = Directory(
    p.dirname(p.dirname(Platform.script.toFilePath())),
  );
  final Directory? repository = pinRepositoryFrom(package);
  if (repository == null) {
    stderr.writeln(
      'tool/birthday_card.dart: ${package.path} lies in no repository with a '
      '$parentFile',
    );
    exitCode = 1;
    return;
  }
  try {
    putCard(
      repository: repository,
      package: package,
      environment: Platform.environment,
    );
  } on PinRefusal catch (refusal) {
    stderr.writeln('tool/birthday_card.dart: ${refusal.message}');
    exitCode = 1;
  }
}
