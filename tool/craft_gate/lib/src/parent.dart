import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// The file at a Craft Dart repository's root that pins its CraftBridge
/// parent.
const parentFile = 'parent.yaml';

/// The one section [parentFile] holds.
const _craftbridge = 'craftbridge';

/// How a commit is written, in the words every refusal of one uses. Git
/// writes one spelling, so two pins of one commit always compare equal and
/// its first characters always name the same built parent.
const commitForm = '40 lower-case hexadecimal characters, as git writes it';

final RegExp _commitPattern = RegExp(r'^[0-9a-f]{40}$');

/// Whether [text] names a git commit: [commitForm].
bool isCommitText(String text) => _commitPattern.hasMatch(text);

/// The first twelve characters of [commit], a text [isCommitText] holds: what
/// tells it from every other commit in a line of the gate's, the name of the
/// folder its built parent is in, under the folder of built parents, and what
/// the version of that build ends in. A shorter name of a commit, as `HEAD` is,
/// is itself.
String shortCommitOf(String commit) =>
    commit.length > 12 ? commit.substring(0, 12) : commit;

/// The name a repository has by its [url]: what stands after the last slash,
/// one at the very end passed over, without `.git`. Null where that is nothing.
///
/// It is the name Swift Package Manager gives a package it takes by url, whose
/// products a manifest names by it, so what it says of a url is SwiftPM's rule
/// and no other: `swift package dump-package` prints it as the `identity`.
String? repositoryName(String url) {
  final whole = url.endsWith('/') ? url.substring(0, url.length - 1) : url;
  final last = whole.substring(whole.lastIndexOf('/') + 1);
  final name = last.endsWith('.git')
      ? last.substring(0, last.length - '.git'.length)
      : last;
  return name.isEmpty ? null : name;
}

/// The variable that names the folder of built parents: it holds one folder
/// for each commit, which the parent's own build fills and nothing changes
/// afterwards. There is no default, so a parent nobody chose is never read.
const parentsVariable = 'CRAFTBRIDGE_PARENTS';

/// The command that builds the parent of a commit into the folder of built
/// parents, as its own usage line and every refusal that sends someone to it
/// name it. Given nothing more, it builds the commit `parent.yaml` pins.
const parentBuildCommand = 'dart run craft_gate:parent build';

/// What to do about a [parentsVariable] that names no folder: the half of
/// [parentsNotSet] that says the fix, for a line that has already named the
/// variable as what is missing.
const parentsNotSetFix =
    'set it to the folder of built CraftBridge parents ($parentBuildCommand '
    'makes one there); an IDE sees it only when started from a shell that has it';

/// Why a run cannot find any built parent: [parentsVariable] names no folder.
/// The one wording of that refusal, for the gate and for every generated
/// build file that makes it.
const parentsNotSet = '$parentsVariable is not set: $parentsNotSetFix';

/// The folder of built parents [environment] names, or null when it names
/// none: [parentsVariable] unset, or set to nothing.
String? parentsFolder(Map<String, String> environment) {
  final folder = environment[parentsVariable]?.trim();
  return folder == null || folder.isEmpty ? null : folder;
}

/// The folder the built parent of [commit] is in, under the folder of built
/// parents [parents]: the one definition of where a built parent is. The
/// commit is the folder's name, so a parent of another commit is never found
/// there.
Directory builtParentIn(String parents, String commit) =>
    Directory(p.join(parents, shortCommitOf(commit)));

/// The Maven repository in a built parent, by its path from the folder
/// [builtParentIn] names: the parent's Kotlin libraries, as its own publish
/// task writes them.
///
/// With [builtParentSwiftPackage] and [builtParentModels] it is the one
/// definition of what a built parent holds and where. The command that builds
/// a parent writes each there, and whatever reads one is written from these
/// names, the two build files a plugin finds its parent through among them.
/// Each is a path with `/` between its parts.
const builtParentMaven = 'maven';

/// The parent's Swift package in a built parent, with the XCFramework its own
/// script builds: see [builtParentMaven].
const builtParentSwiftPackage = 'ios/sdk';

