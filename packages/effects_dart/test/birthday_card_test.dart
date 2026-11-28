// What puts the parent's Birthday Card where the integration tests read it: it takes the template
// from the built parent of the pin and from nowhere else, and refuses a parent that holds none.

import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../example/integration_test/card_files.dart';
import '../tool/birthday_card.dart';

/// A pin of the commit [commit] in a repository of its own, with a folder of built parents beside
/// it and a package that has the example's template folder.
final class Scratch {
  Scratch(this.commit) {
    root = Directory.systemTemp.createTempSync('card-tool-');
    addTearDown(() => root.deleteSync(recursive: true));
    File(p.join(root.path, parentFile)).writeAsStringSync(
      'craftbridge:\n  repository: https://example.invalid/craftbridge\n'
      '  commit: $commit\n  version: 0.1.0\n',
    );
    Directory(p.join(package.path, 'example', cardFolder))
        .createSync(recursive: true);
  }

  final String commit;
  late final Directory root;

  Directory get package => Directory(p.join(root.path, 'package'));
  Directory get parents => Directory(p.join(root.path, 'parents'));
  Map<String, String> get environment => <String, String>{
    parentsVariable: parents.path,
  };

  /// Makes the built parent of the pin, with [template] as the Birthday Card when it is given.
  void built({String? template}) {
    final Directory folder = builtParentIn(parents.path, commit)
      ..createSync(recursive: true);
    if (template != null) {
      File(p.join(folder.path, builtParentBirthdayCard))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(template);
    }
  }

  String assetText(String name) =>
      File(p.join(package.path, 'example', cardFolder, name))
          .readAsStringSync();

  bool assetExists(String name) =>
      File(p.join(package.path, 'example', cardFolder, name)).existsSync();

  void put() =>
      putCard(repository: root, package: package, environment: environment);
}

String refusalOf(void Function() work) {
  try {
    work();
  } on PinRefusal catch (refusal) {
    return refusal.message;
  }
  fail('the work was not refused');
}

void main() {
  const String commit = 'b4d84897331f4d8628e674c1a1e644924f28862a';

  test('copies the template of the built parent of the pin, with the stamp of the parent '
      'it was made by', () {
    final Scratch scratch = Scratch(commit)
      ..built(template: 'the parent\'s card');
    scratch.put();
    expect(scratch.assetText(cardTemplate), 'the parent\'s card');
    expect(
      scratch.assetText(cardStamp).trim(),
      commit.substring(0, 12),
      reason: 'the stamp names the parent, so another parent\'s template is refused',
    );
  });

  test('takes the template of the parent the repository pins now, so a move of the pin cannot '
      'leave the one of an older parent', () {
    const String older = '52ff5519d7c6a1b2c3d4e5f60718293a4b5c6d7e';
    final Scratch scratch = Scratch(commit)
      ..built(template: 'the card at the pin');
    File(
        p.join(
          builtParentIn(scratch.parents.path, older).path,
          builtParentBirthdayCard,
        ),
      )
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('the card of an older parent');
    scratch.put();
    expect(scratch.assetText(cardTemplate), 'the card at the pin');
  });

  test('refuses a parent built before it held a template, naming it and the command that adds '
      'one, and writes nothing', () {
    final Scratch scratch = Scratch(commit)..built();
    expect(
      refusalOf(scratch.put),
      'the built parent in ${builtParentIn(scratch.parents.path, commit).path} holds no '
      'Birthday Card template ($builtParentBirthdayCard): it was built before the command made '
      'one, and the command adds it to a parent built before: $parentBuildCommand $commit',
    );
    expect(scratch.assetExists(cardTemplate), isFalse);
    expect(scratch.assetExists(cardStamp), isFalse);
  });

  test('refuses a pin no parent is built for, in the words every reader of the parent uses', () {
    final Scratch scratch = Scratch(commit);
    expect(
      refusalOf(scratch.put),
      Parent.read(
        scratch.root,
      ).notBuiltIn(builtParentIn(scratch.parents.path, commit).absolute.path),
    );
  });

  test('takes no folder: the tool answers a usage line to one', () async {
    final ProcessResult result = await Process.run('dart', <String>[
      'run',
      'tool/birthday_card.dart',
      'somewhere',
    ]);
    expect(result.exitCode, 64);
    expect(result.stderr, 'usage: dart run tool/birthday_card.dart\n');
  });
}
