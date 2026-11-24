// Puts the parent's Birthday Card template where the example's integration tests read it,
// `example/assets/templates/`, which git ignores, so the template is never committed and the
// package never publishes it.
//
//   dart run tool/birthday_card.dart <folder>      <folder> holds `Birthday Card.ectemplate`
//
// The template is the parent's own: CraftBridge's `tools/birthday-card.sh <folder>` makes it from
// its recipe with the official EffectCraft command line at the pin, and no copy of it, or of the
// recipe, is kept here. A template made by another engine is another file, so the engine commit
// the package is generated for is written beside it, and the integration tests refuse a template
// that names another.

import 'dart:io';

import 'package:effects_dart/src/generated/facade_counts.dart';
import 'package:path/path.dart' as p;

import '../example/integration_test/card_files.dart';

void main(List<String> arguments) {
  if (arguments.length != 1) {
    stderr
      ..writeln('usage: dart run tool/birthday_card.dart <folder>')
      ..writeln(
        "<folder> holds '$cardTemplate': make it with CraftBridge's "
        'tools/birthday-card.sh <folder> first',
      );
    exitCode = 64;
    return;
  }
  final File template = File(p.join(arguments.single, cardTemplate));
  if (!template.existsSync()) {
    stderr.writeln(
      'tool/birthday_card.dart: no ${template.path}: make it with '
      "CraftBridge's tools/birthday-card.sh '${arguments.single}'",
    );
    exitCode = 1;
    return;
  }
  final String here = p.dirname(p.dirname(Platform.script.toFilePath()));
  final String folder = p.join(here, 'example', cardFolder);
  template.copySync(p.join(folder, cardTemplate));
  File(p.join(folder, cardStamp)).writeAsStringSync('${FacadeCounts.pin}\n');
}