/// The folder of the parent's generated models in a built parent, each under
/// its own file name: see [builtParentMaven].
const builtParentModels = 'model';

/// The parent's Birthday Card in a built parent, the template its running
/// example opens: made by the parent's own `tools/birthday-card.sh` with the
/// engine's command line at the commit, so it is the recipe's and nothing
/// else's. See [builtParentMaven].
const builtParentBirthdayCard = 'template/Birthday Card.ectemplate';

/// The engine's own command line in a built parent, the program the parent's
/// `tools/oracle.sh` builds at the engine commit its API surface names: what
/// a plugin's recordings are made with. See [builtParentMaven].
const builtParentCommandLine = 'command-line/effectcraft-cli';

/// The parent's host command line that answers an engine call as its SDKs
/// answer it, a refusal in the kind and the sentence they give it, in a built
/// parent: the program the parent's `tools/answers.sh` builds, which runs with
/// `--answers` as the parent's `conformance/effects/README.md` sets out. What
/// a plugin's recordings take the SDKs' refusals from. See [builtParentMaven].
const builtParentAnswers = 'answers/craftbridge-effects-conformance';

/// The parent's conformance corpus in a built parent: the parent's own test
/// corpus, copied from the checkout the build works in byte for byte, with
/// the folder of its fixtures beside it: a copy of the parent's files, as
/// [builtParentCorpusRules] and [builtParentCorpusFigures] are, rather than a
/// thing its scripts build. See [builtParentMaven].
const builtParentCorpus = 'conformance/effects/corpus.toml';

/// The fixtures of [builtParentCorpus] in a built parent, the folder beside
/// it. See [builtParentMaven].
const builtParentCorpusFixtures = 'conformance/effects/fixtures';

/// What every runner of [builtParentCorpus] holds alike and the corpus itself
/// cannot say, in a built parent: copied as the corpus is. See
/// [builtParentMaven].
const builtParentCorpusRules = 'conformance/effects/runner-rules.toml';

/// The figures of the pinned engine that [builtParentCorpus] names in place of
/// their values, in a built parent: copied as the corpus is. See
/// [builtParentMaven].
const builtParentCorpusFigures =
    'conformance/effects/figures/generated/pin-figures.json';

/// What a built parent holds beyond its libraries and models, made from the
/// checkout the build works in: what the parent's own three scripts make, and
/// a copy of the conformance corpus, its fixtures beside it, and of the two
/// files its runners read. Each by its path in the built parent, with the
/// words a refusal calls it. A parent
/// built before one of them was added lacks it, and the command that builds a
/// parent adds it.
const builtParentMadeParts = [
  (part: builtParentBirthdayCard, what: 'Birthday Card template'),
  (part: builtParentCommandLine, what: "engine's command line"),
  (part: builtParentAnswers, what: "host command line of the SDKs' answers"),
  (part: builtParentCorpus, what: 'conformance corpus'),
  (part: builtParentCorpusRules, what: "file of the corpus's rules"),
  (part: builtParentCorpusFigures, what: "file of the corpus's figures"),
];

/// The words [part], one of [builtParentMadeParts], is called by.
String builtParentPartName(String part) =>
    builtParentMadeParts.firstWhere((made) => made.part == part).what;

/// The parts of [builtParentMadeParts] a plugin's recordings are made with:
/// the engine's command line, whose replies they hold, and the host command
/// line of the SDKs' answers, which gives each refusal its kind and sentence.
/// A move of the pin asks for each by name before it records anything.
const builtParentRecordingParts = [builtParentCommandLine, builtParentAnswers];

/// The version the libraries of the build of [commit] are published under,
/// in its built parent, where [version] is the parent's own at that commit.
/// It names the commit, so the build of one commit is never taken for
/// another's of the same version, nor for a release: a built parent holds
/// its libraries at this version whether the parent has a release or none.
String pinnedVersion(String version, String commit) =>
    '$version-pin.${shortCommitOf(commit)}';

/// The setting by which a run says it has no built parent. The hosted
/// workflow sets it to `true`, because building a parent takes a Mac;
/// nothing else sets it. The gate reads it from the environment alone, never
/// from a file of the repository it runs over, and honours it only on a run
/// that names no folder of built parents ([runWithoutParent]).
const noParentSetting = 'CRAFT_GATE_NO_PARENT';

/// Why this run goes without the built parent, or null on a run that has one
/// to read, as every run has but one whose [environment], the process's own
/// when none is given, holds [noParentSetting] and names no folder of built
/// parents.
///
/// A run that names that folder ([parentsFolder]) reads its parent there, or
/// is told which commit to build there, so the setting leaves nothing out on
/// it: a shell that holds the setting cannot make a run that names the folder
/// pass what it should fail.
///
/// The gate's `generated` stage and every test that reads the parent ask
/// this one function, so a run skips what needs the parent for one reason
/// alone. A test passes the answer to its `skip`: on any other run it runs,
/// and fails naming the fix where the parent is not built.
String? runWithoutParent([Map<String, String>? environment]) {
  final surroundings = environment ?? Platform.environment;
  return surroundings[noParentSetting] == 'true' &&
          parentsFolder(surroundings) == null
      ? '$noParentSetting says this run has no built parent, as the hosted run '
            'has none'
      : null;
}

/// A refusal to give a repository its parent: of a pin, naming the file and
/// the key that is wrong; of a built parent that cannot be found, naming
/// what to set or the commit to build and the command that builds it; or of a
/// release that does not say where it stands, naming its file of places.
///
/// Every malformed shape of `parent.yaml` and every missing parent reaches
/// this one type, so every reader refuses in the same words.
final class PinRefusal implements Exception {
  /// A refusal that says [message].
  const PinRefusal(this.message);

  /// What to tell whoever reads the pin.
  final String message;

  @override
  String toString() => message;
}

/// The repository whose pin covers [from]: the closest folder holding the
/// one [parentFile], [from] itself included. A command or test run inside a
/// package of a workspace climbs to the root this way; null when no folder
/// above [from] holds one, which is to say [from] works in no repository.
Directory? pinRepositoryFrom(Directory from) {
  for (var folder = from; ; folder = folder.parent) {
    if (File(p.join(folder.path, parentFile)).existsSync()) return folder;
    final Directory above = folder.parent;
    if (above.path == folder.path) return null;
  }
}

/// The CraftBridge a repository is built against, as its `parent.yaml` gives
/// it: the one reader of the pin, which every command that needs the parent
/// shares.
final class Parent {
  /// The pin in [file] whose [repository], [commit] and [version] are given,
  /// and whose [release] is where the parent is released once it is.
  const Parent({
    required this.file,
    required this.repository,
    required this.commit,
    required this.version,
    this.release,
  });

  /// Reads the pin of the repository at [repository], from its [parentFile],
  /// as [Parent.parse] reads its text.
  factory Parent.read(Directory repository) {
    final file = File(p.join(repository.path, parentFile));
    final String text;
    try {
      text = file.readAsStringSync();
    } on PathNotFoundException {
      throw PinRefusal(
        '${file.path} is missing: a Craft Dart repository names the '
        'CraftBridge it is built against there',
      );
    } on FileSystemException catch (error) {
      throw PinRefusal('${file.path} cannot be read: ${error.message}');
    }
    return Parent.parse(text, file: file);
  }

  /// Reads the pin [text] gives, the text of a [parentFile] that every line
  /// about it calls [file]. Nothing is read from [file] itself, so the text may
  /// be one that stands in no file, as what a commit holds.
  ///
  /// Every malformed shape is refused by name, naming the file and the key: a
  /// reader never guesses at what a malformed pin meant. Every value is read
  /// as the text writes it, so none is changed by being read.
  factory Parent.parse(String text, {required File file}) {
    final YamlNode pin;
    try {
      pin = loadYamlNode(text, sourceUrl: file.uri);
    } on YamlException catch (error) {
      throw PinRefusal('${file.path} does not parse: ${error.message}');
    }
    if (pin is! YamlMap) {
      throw PinRefusal('${file.path} is no parent pin: expected a mapping');
    }
    for (final Object? key in pin.keys) {
      if (key != _craftbridge) {
        throw PinRefusal(
          '${file.path}: $key is no key of a parent pin: expected $_craftbridge',
        );
      }
    }
    final Object? craftbridge = pin[_craftbridge];
    if (craftbridge == null) {
      throw PinRefusal(
        '${file.path}: $_craftbridge is missing: a pin names its repository, '
        'commit and version',
      );
    }
    if (craftbridge is! YamlMap) {
      throw PinRefusal('${file.path}: $_craftbridge is no mapping');
    }
    for (final Object? key in craftbridge.keys) {
      if (key != 'repository' &&
          key != 'commit' &&
          key != 'version' &&
          key != 'release') {
        throw PinRefusal(
          '${file.path}: $_craftbridge/$key is no key of a parent pin: '
          'expected repository, commit, version or release',
        );
      }
    }
    return Parent(
      file: file,
      repository: _text(file, craftbridge, 'repository', _craftbridge),
      commit: _commit(file, craftbridge),
      version: _text(file, craftbridge, 'version', _craftbridge),
      release: craftbridge.containsKey('release')
          ? _release(file, craftbridge['release'])
          : null,
    );
  }

  /// The file the pin stands in, which every line about it names.
  final File file;

  /// Where the parent's source is.
  final String repository;

  /// The parent's commit, [commitForm].
  final String commit;

  /// The parent's own version at [commit].
  final String version;

  /// Where the parent is released, once there is a release: null until
  /// `parent.yaml` gains the block.
  final ParentRelease? release;

  /// The first twelve characters of [commit]: the name of the folder its
  /// built parent is found in, under the folder of built parents.
  String get shortCommit => shortCommitOf(commit);

  /// The version both languages' libraries of the parent are asked for: the
  /// parent's own once it has a [release], and until then the one the build
  /// of the pinned commit is published under.
  String get libraryVersion =>
      release == null ? pinnedVersion(version, commit) : version;

  /// Why a build cannot find the parent of this pin in [folder], the place
  /// it looked in. The one wording of that refusal: [folder] is the place as
  /// whoever refuses writes it, a path for the gate, and for a generated
  /// build file the words it fills the path into when it runs.
  String notBuiltIn(String folder) =>
      'no built CraftBridge parent for the pinned commit $commit in $folder; '
      'build that commit with $parentBuildCommand';

  /// The file [part], one of [builtParentMadeParts], of the built parent of
  /// this pin in [built], or a refusal naming what the parent lacks and the
  /// command that adds it: a parent built before the command made the part
  /// holds none, and is never read as if it did. The one wording of that
  /// refusal, for every reader of a part.
  File madePart(Directory built, String part) {
    final file = File(p.joinAll([built.path, ...part.split('/')]));
    if (file.existsSync()) return file;
    throw PinRefusal(
      'the built parent in ${built.path} holds no '
      '${builtParentPartName(part)} ($part): it was '
      'built before the command made one, and the command adds it to a '
      'parent built before: $parentBuildCommand $commit',
    );
  }

  /// The folder of the built parent of this pin, on the machine whose
  /// environment is [environment]: where every file of the parent at the
  /// pinned commit is read from.
  ///
  /// Throws a [PinRefusal] in [parentsNotSet]'s words when the environment
  /// names no folder of built parents, and in [notBuiltIn]'s when that folder
  /// holds none for this pin.
  Directory built(Map<String, String> environment) {
    final parents = parentsFolder(environment);
    if (parents == null) throw const PinRefusal(parentsNotSet);
    final folder = builtParentIn(parents, commit).absolute;
    if (!folder.existsSync()) throw PinRefusal(notBuiltIn(folder.path));
    return folder;
  }
}

/// The folder of the built parent of the pin of the repository at [root], on
/// the machine whose environment is [environment], or the [PinRefusal]'s own
/// words when there is none to read: the pin that is malformed, the variable
/// that is not set, or the commit that is not built and the command that
/// builds it.
///
/// Every part of the gate that reads the built parent, or hands it to a tool,
/// finds it through this, so each refuses in the same words.
({Directory? folder, String? problem}) findBuiltParent(
  Directory root,
  Map<String, String> environment,
) {
  try {
    return (folder: Parent.read(root).built(environment), problem: null);
  } on PinRefusal catch (refusal) {
    return (folder: null, problem: refusal.message);
  }
}

/// The `release` block of a pin: where a released CraftBridge is taken from.
final class ParentRelease {
  /// A release whose Android artifacts come from [maven], found there by
  /// [pattern] where it is no Maven repository, and whose iOS artifacts come
  /// from [swift].
  const ParentRelease({required this.maven, this.pattern, required this.swift});

  /// Where the Android artifacts come from: `central`, the URL of a Maven
  /// repository, or, where [pattern] is given, the URL the files of every
  /// release lie under.
  final String maven;

  /// How the files of a release lie under [maven] where they lie in no Maven
  /// layout, as the assets of a GitHub release do, all of them side by side:
  /// an artifact pattern as Gradle's `ivy` repository takes one. Null for
  /// Maven Central and for a Maven repository.
  final String? pattern;

  /// The Swift package URL iOS takes the parent from.
  final String swift;
}

/// The keys a `release` block must give, in the order it is written.
const _releasePlaces = ['maven', 'swift'];

ParentRelease _release(File file, Object? value) {
  if (value is! YamlMap) {
    throw PinRefusal(
      '${file.path}: $_craftbridge/release is no mapping: it gives maven '
      'and swift',
    );
  }
  for (final Object? key in value.keys) {
    if (key != 'pattern' && !_releasePlaces.contains(key)) {
      throw PinRefusal(
        '${file.path}: $_craftbridge/release/$key is no key of the release: '
        'expected maven, pattern or swift',
      );
    }
  }
  for (final key in _releasePlaces) {
    if (value[key] == null) {
      throw PinRefusal(
        '${file.path}: $_craftbridge/release/$key is missing: a release '
        'names both maven and swift',
      );
    }
  }
  return ParentRelease(
    maven: _text(file, value, 'maven', '$_craftbridge/release'),
    pattern: value.containsKey('pattern')
        ? _text(file, value, 'pattern', '$_craftbridge/release')
        : null,
    swift: _text(file, value, 'swift', '$_craftbridge/release'),
  );
}

/// The commit of the pin in [craftbridge], as the file writes it.
///
/// Git can write a commit of only digits, or of digits about one `e`, and YAML
/// types such a plain scalar as a number, which would change it: forty digits
/// lose their last ones, and digits about an `e` become Infinity.
/// `package:yaml` keeps every scalar's place in the file, so a scalar whose
/// whole text there is a commit is that commit, whatever type YAML gives it.
/// Only a plain scalar's text can be one: an anchor, a tag, a quote and a
/// block scalar's sign are each part of that text, and none is hexadecimal.
String _commit(File file, YamlMap craftbridge) {
  final YamlNode? node = craftbridge.nodes['commit'];
  if (node is YamlScalar && isCommitText(node.span.text)) {
    return node.span.text;
  }
  final commit = _text(file, craftbridge, 'commit', _craftbridge);
  if (!isCommitText(commit)) {
    throw PinRefusal(
      '${file.path}: $_craftbridge/commit must be $commitForm: $commit',
    );
  }
  return commit;
}

/// The text of [key] in [map], living under [under], or a refusal naming
/// where it should be, what went wrong and, where it can, what to write.
String _text(File file, YamlMap map, String key, String under) {
  final where = '$under/$key';
  final YamlNode? node = map.nodes[key];
  final Object? value = node?.value;
  if (node == null || value == null) {
    throw PinRefusal('${file.path}: $where is missing');
  }
  if (value is String) {
    if (value.isEmpty) throw PinRefusal('${file.path}: $where is empty');
    return value;
  }
  throw PinRefusal(switch (value) {
    YamlList() => '${file.path}: $where must be text: YAML reads it as a list',
    YamlMap() =>
      '${file.path}: $where must be text: YAML reads it as a mapping',
    _ =>
      '${file.path}: $where must be text: YAML reads ${node.span.text} as '
          '${value is bool ? 'a bool' : 'a number'}: write it quoted',
  });
}
