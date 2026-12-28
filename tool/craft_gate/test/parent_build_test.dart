import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'printed.dart';
import 'recording_shell.dart';
import 'stuck_process.dart';
import 'test_tree.dart';

const _facade =
    'rust/effects/craftbridge-effects-codegen/generated/facade-model.json';
const _surface =
    'rust/effects/craftbridge-effects-codegen/generated/api-surface.json';

/// What every failed step says after naming itself.
const _nothingStands =
    'the temporary folder is removed and nothing stands under the final '
    'name; the checkout keeps its build state, so a rerun takes up where '
    'this one stopped.';

/// What a stopped build says of its temporary folder when its tool did not
/// end.
const _leftForTool =
    'the temporary folder is left, as a tool that did not end may still write '
    'in it, and nothing stands under the final name; the checkout keeps its '
    'build state, so a rerun takes up where this one stopped.';

/// What a run says the moment a termination reaches it.
const _terminated = 'parent: terminated: ending the tool that is running.';

void main() {
  /// The repository the command runs in, whose `parent.yaml` is the pin.
  late TestTree tree;

  /// Every scratch repository a test made, the pinned one's included.
  late List<TestTree> trees;
  late Directory sandbox;
  late Directory parents;
  late Directory sdk;
  late String jdk;
  late Map<String, String> environment;

  /// The stand-in of the engine's command line the parent's `oracle.sh` builds
  /// and prints the path of: an executable file of the sandbox.
  late File commandLine;

  /// The stand-in of the host command line of the SDKs' answers the parent's
  /// `answers.sh` builds and prints the path of: an executable file of the
  /// sandbox.
  late File answers;

  /// What the stand-in machine's Flutter answers, and what each JDK's java
  /// does.
  late Map<String, String> reads;
  late Map<String, RunResult> javas;
  late RecordingShell shell;
  late List<String> said;

  Directory root() => tree.root;

  /// A scratch checkout of a stand-in CraftBridge at one clean commit: the
  /// files the command reads and the tools it runs, with build state the
  /// copy must leave out.
  TestTree makeCheckout({
    String? cargo = '[workspace.package]\nversion = "0.1.0"\n',
    bool facade = true,
    bool surface = true,
    bool cardScript = true,
    bool oracleScript = true,
    bool answersScript = true,
    Set<String> lacking = const {},
  }) {
    final checkout = TestTree.bare();
    trees.add(checkout);
    if (cargo != null) checkout.write('rust/Cargo.toml', cargo);
    if (cardScript) checkout.write('tools/birthday-card.sh', '#!/bin/sh\n');
    if (oracleScript) checkout.write('tools/oracle.sh', '#!/bin/sh\n');
    if (answersScript) checkout.write('tools/answers.sh', '#!/bin/sh\n');
    checkout
      ..write('tools/build-android.sh', '#!/bin/sh\n')
      ..write('tools/build-xcframework.sh', '#!/bin/sh\n')
      ..write('android/sdk/gradlew', '#!/bin/sh\n')
      ..write('ios/sdk/Package.swift', '// swift-tools-version: 6.0\n')
      ..write('ios/sdk/.build/state', 'x')
      ..write('ios/sdk/.swiftpm/state', 'x');
    if (facade) checkout.write(_facade, '{"facade": 1}\n');
    if (surface) checkout.write(_surface, '{"surface": 2}\n');
    for (final part in copiedParts) {
      if (!lacking.contains(part)) checkout.write(part, 'the $part\n');
    }
    checkout
      ..write('$builtParentCorpusFixtures/a.json', 'fixture a\n')
      ..write('$builtParentCorpusFixtures/b.png', 'fixture b\n')
      // A file that lies beside the corpus in the checkout and is none of
      // it: a built parent holds the corpus, not the folder it lies in.
      ..write('$corpusFolder/baseline.toml', 'not a fixture\n');
    checkout.commit();
    return checkout;
  }

  String headIn(Directory checkout) =>
      (Process.runSync('git', [
                'rev-parse',
                'HEAD',
              ], workingDirectory: checkout.path).stdout
              as String)
          .trim();

  String headOf(TestTree checkout) => headIn(checkout.root);

  /// A checkout like [makeCheckout]'s, made when called, that lacks the
  /// script that makes the Birthday Card ([card]), the one that builds the
  /// engine's command line ([oracle]), or the one that builds the host command
  /// line of the SDKs' answers ([answers]).
  TestTree Function() makeCheckoutWithout({
    bool card = false,
    bool oracle = false,
    bool answers = false,
  }) =>
      () => makeCheckout(
        cardScript: !card,
        oracleScript: !oracle,
        answersScript: !answers,
      );

  void pin({
    required String commit,
    String repository = 'https://example.invalid/craftbridge',
    String? version = '0.1.0',
  }) => tree.write(
    parentFile,
    'craftbridge:\n'
    '  repository: $repository\n'
    '  commit: $commit\n'
    '${version == null ? '' : '  version: $version\n'}',
  );

  /// The stand-in machine: git, rsync and chmod are its own, Flutter and the
  /// JDK answer from the tables, and the parent's tools answer as [tool]
  /// scripts them, a clean zero where it says nothing. The stand-in for the
  /// publish task writes into the folder Gradle was told to publish to.
  /// [heard] is told each thing asked of Flutter, as it is asked: the two
  /// answers of `flutter config --machine` are the last things the command
  /// asks before it takes its lock. [system], when given, runs the tools
  /// named in [real].
  ///
  /// The parent's script that makes the Birthday Card writes the file into the
  /// folder it is given, the one that builds the engine's command line prints
  /// [oraclePrints], by default the stand-in program of the sandbox, and the
  /// one that builds the host command line of the SDKs' answers prints
  /// [answersPrints], by default the sandbox's stand-in of that program.
  RecordingShell machine({
    int? Function(String executable, List<String> arguments)? tool,
    bool Function(String executable, List<String> arguments)? scriptedToo,
    Set<String> real = const {'git', 'rsync', 'chmod'},
    void Function(String command)? heard,
    SystemShell? system,
    RunResult Function(String executable)? oraclePrints,
    RunResult Function(String executable)? answersPrints,
  }) => RecordingShell(
    real: real,
    scriptedToo: scriptedToo,
    system: system,
    readOf: (executable, arguments, _) {
      final command = '$executable ${arguments.join(' ')}';
      heard?.call(command);
      return reads[command];
    },
    captureOf: (executable, arguments, _) {
      if (executable.endsWith('oracle.sh')) {
        return oraclePrints?.call(executable) ??
            RunResult(0, 'compiling the engine\n${commandLine.path}\n', '');
      }
      if (executable.endsWith('answers.sh')) {
        return answersPrints?.call(executable) ??
            RunResult(0, '${answers.path}\n', '');
      }
      return javas[executable] ??
          (throw ProcessException(executable, arguments, 'No such file', 2));
    },
    exitCodeOf: (executable, arguments, _) {
      final scripted = tool?.call(executable, arguments);
      if (scripted != null) return scripted;
      if (executable.endsWith('birthday-card.sh')) {
        File(p.join(arguments.single, 'Birthday Card.ectemplate'))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('<card>');
      }
      for (final argument in arguments) {
        const key = '-Pcraftbridge.localRepo=';
        if (argument.startsWith(key)) {
          File(p.join(argument.substring(key.length), 'io', 'core.pom'))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('<pom/>');
        }
      }
      return 0;
    },
  );

  Future<int> build(
    List<String> arguments, {
    Map<String, String>? machineEnvironment,
    Stream<void>? interrupts,
    Stream<void>? terminations,
    bool addMissingParts = true,
  }) {
    said = [];
    return runParentBuild(
      ['build', ...arguments],
      root: root(),
      shell: shell,
      environment: machineEnvironment ?? environment,
      say: said.add,
      interrupts: interrupts,
      terminations: terminations,
      addMissingParts: addMissingParts,
    );
  }

  /// The commands that ran, without the git ones that only prepare a
  /// checkout.
  List<String> built() => [
    for (final each in shell.ran)
      if (!each.command.startsWith('git ')) each.command,
  ];

  /// Nothing of a build is left: no tool ran, and the folder of built
  /// parents holds no lock, no temporary folder and no parent of [commit].
  /// With [lockHeld], the lock of another build stands, as it stood.
  void expectNothingBuilt(String commit, {bool lockHeld = false}) {
    expect(built(), isEmpty, reason: 'a refusal comes before any tool runs');
    expect(buildLockIn(parents.path).existsSync(), lockHeld);
    expect(temporaryParentIn(parents.path, commit).existsSync(), isFalse);
    expect(builtParentIn(parents.path, commit).existsSync(), isFalse);
  }

  setUp(() {
    trees = [];
    tree = TestTree.bare();
    trees.add(tree);
    sandbox = Directory.systemTemp.createTempSync('craft-gate-test-');
    sandbox = Directory(sandbox.resolveSymbolicLinksSync());
    parents = Directory(p.join(sandbox.path, 'parents'));
    sdk = Directory(p.join(sandbox.path, 'android-sdk'))..createSync();
    jdk = p.join(sandbox.path, 'jdk 21');
    environment = {parentsVariable: parents.path};
    commandLine = File(p.join(sandbox.path, 'engine', 'effectcraft-cli'))
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\n# the engine\n');
    Process.runSync('chmod', ['755', commandLine.path]);
    answers =
        File(p.join(sandbox.path, 'answers', 'craftbridge-effects-conformance'))
          ..createSync(recursive: true)
          ..writeAsStringSync('#!/bin/sh\n# answers\n');
    Process.runSync('chmod', ['755', answers.path]);
    reads = {
      'flutter config --machine': jsonEncode({
        'jdk-dir': jdk,
        'android-sdk': sdk.path,
      }),
    };
    javas = {p.join(jdk, 'bin', 'java'): javaVersion('21')};
    shell = machine();
  });

  tearDown(() {
    Process.runSync('chmod', ['-R', 'u+w', sandbox.path]);
    for (final folder in [for (final each in trees) each.root, sandbox]) {
      folder.deleteSync(recursive: true);
    }
  });

  group('the command line', () {
    const some = 'abcdef0123456789abcdef0123456789abcdef01';
    const other = 'fedcba9876543210fedcba9876543210fedcba98';

    for (final (arguments, line) in [
      (<String>[], 'parent: no word says what to do: $parentUsage'),
      (['make'], 'parent: make is no word of this command: $parentUsage'),
      (
        ['build', 'abcdef012345'],
        'parent: abcdef012345 is no commit: a commit is 40 lower-case '
            'hexadecimal characters, as git writes it: $parentUsage',
      ),
      (
        ['build', some.toUpperCase()],
        'parent: ${some.toUpperCase()} is no commit: a commit is 40 '
            'lower-case hexadecimal characters, as git writes it: '
            '$parentUsage',
      ),
      (
        ['build', some, other],
        'parent: $some and $other are two commits, and one is built at a '
            'time: $parentUsage',
      ),
      (
        ['build', '--checkout'],
        'parent: --checkout names no folder: $parentUsage',
      ),
      (
        ['build', '--checkout', 'a', '--checkout', 'b'],
        'parent: --checkout is given twice: $parentUsage',
      ),
      (
        ['build', '--force'],
        'parent: --force is no option of this command: $parentUsage',
      ),
    ]) {
      test('refuses ${arguments.join(' ')}, by name', () async {
        pin(commit: some);
        final lines = <String>[];
        expect(
          await runParentBuild(
            arguments,
            root: root(),
            shell: shell,
            environment: environment,
            say: lines.add,
          ),
          usageError,
        );
        expect(lines, [line]);
        expect(shell.asked, isEmpty);
        expect(shell.ran, isEmpty);
        expect(parents.existsSync(), isFalse);
      });
    }

    test('is the one the usage line gives', () {
      expect(
        parentUsage,
        'usage: dart run craft_gate:parent build [<commit>] [--checkout '
        '<folder>]',
      );
    });
  });

  group('before anything is built, the command refuses', () {
    late TestTree checkout;
    late String commit;

    setUp(() {
      checkout = makeCheckout();
      commit = headOf(checkout);
      pin(commit: commit);
    });

    test('an unset CRAFTBRIDGE_PARENTS, in the decided words', () async {
      for (final machine in [
        <String, String>{},
        {parentsVariable: '  '},
      ]) {
        expect(await build([], machineEnvironment: machine), 1);
        expect(said, [
          'parent: CRAFTBRIDGE_PARENTS is not set: set it to the folder of '
              'built CraftBridge parents (dart run craft_gate:parent build '
              'makes one there); an IDE sees it only when started from a '
              'shell that has it',
        ]);
        expect(shell.ran, isEmpty);
      }
    });

    test('a pin that cannot be read, in the words of its reader', () async {
      pin(commit: commit, version: null);
      expect(await build([]), 1);
      expect(said, [
        'parent: ${p.join(root().path, parentFile)}: craftbridge/version is '
            'missing',
      ]);
      expectNothingBuilt(commit);
    });

    for (final (script, bare) in [
      ('birthday-card.sh', makeCheckoutWithout(card: true)),
      ('oracle.sh', makeCheckoutWithout(oracle: true)),
      ('answers.sh', makeCheckoutWithout(answers: true)),
    ]) {
      test('a checkout with no tools/$script, which makes a part of the '
          'parent', () async {
        final bareCheckout = bare();
        pin(commit: headOf(bareCheckout));
        expect(await build(['--checkout', bareCheckout.root.path]), 1);
        expect(said, [
          'parent: the checkout at ${headOf(bareCheckout)} has no '
              'tools/$script: ${bareCheckout.root.path} gives no way to make '
              'a part a built parent holds; name a commit that has it.',
        ]);
        expectNothingBuilt(headOf(bareCheckout));
      });
    }

    for (final (part, words) in [
      (builtParentCorpus, 'conformance corpus'),
      (builtParentCorpusRules, "file of the corpus's rules"),
      (builtParentCorpusFigures, "file of the corpus's figures"),
    ]) {
      test('a checkout with no $words to copy, by its file', () async {
        final bareCheckout = makeCheckout(lacking: {part});
        pin(commit: headOf(bareCheckout));
        expect(await build(['--checkout', bareCheckout.root.path]), 1);
        expect(said, [
          'parent: the checkout at ${headOf(bareCheckout)} has no $words: '
              '$part is not in ${bareCheckout.root.path}; a built parent '
              'holds the one of the parent it is built from: name a commit '
              'that has it.',
        ]);
        expectNothingBuilt(headOf(bareCheckout));
      });
    }

    const jdkFix =
        'install a JDK 21 and point Flutter at it: flutter config --jdk-dir '
        '<the JDK\'s folder>; the parent\'s Gradle build runs on JDK 21';

    test('a machine whose Flutter names no JDK', () async {
      reads['flutter config --machine'] = jsonEncode({'android-sdk': sdk.path});
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, ['parent: Flutter names no JDK it builds with: $jdkFix']);
      expectNothingBuilt(commit);
    });

    test('a JDK of another major, by what it answers', () async {
      javas[p.join(jdk, 'bin', 'java')] = javaVersion('26');
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, [
        'parent: the JDK Flutter uses at $jdk answers version 26, not 21: '
            '$jdkFix',
      ]);
      expectNothingBuilt(commit);
    });

    test('a machine that names no Android SDK', () async {
      reads['flutter config --machine'] = jsonEncode({'jdk-dir': jdk});
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, [
        'parent: no Android SDK is named: set ANDROID_HOME to the folder of '
            'an Android SDK, or tell Flutter where it is: flutter config '
            '--android-sdk <the SDK\'s folder>',
      ]);
      expectNothingBuilt(commit);
    });

    test('a named checkout that is no folder, or not the top of one', () async {
      final inside = p.join(checkout.root.path, 'rust');
      for (final folder in [p.join(sandbox.path, 'nowhere'), inside]) {
        expect(await build(['--checkout', folder]), 1);
        expect(said, [
          'parent: $folder is not the top folder of a git checkout: '
              '--checkout names the folder of a CraftBridge checkout.',
        ]);
        expectNothingBuilt(commit);
      }
    });

    test('a named checkout at another commit, naming both', () async {
      final elsewhere = makeCheckout(cargo: '[workspace.package]\n');
      expect(await build(['--checkout', elsewhere.root.path]), 1);
      expect(said, [
        'parent: ${elsewhere.root.path} is at ${headOf(elsewhere)}, not '
            '$commit: check the commit out there, or name another checkout.',
      ]);
      expectNothingBuilt(commit);
    });

    test('a named checkout with a change to a tracked file, and leaves it '
        'as it was', () async {
      checkout.write('rust/Cargo.toml', 'changed\n');
      checkout.write('untracked.txt', 'not a change to a tracked file\n');
      expect(await build([commit, '--checkout', checkout.root.path]), 1);
      expect(said, [
        'parent: ${checkout.root.path} holds changes to tracked files: '
            'commit them or restore them, or name a clean checkout. git '
            'status --porcelain --untracked-files=no printed:',
        'parent:   M rust/Cargo.toml',
      ]);
      expect(checkout.textOf('rust/Cargo.toml'), 'changed\n');
      // Every git command asked of a checkout the caller owns only reads.
      expect(shell.asked.map((each) => each.command), [
        'flutter config --machine',
        'flutter config --machine',
        'git rev-parse --show-toplevel',
        'git rev-parse HEAD',
        'git --no-optional-locks status --porcelain --untracked-files=no',
      ]);
      expect(shell.ran, isEmpty);
      expectNothingBuilt(commit);
    });

    test('a parent.yaml version the checkout does not give, naming both, '
        'whether the pinned commit is named or not', () async {
      pin(commit: commit, version: '0.9.9');
      for (final arguments in [
        ['--checkout', checkout.root.path],
        [commit, '--checkout', checkout.root.path],
      ]) {
        expect(await build(arguments), 1);
        expect(said, [
          'parent: ${p.join(root().path, parentFile)} says version 0.9.9, '
              'but rust/Cargo.toml at $commit gives 0.1.0: a pin and its '
              'version move together; fix the one that is wrong.',
        ]);
        expectNothingBuilt(commit);
      }
    });

    for (final (what, cargo) in [
      ('is no TOML', 'this is [ not ( toml ='),
      ('gives no version', '[workspace.package]\nedition = "2024"\n'),
      ('gives a version that is no text', '[workspace.package]\nversion = 3\n'),
      ('is not there', null),
    ]) {
      test('a checkout whose rust/Cargo.toml $what', () async {
        final broken = makeCheckout(cargo: cargo);
        final at = headOf(broken);
        expect(await build([at, '--checkout', broken.root.path]), 1);
        expect(said, [
          'parent: ${p.join(broken.root.path, 'rust', 'Cargo.toml')} gives '
              'no [workspace.package] version: ${broken.root.path} is no '
              'CraftBridge checkout to build from.',
        ]);
        expectNothingBuilt(at);
      });
    }

    for (final (what, path, facade) in [
      ('facade model', _facade, false),
      ('api surface', _surface, true),
    ]) {
      test('a commit that has no $what, by name', () async {
        final old = makeCheckout(facade: facade, surface: !facade);
        final at = headOf(old);
        expect(await build([at, '--checkout', old.root.path]), 1);
        expect(said, [
          'parent: the checkout at $at has no $what: $path is not in '
              '${old.root.path}; a built parent carries the generated '
              'models of the parent: name a commit that gives them.',
        ]);
        expectNothingBuilt(at);
      });
    }

    /// What a build of [commit] by process 4242, at work in `/its/checkout`,
    /// writes in its lock.
    String heldBy(String commit) =>
        '{"commit":"$commit","process":4242,"checkout":"/its/checkout"}\n';

    /// The folder of built parents under a name that holds characters a
    /// pattern reads as something else.
    void nameParentsOddly() {
      parents = Directory(p.join(sandbox.path, 'c++ parents (old)'));
      environment = {parentsVariable: parents.path};
    }

    /// The refusal of a build that finds [lock] held by the build [heldBy]
    /// describes: what holds it and where, how to see whether that build or
    /// a tool of it is still at work, and what to remove when none is.
    List<String> heldLines(File lock, String commit) => [
      'parent: one build runs at a time in ${parents.path}, and its lock is '
          'held: ${lock.path} says the build of commit $commit, process '
          '4242, in /its/checkout.',
      'parent:   If process 4242 is still that build, it is at work: wait '
          'for it to end, then run again. To see what process 4242 is now: '
          'ps -p 4242',
      'parent:   If ps lists no such process, or a program that is no dart '
          'command, that build was killed: a killed build cannot give its '
          'lock back, and in time its process number passes to another '
          'program. A tool it had started may still be at work in its '
          'checkout: this lists the files changed there in the last minute, '
          'and a file that keeps changing means one is: find "/its/checkout" '
          '-mmin -1',
      'parent:   When no tool of that build is left, remove the lock and run '
          'again, and that run removes what the build half wrote: rm '
          '"${lock.path}"',
    ];

    /// The refusal of a build that finds [lock] held by it cannot tell which
    /// build, [saying] what the lock holds when it holds anything.
    List<String> unnamedLines(File lock, {String saying = ''}) => [
      'parent: one build runs at a time in ${parents.path}, and its lock is '
          'held: ${lock.path}, which does not say by which build$saying.',
      'parent:   A build killed in its first instant leaves a lock like '
          'that. If a parent build is running on this machine, wait for it '
          'to end, then run again.',
      'parent:   If none is, see that no tool of one is still at work in '
          'this folder: this lists the files changed there in the last '
          'minute, and a file that keeps changing means one is: find '
          '"${parents.path}" -mmin -1',
      'parent:   Then remove the lock and run again: rm "${lock.path}"',
    ];

    test('a second build while one holds the lock of the folder, whatever '
        'commit each builds, and touches no checkout: it says who holds the '
        'lock, how to see whether that build is at work, and what to '
        'remove', () async {
      final remote = makeCheckout();
      pin(commit: headOf(remote), repository: remote.root.path);
      parents.createSync();
      final lock = buildLockIn(parents.path)..writeAsStringSync(heldBy(commit));
      expect(await build([]), 1);
      expect(said, heldLines(lock, commit));
      expect(shell.ran, isEmpty, reason: 'not even a clone');
      // Process 4242 is no build: the lock of a holder that is gone is still
      // its own, and is never taken over.
      expect(lock.readAsStringSync(), heldBy(commit));
    });

    test('a second build started in the same instant as the first, naming '
        'the holder once its record is written', () async {
      parents.createSync();
      final lock = buildLockIn(parents.path)..createSync();
      var answers = 0;
      shell = machine(
        heard: (command) {
          // The holder has made its lock and not yet written its record
          // when the refusal first reads it: it comes a moment later.
          if (command == 'flutter config --machine' && ++answers == 2) {
            Timer(
              const Duration(milliseconds: 10),
              () => lock.writeAsStringSync(heldBy(commit)),
            );
          }
        },
      );
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, heldLines(lock, commit));
      expectNothingBuilt(commit, lockHeld: true);
    });

    test('a second build while a lock that says nothing stands, as one left '
        'by a run killed before it wrote its record', () async {
      parents.createSync();
      final lock = buildLockIn(parents.path)..createSync();
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, unnamedLines(lock));
      expectNothingBuilt(commit, lockHeld: true);
    });

    test('a second build is sent to the files of the holder\'s checkout, by '
        'its path as the lock records it and by no pattern another program '
        'could match', () async {
      parents.createSync();
      buildLockIn(parents.path).writeAsStringSync(
        '{"commit":"$commit","process":4242,'
        '"checkout":"/its/c++ (old) [x]/.checkouts/y"}\n',
      );
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, hasLength(4));
      expect(said[0], endsWith(', in /its/c++ (old) [x]/.checkouts/y.'));
      expect(
        said[2],
        endsWith('find "/its/c++ (old) [x]/.checkouts/y" -mmin -1'),
      );
      expect(said.join('\n'), isNot(contains('pgrep')));
    });

    test('a second build while a lock that says nothing stands in a folder '
        'of parents named with such characters: the command takes that '
        'folder as it is written too', () async {
      nameParentsOddly();
      parents.createSync();
      final lock = buildLockIn(parents.path)..createSync();
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, hasLength(4));
      expect(
        said[2],
        'parent:   If none is, see that no tool of one is still at work in '
        'this folder: this lists the files changed there in the last minute, '
        'and a file that keeps changing means one is: find '
        '"${sandbox.path}/c++ parents (old)" -mmin -1',
      );
      expect(said[3], endsWith('rm "${lock.path}"'));
    });

    test('a second build whose holder gives the lock back as it is refused: '
        'it is told to run again', () async {
      parents.createSync();
      final lock = buildLockIn(parents.path)..createSync();
      var answers = 0;
      shell = machine(
        heard: (command) {
          // The holder ends between two reads of a lock that says nothing
          // yet, and takes its lock with it.
          if (command == 'flutter config --machine' && ++answers == 2) {
            Timer(const Duration(milliseconds: 10), lock.deleteSync);
          }
        },
      );
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, [
        'parent: another build held the lock of ${parents.path} as this one '
            'began, and has given it back since: run again.',
      ]);
      expectNothingBuilt(commit);
    });

    for (final (what, words) in [
      ('the words of something else', 'commit abc, process 4242'),
      ('a record that names no checkout', '{"commit":"c","process":4242}'),
      (
        'a record whose process is no number',
        '{"commit":"c","process":"x","checkout":"/y"}',
      ),
    ]) {
      test('a second build while a lock that holds $what stands, with what '
          'it holds', () async {
        parents.createSync();
        final lock = buildLockIn(parents.path)..writeAsStringSync('$words\n');
        expect(await build(['--checkout', checkout.root.path]), 1);
        expect(said, unnamedLines(lock, saying: ' (it says: $words)'));
        expectNothingBuilt(commit, lockHeld: true);
      });
    }

    test('a folder of built parents that cannot be written', () async {
      parents.createSync();
      Process.runSync('chmod', ['a-w', parents.path]);
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, [
        'parent: Cannot create file ${buildLockIn(parents.path).path} '
            '(Permission denied): nothing was built.',
      ]);
      expect(built(), isEmpty);
    });
  });

  group('the clone the command makes for itself', () {
    late TestTree remote;
    late String first;
    late Directory clone;

    setUp(() {
      remote = makeCheckout();
      first = headOf(remote);
      pin(commit: first, repository: remote.root.path);
      clone = ownedCheckoutIn(parents.path, remote.root.path);
    });

    List<String> gitRuns() => [
      for (final each in shell.ran)
        if (each.command.startsWith('git ')) each.command.split(' ')[1],
    ];

    test('is named for the repository, under the folder of built '
        'parents', () {
      for (final repository in [
        'https://github.com/ChristopherLinnett/craftbridge',
        'https://github.com/ChristopherLinnett/craftbridge.git',
        '/somewhere/craftbridge/',
      ]) {
        expect(
          ownedCheckoutIn('/parents', repository).path,
          '/parents/.checkouts/craftbridge',
        );
      }
      expect(
        ownedCheckoutIn('/parents', 'https://example.invalid/my.parent').path,
        '/parents/.checkouts/my.parent',
      );
      expect(
        ownedCheckoutIn('/parents', 'https://example.invalid/..').path,
        '/parents/.checkouts/parent',
      );
    });

    test('is cloned once, stands at the pinned commit, and is kept: a later '
        'commit it holds is checked out with no fetch, and one it lacks is '
        'fetched', () async {
      String? lockSaid;
      shell = machine(
        tool: (executable, _) {
          if (executable.endsWith('build-android.sh')) {
            lockSaid = buildLockIn(parents.path).readAsStringSync();
          }
          return null;
        },
      );
      expect(await build([]), 0, reason: said.join('\n'));
      expect(gitRuns(), ['clone']);
      expect(headIn(clone), first);
      expect(
        lockSaid,
        '{"commit":"$first","process":$pid,"checkout":"${clone.path}"}\n',
        reason: 'the lock names the clone as where its build works',
      );
      expect(
        said.first,
        'parent: cloning ${remote.root.path} into ${clone.path}',
      );

      // A commit the remote gains after the clone was made.
      remote.write(
        'rust/Cargo.toml',
        '[workspace.package]\nversion = "0.2.0"\n',
      );
      remote.commit();
      final second = headOf(remote);
      shell = machine();
      expect(await build([second]), 0, reason: said.join('\n'));
      expect(gitRuns(), ['fetch', 'checkout']);
      expect(said.take(2), [
        'parent: fetching ${remote.root.path} into ${clone.path}',
        'parent: checking out $second in ${clone.path}',
      ]);
      expect(
        shell.ran.map((each) => each.command),
        contains(contains('-Pcraftbridge.version=0.2.0-pin.')),
        reason: 'a commit that is not the pin is built at its own version',
      );

      // Back to a commit the clone already holds: nothing is fetched.
      Process.runSync('chmod', ['-R', 'u+w', parents.path]);
      builtParentIn(parents.path, first).deleteSync(recursive: true);
      shell = machine();
      expect(await build([]), 0, reason: said.join('\n'));
      expect(gitRuns(), ['checkout']);
    });

    test('refuses a commit the repository does not hold, by name', () async {
      const nowhere = 'abcdef0123456789abcdef0123456789abcdef01';
      pin(commit: nowhere, repository: remote.root.path);
      expect(await build([]), 1);
      expect(
        said.last,
        'parent: ${remote.root.path} holds no commit $nowhere: '
        'name a commit it has.',
      );
      expect(gitRuns(), ['clone', 'fetch']);
      expectNothingBuilt(nowhere);
    });

    test('refuses a repository that cannot be cloned', () async {
      final gone = p.join(sandbox.path, 'no-repository');
      pin(commit: first, repository: gone);
      expect(await build([]), 1);
      expect(said, [
        'parent: cloning $gone into '
            '${ownedCheckoutIn(parents.path, gone).path}',
        'parent: git clone failed with exit 128: nothing was built.',
      ]);
      expectNothingBuilt(first);
    });

    test('with a change to a tracked file is refused, with the way '
        'out', () async {
      expect(await build([]), 0, reason: said.join('\n'));
      Process.runSync('chmod', ['-R', 'u+w', parents.path]);
      builtParentIn(parents.path, first).deleteSync(recursive: true);
      File(p.join(clone.path, 'rust', 'Cargo.toml')).writeAsStringSync('x\n');
      shell = machine();
      expect(await build([]), 1);
      expect(said, [
        'parent: ${clone.path} holds changes to tracked files: restore '
            'them there, or remove the clone and run again, and the command '
            'clones afresh: rm -rf "${clone.path}". git status --porcelain '
            '--untracked-files=no printed:',
        'parent:   M rust/Cargo.toml',
      ]);
      expect(gitRuns(), isEmpty);
      expectNothingBuilt(first);
    });

    test('with a change to a tracked file is neither fetched into nor '
        'switched to another commit', () async {
      expect(await build([]), 0, reason: said.join('\n'));
      // A commit the clone lacks, and a change to a file both commits hold
      // alike, which git would carry over to the commit it checks out.
      remote.write('NOTES.txt', 'later\n');
      remote.commit();
      final second = headOf(remote);
      File(p.join(clone.path, 'tools', 'build-android.sh'))
          .writeAsStringSync('#!/bin/sh\n# changed\n');
      shell = machine();
      expect(await build([second]), 1);
      expect(said, [
        'parent: ${clone.path} holds changes to tracked files: restore '
            'them there, or remove the clone and run again, and the command '
            'clones afresh: rm -rf "${clone.path}". git status --porcelain '
            '--untracked-files=no printed:',
        'parent:   M tools/build-android.sh',
      ]);
      expect(gitRuns(), isEmpty, reason: 'no git command that changes');
      expect(headIn(clone), first, reason: 'the clone stands where it stood');
      expectNothingBuilt(second);
    });

    test('that holds a change to a tracked file once git has switched it '
        'is refused, and nothing is built from it', () async {
      expect(await build([]), 0, reason: said.join('\n'));
      remote.write('NOTES.txt', 'later\n');
      remote.commit();
      final second = headOf(remote);
      // What stands after a checkout is not always the commit: a hook of the
      // machine's, or a filter, can change a tracked file as git writes it.
      final hook = File(p.join(clone.path, '.git', 'hooks', 'post-checkout'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          '#!/bin/sh\necho changed >> tools/build-android.sh\n',
        );
      Process.runSync('chmod', ['+x', hook.path]);
      // A machine's own git configuration may name a folder of hooks, which
      // git would then run in place of the clone's: the clone names its own.
      Process.runSync('git', [
        'config',
        'core.hooksPath',
        hook.parent.path,
      ], workingDirectory: clone.path);
      shell = machine();
      expect(await build([second]), 1);
      expect(said.skip(1), [
        'parent: checking out $second in ${clone.path}',
        'parent: ${clone.path} holds changes to tracked files: restore '
            'them there, or remove the clone and run again, and the command '
            'clones afresh: rm -rf "${clone.path}". git status --porcelain '
            '--untracked-files=no printed:',
        'parent:   M tools/build-android.sh',
      ]);
      expect(headIn(clone), second);
      expectNothingBuilt(second);
    });

    group('is the only checkout a commit is checked out in:', () {
      late TestTree other;
      late String pinned;
      late String theirs;

      /// Another checkout that holds the pinned commit and stands at a later
      /// one: a command that took it for its own clone would switch it.
      setUp(() {
        other = makeCheckout();
        pinned = headOf(other);
        pin(commit: pinned, repository: remote.root.path);
        other.write('work.txt', 'other work\n');
        other.commit();
        theirs = headOf(other);
        clone.parent.createSync(recursive: true);
      });

      Future<void> expectRefused(String why) async {
        expect(await build([]), 1);
        expect(said, [
          'parent: ${clone.path} is not the clone this command makes for '
              'itself: $why. The command checks a commit out only in its own '
              'clone, never in a checkout other work reads: move '
              '${clone.path} away and run again, and the command clones the '
              'repository there.',
        ]);
        expect(gitRuns(), isEmpty, reason: 'no git command that changes');
        expect(headOf(other), theirs, reason: 'the other checkout stands');
        expectNothingBuilt(pinned);
      }

      String ownGitFolder() => p.join(clone.path, '.git');

      test('a link to another checkout is refused', () async {
        Link(clone.path).createSync(other.root.path);
        await expectRefused(
          'its git folder is ${p.join(other.root.path, '.git')}, not '
          '${ownGitFolder()}',
        );
      });

      test('a linked worktree of another repository is refused', () async {
        other.git(['worktree', 'add', '--quiet', '--detach', clone.path]);
        final worktreeHead = headIn(clone);
        final gitFolder =
            (Process.runSync('git', [
                      'rev-parse',
                      '--absolute-git-dir',
                    ], workingDirectory: clone.path).stdout
                    as String)
                .trim();
        expect(gitFolder, startsWith(p.join(other.root.path, '.git')));
        await expectRefused(
          'its git folder is $gitFolder, not ${ownGitFolder()}',
        );
        expect(headIn(clone), worktreeHead);
      });

      test('a plain folder inside another repository is refused', () async {
        // The folder of built parents lies in another checkout, and the
        // clone's place is an empty folder: git answers for the checkout
        // around it.
        parents = Directory(p.join(other.root.path, 'parents'));
        environment = {parentsVariable: parents.path};
        clone = ownedCheckoutIn(parents.path, remote.root.path)
          ..createSync(recursive: true);
        await expectRefused(
          'its git folder is ${p.join(other.root.path, '.git')}, not '
          '${ownGitFolder()}',
        );
      });

      test('a clone of a repository the pin has moved from is '
          'refused', () async {
        Process.runSync('git', [
          'clone',
          '--quiet',
          other.root.path,
          clone.path,
        ]);
        final cloned = headIn(clone);
        expect(await build([]), 1);
        expect(said, [
          'parent: ${clone.path} is not the clone this command makes for '
              'itself: it is a clone of ${other.root.path}, not of '
              '${remote.root.path}, which ${p.join(root().path, parentFile)} '
              'names. The command checks a commit out only in its own clone, '
              'never in a checkout other work reads: move ${clone.path} away '
              'and run again, and the command clones the repository there.',
        ]);
        expect(gitRuns(), isEmpty);
        expect(headIn(clone), cloned);
      });

      test('a folder git finds no checkout in is refused', () async {
        clone.createSync();
        await expectRefused('git finds no checkout there');
      });
    });
  });

  group('a build, with the parent\'s tools stood in for,', () {
    late TestTree checkout;
    late String commit;
    late String short;
    late Directory finished;
    late Directory temporary;
    late String here;

    setUp(() {
      checkout = makeCheckout();
      commit = headOf(checkout);
      short = commit.substring(0, 12);
      pin(commit: commit);
      finished = builtParentIn(parents.path, commit);
      temporary = temporaryParentIn(parents.path, commit);
      here = checkout.root.path;
    });

    /// Closes [interrupts] when the test ends, without waiting for the close
    /// to end: it never does for a stream nothing listened to, as when a
    /// build ends before it watches for interrupts, and the test would hang
    /// there with its folders left behind.
    void closeAfterTheTest(StreamController<void> interrupts) =>
        addTearDown(() => unawaited(interrupts.close()));

    void expectNothingStands() {
      expect(finished.existsSync(), isFalse);
      expect(temporary.existsSync(), isFalse, reason: 'the half is removed');
      expect(buildLockIn(parents.path).existsSync(), isFalse);
    }

    test('makes the folder in the order the decision gives, by the '
        'parent\'s own tools, and seals it', () async {
      String? lockSaid;
      shell = machine(
        tool: (executable, _) {
          if (executable.endsWith('build-android.sh')) {
            lockSaid = buildLockIn(parents.path).readAsStringSync();
          }
          return null;
        },
      );
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      expect(said, [
        'parent: running tools/build-android.sh --keep-bindings in $here',
        'parent: running tools/build-xcframework.sh --keep-bindings in $here',
        'parent: publishing 0.1.0-pin.$short to ${temporary.path}/maven',
        'parent: copying $here/ios/sdk/ into ${temporary.path}/ios/sdk/ '
            'without its build state',
        'parent: copying the generated models into ${temporary.path}/model/',
        'parent: running tools/birthday-card.sh ${temporary.path}/template in '
            '$here',
        'parent: running tools/oracle.sh in $here',
        'parent: copying ${commandLine.path} into '
            '${temporary.path}/command-line',
        'parent: running tools/answers.sh in $here',
        'parent: copying ${answers.path} into ${temporary.path}/answers',
        ...copiesSaid(temporary),
        'parent: renamed ${temporary.path} to ${finished.path}, and making '
            'it read-only',
        'parent: built ${finished.path}',
      ]);
      expect(shell.ran.map((each) => (each.command, each.directory.path)), [
        ('$here/tools/build-android.sh --keep-bindings', here),
        ('$here/tools/build-xcframework.sh --keep-bindings', here),
        (
          '$here/android/sdk/gradlew --no-daemon '
              '-Pkotlin.compiler.execution.strategy=in-process '
              '--warning-mode=fail --console=plain '
              'publishReleasePublicationToLocalProofRepository '
              '-Pcraftbridge.version=0.1.0-pin.$short '
              '-Pcraftbridge.localRepo=${temporary.path}/maven',
          '$here/android/sdk',
        ),
        (
          'rsync -a --exclude .build --exclude .swiftpm $here/ios/sdk/ '
              '${temporary.path}/ios/sdk/',
          here,
        ),
        (
          'rsync -a $here/$_facade $here/$_surface ${temporary.path}/model/',
          here,
        ),
        ('$here/tools/birthday-card.sh ${temporary.path}/template', here),
        ('rsync -a ${commandLine.path} ${temporary.path}/command-line/', here),
        ('rsync -a ${answers.path} ${temporary.path}/answers/', here),
        for (final copy in copiesRun(here, temporary)) (copy, here),
        ('chmod -R a-w ${finished.path}', parents.path),
      ]);
      // The scripts that build the engine's command line and the host command
      // line of the SDKs' answers answer by printing where each is, so each is
      // asked for what it prints.
      expect(
        shell.captured
            .map((each) => each.command)
            .where((command) => command.contains('/tools/')),
        ['$here/tools/oracle.sh ', '$here/tools/answers.sh '],
      );
      // The parent's tools are handed the JDK and the SDK Flutter builds
      // with; the machine's own tools are handed nothing.
      expect(shell.ran.map((each) => each.environment), [
        for (var count = 0; count < 3; count++)
          {'JAVA_HOME': jdk, 'ANDROID_HOME': sdk.path},
        for (var count = 0; count < 9; count++) null,
      ]);
      expect(
        lockSaid,
        '{"commit":"$commit","process":$pid,"checkout":"$here"}\n',
        reason:
            'the lock is held while the tools run, and says which build '
            'holds it and where that build works',
      );

      String at(String file) => p.join(finished.path, file);
      expect(File(at('maven/io/core.pom')).readAsStringSync(), '<pom/>');
      expect(File(at(builtParentBirthdayCard)).readAsStringSync(), '<card>');
      expect(
        File(at(builtParentCommandLine)).readAsBytesSync(),
        commandLine.readAsBytesSync(),
        reason: 'the command line is carried byte for byte',
      );
      expect(
        File(at(builtParentCommandLine)).statSync().mode & 0x40,
        isNot(0),
        reason: 'and stays a program',
      );
      expect(
        File(at(builtParentAnswers)).readAsBytesSync(),
        answers.readAsBytesSync(),
        reason: 'the host command line of the answers is carried byte for byte',
      );
      expect(
        File(at(builtParentAnswers)).statSync().mode & 0x40,
        isNot(0),
        reason: 'and stays a program',
      );
      expect(File(at('ios/sdk/Package.swift')).existsSync(), isTrue);
      expect(Directory(at('ios/sdk/.build')).existsSync(), isFalse);
      expect(Directory(at('ios/sdk/.swiftpm')).existsSync(), isFalse);
      for (final (name, path) in [
        ('facade-model.json', _facade),
        ('api-surface.json', _surface),
      ]) {
        expect(
          File(at('model/$name')).readAsBytesSync(),
          File(p.join(here, path)).readAsBytesSync(),
          reason: 'a model is carried byte for byte',
        );
      }
      expect(
        Directory(finished.path).listSync().map((e) => p.basename(e.path)),
        unorderedEquals([
          'maven',
          'ios',
          'model',
          'template',
          'command-line',
          'answers',
          'conformance',
        ]),
      );
      expectReadOnly(finished);
      expect(parents.listSync().map((e) => p.basename(e.path)), [short]);
    });

    test('compiles Kotlin inside the build\'s own JVM, so no Kotlin daemon '
        'outlives the build to finish a compile in the checkout after the '
        'build has given its lock back', () async {
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      final published = shell.ran
          .where(
            (each) => each.command.contains(
              'publishReleasePublicationToLocalProofRepository',
            ),
          )
          .single;
      expect(
        published.command,
        contains('-Pkotlin.compiler.execution.strategy=in-process'),
        reason:
            'a Kotlin daemon is no process of this build: it outlives the '
            'build that started it, and neither this build nor a later '
            'one may end another build\'s processes; compiling in process '
            'is what leaves nothing of the publish task outside the '
            'process the build ends',
      );
    });

    test('holds the corpus file and each fixture of the checkout byte for '
        'byte, and nothing else of the folder they lie in', () async {
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      expectCorpusOf(checkout.root, finished);
    });

    test(
      'makes the folder the copy of the corpus runs into, so no step of '
      'the build leans on what the copy command makes of its place',
      () async {
        // The corpus copy answers here without running, so it makes nothing
        // of its own: the folder the corpus file stands in stands because the
        // step that copies the corpus made it, and the build leans on no
        // rsync, which differ on what they make along the way to a place,
        // to make that folder for it.
        shell = machine(
          scriptedToo: (executable, arguments) =>
              executable == 'rsync' &&
              arguments.contains('$here/$builtParentCorpus'),
          tool: (executable, _) => executable == 'rsync' ? 0 : null,
        );
        expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
        expect(
          Directory(p.joinAll([finished.path, ...corpusFolder.split('/')]))
              .existsSync(),
          isTrue,
          reason: 'the copy of the corpus goes into a folder the step made',
        );
      },
    );

    test('takes the commit and the checkout by any path that names '
        'them', () async {
      // Each tool runs in a folder of its own, so a path handed to one must
      // not depend on where it runs.
      final relative = {parentsVariable: p.relative(parents.path)};
      expect(
        await build([
          commit,
          '--checkout',
          p.relative(here),
        ], machineEnvironment: relative),
        0,
        reason: said.join('\n'),
      );
      expect(
        shell.ran.map((each) => each.command),
        contains(contains('-Pcraftbridge.localRepo=${temporary.path}/maven')),
      );
      expect(shell.ran.first.command, startsWith('$here/tools/'));
      expect(
        File(p.join(finished.path, 'maven/io/core.pom')).existsSync(),
        isTrue,
      );
    });

    test('does nothing a second time, and says so', () async {
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      shell = machine();
      expect(await build(['--checkout', here]), 0);
      expect(said, [
        'parent: ${finished.path} is built already: a built parent never '
            'changes, so nothing is done.',
      ]);
      expect(shell.ran, isEmpty);
      expect(shell.asked, isEmpty);
      expect(shell.captured, isEmpty);
    });

    test('does nothing, and says so, when another build finished the parent '
        'after this one first looked for it', () async {
      // The other build ends, and gives the lock back, while this one asks
      // Flutter for its tools: after it looked for the parent, before it
      // takes the lock.
      final theirs = File(p.join(finished.path, 'maven', 'theirs'));
      var answers = 0;
      shell = machine(
        heard: (command) {
          if (command == 'flutter config --machine' && ++answers == 2) {
            theirs
              ..parent.createSync(recursive: true)
              ..writeAsStringSync('built by the other');
            holdEveryPart(finished);
          }
        },
      );
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      expect(said, [
        'parent: ${finished.path} is built already: a built parent never '
            'changes, so nothing is done.',
      ]);
      expect(shell.ran, isEmpty);
      expect(theirs.readAsStringSync(), 'built by the other');
      expect(temporary.existsSync(), isFalse);
      expect(buildLockIn(parents.path).existsSync(), isFalse);
    });

    for (final (what, named) in [
      ('build-android.sh', 'tools/build-android.sh'),
      ('build-xcframework.sh', 'tools/build-xcframework.sh'),
      ('gradlew', 'the publish task'),
    ]) {
      test('leaves nothing under the final name when $named fails, and '
          'points at the parent\'s own doctor', () async {
        shell = machine(
          tool: (executable, _) => executable.endsWith(what) ? 3 : null,
        );
        expect(await build(['--checkout', here]), 1);
        expect(
          said.last,
          'parent: $named failed with exit 3: $_nothingStands What the '
          'parent\'s build needs of a machine, its own doctor names with '
          'each fix: "$here/tools/doctor.sh"',
        );
        expect(
          shell.ran.last.command,
          contains(what),
          reason: 'it stops there',
        );
        expectNothingStands();
      });
    }

    test('leaves nothing under the final name when a copy fails', () async {
      for (final (failing, named) in [
        ('.swiftpm', 'the copy of ios/sdk'),
        ('facade-model.json', 'the copy of the generated models'),
      ]) {
        shell = machine(
          real: {'git', 'chmod'},
          tool: (executable, arguments) =>
              executable == 'rsync' && arguments.join(' ').contains(failing)
              ? 23
              : null,
        );
        expect(await build(['--checkout', here]), 1);
        expect(
          said.last,
          'parent: $named failed with exit 23: $_nothingStands',
        );
        expectNothingStands();
      }
    });

    test('says so when a tool cannot start, and leaves nothing', () async {
      shell = machine(
        tool: (executable, arguments) => executable.endsWith('xcframework.sh')
            ? throw ProcessException(
                executable,
                arguments,
                'Permission denied',
                13,
              )
            : null,
      );
      expect(await build(['--checkout', here]), 1);
      expect(
        said.last,
        startsWith(
          'parent: tools/build-xcframework.sh could not start: Permission '
          'denied: $_nothingStands',
        ),
      );
      expectNothingStands();
    });

    test('stops when interrupted, once the running tool has ended, and '
        'leaves nothing', () async {
      final interrupts = StreamController<void>(sync: true);
      closeAfterTheTest(interrupts);
      shell = machine(
        tool: (executable, _) {
          if (!executable.endsWith('build-android.sh')) return null;
          // Ctrl-C reaches the tool and the command alike: the tool dies of
          // the signal, and the command hears of it.
          interrupts.add(null);
          return -2;
        },
      );
      expect(
        await build(['--checkout', here], interrupts: interrupts.stream),
        1,
      );
      expect(said.skip(1), [
        'parent: interrupted: stopping as soon as the tool that is running '
            'has ended.',
        'parent: interrupted while tools/build-android.sh ran: '
            '$_nothingStands',
      ]);
      expect(built(), ['$here/tools/build-android.sh --keep-bindings']);
      expect(interrupts.hasListener, isFalse, reason: 'the watch is ended');
      expectNothingStands();
    });

    test('starts no tool once interrupted, and leaves nothing', () async {
      // The interrupt is waiting when the build begins: it is heard while
      // git is asked about the checkout, before any tool of the build runs.
      final interrupts = StreamController<void>()..add(null);
      closeAfterTheTest(interrupts);
      expect(
        await build(['--checkout', here], interrupts: interrupts.stream),
        1,
      );
      expect(said, [
        'parent: interrupted: stopping as soon as the tool that is running '
            'has ended.',
        'parent: interrupted before tools/build-android.sh started: '
            '$_nothingStands',
      ]);
      expect(built(), isEmpty);
      expectNothingStands();
    });

    // A termination — SIGTERM or SIGHUP — does not reach the tool of its
    // own, so the command ends that tool itself at each event. Whatever
    // step a build is in, the half is removed and the lock given back,
    // exactly as an interrupt leaves nothing; each test here stands for
    // the signal of its step, however it came.
    test('ends when a termination has already come when the build begins, '
        'starting no tool and leaving nothing', () async {
      final terminations = StreamController<void>()..add(null);
      closeAfterTheTest(terminations);
      expect(
        await build(['--checkout', here], terminations: terminations.stream),
        1,
      );
      expect(said, [
        _terminated,
        'parent: terminated as git rev-parse --show-toplevel was asked: '
            'nothing was built.',
      ]);
      expect(
        shell.asked.where((each) => each.command.startsWith('git ')),
        isEmpty,
        reason: 'no question is asked once the build is stopped',
      );
      expect(built(), isEmpty);
      expect(shell.endings, 1);
      expect(terminations.hasListener, isFalse, reason: 'the watch is ended');
      expectNothingStands();
    });

    test(
      'ends when a termination comes as git is asked about the checkout, '
      'and takes no answer the termination ended for the checkout\'s',
      () async {
        final terminations = StreamController<void>(sync: true);
        closeAfterTheTest(terminations);
        // The termination comes as the second question starts, so the shell
        // ends that question's git as it stands.
        shell = machine(
          system: SystemShell(
            starter:
                (
                  executable,
                  arguments, {
                  workingDirectory,
                  environment,
                  mode = ProcessStartMode.normal,
                }) {
                  if ('$executable ${arguments.join(' ')}' ==
                      'git rev-parse HEAD') {
                    terminations.add(null);
                  }
                  return Process.start(
                    executable,
                    arguments,
                    workingDirectory: workingDirectory,
                    environment: environment,
                    mode: mode,
                  );
                },
          ),
        );
        expect(
          await build(['--checkout', here], terminations: terminations.stream),
          1,
        );
        expect(said, [
          _terminated,
          'parent: terminated as git rev-parse HEAD was asked: nothing was '
              'built.',
        ]);
        expect(built(), isEmpty);
        expect(shell.endings, 1);
        expectNothingStands();
      },
    );

    test('ends mid-native-build when a termination comes, ending the tool '
        'with it and leaving nothing', () async {
      final terminations = StreamController<void>(sync: true);
      closeAfterTheTest(terminations);
      shell = machine(
        tool: (executable, _) {
          if (!executable.endsWith('build-android.sh')) return null;
          // The command ends the running tool, and the tool dies of it.
          terminations.add(null);
          return -9;
        },
      );
      expect(
        await build(['--checkout', here], terminations: terminations.stream),
        1,
        reason: said.join('\n'),
      );
      expect(said.skip(1), [
        _terminated,
        'parent: terminated while tools/build-android.sh ran: '
            '$_nothingStands',
      ]);
      expect(built(), ['$here/tools/build-android.sh --keep-bindings']);
      expect(shell.endings, 1);
      expect(terminations.hasListener, isFalse);
      expectNothingStands();
    });

    test(
      'ends mid-iOS-build when a termination comes, and leaves nothing',
      () async {
        final terminations = StreamController<void>(sync: true);
        closeAfterTheTest(terminations);
        shell = machine(
          tool: (executable, _) {
            if (!executable.endsWith('build-xcframework.sh')) return null;
            terminations.add(null);
            return -9;
          },
        );
        expect(
          await build(['--checkout', here], terminations: terminations.stream),
          1,
          reason: said.join('\n'),
        );
        expect(
          said,
          containsAllInOrder([
            _terminated,
            'parent: terminated while tools/build-xcframework.sh ran: '
                '$_nothingStands',
          ]),
        );
        expect(built(), [
          '$here/tools/build-android.sh --keep-bindings',
          '$here/tools/build-xcframework.sh --keep-bindings',
        ]);
        expect(shell.endings, 1);
        expectNothingStands();
      },
    );

    test(
      'ends mid-publish when a termination comes, and leaves nothing',
      () async {
        final terminations = StreamController<void>(sync: true);
        closeAfterTheTest(terminations);
        shell = machine(
          tool: (executable, _) {
            if (!executable.endsWith('gradlew')) return null;
            terminations.add(null);
            return -9;
          },
        );
        expect(
          await build(['--checkout', here], terminations: terminations.stream),
          1,
          reason: said.join('\n'),
        );
        expect(
          said,
          containsAllInOrder([
            _terminated,
            'parent: terminated while the publish task ran: $_nothingStands',
          ]),
        );
        expect(built().length, 3, reason: 'both scripts and gradlew had run');
        expect(shell.endings, 1);
        expectNothingStands();
      },
    );

    test(
      'ends mid-copy when a termination comes, and leaves nothing',
      () async {
        // rsync is stood in for here too: the copy of the generated models,
        // the build's last writing step, is the second one asked of it.
        var copies = 0;
        final terminations = StreamController<void>(sync: true);
        closeAfterTheTest(terminations);
        shell = machine(
          real: const {'git', 'chmod'},
          tool: (executable, _) {
            if (executable == 'rsync' && ++copies == 2) {
              terminations.add(null);
              return -9;
            }
            return null;
          },
        );
        expect(
          await build(['--checkout', here], terminations: terminations.stream),
          1,
          reason: said.join('\n'),
        );
        expect(
          said,
          containsAllInOrder([
            _terminated,
            'parent: terminated while the copy of the generated models ran: '
                '$_nothingStands',
          ]),
        );
        expect(built().length, 5, reason: 'everything before the copy had run');
        expect(shell.endings, 1);
        expectNothingStands();
      },
    );

    test('keeps the lock, naming the process, when a tool of the build '
        'cannot be ended: no build may start while one is at work', () async {
      final terminations = StreamController<void>(sync: true);
      closeAfterTheTest(terminations);
      shell = machine(
        tool: (executable, _) {
          if (!executable.endsWith('build-android.sh')) return null;
          terminations.add(null);
          return -9;
        },
      )..endingLeaves = const ToolNotEnded(4242);
      final checkout = makeCheckout();
      pin(commit: headOf(checkout));
      expect(
        await build([
          '--checkout',
          checkout.root.path,
        ], terminations: terminations.stream),
        1,
      );
      expect(
        said.last,
        'parent: process 4242 of the stopped tool did not end, so the lock '
        'stays: see it with ps -p 4242, and once it has gone, remove the lock '
        'and run again',
      );
      expect(
        said,
        contains(
          'parent: terminated while tools/build-android.sh ran: $_leftForTool',
        ),
      );
      expect(buildLockIn(parents.path).existsSync(), isTrue);
      expect(
        temporaryParentIn(parents.path, headOf(checkout)).existsSync(),
        isTrue,
        reason: 'what a tool still at work may write in stays with the lock',
      );
    });

    /// A build whose native tool [stuck] will not end, whatever it is sent,
    /// with the termination coming once the tool stands or, with [underWay],
    /// while its start is still under way.
    ///
    /// With [neverStands] its start never answers, and no handle comes.
    Future<void> stoppedWithStuckTool(
      StuckProcess stuck, {
      required bool underWay,
      bool neverStands = false,
    }) async {
      final terminations = StreamController<void>(sync: true);
      closeAfterTheTest(terminations);
      final checkout = makeCheckout();
      final commit = headOf(checkout);
      pin(commit: commit);
      final script = p.join(checkout.root.path, 'tools', 'build-android.sh');
      shell = machine(
        real: {'git', 'rsync', 'chmod', script},
        system: SystemShell(
          endingWait: const Duration(milliseconds: 20),
          endGrace: const Duration(milliseconds: 20),
          starter: startsAs((executable) {
            if (executable != script) return null;
            final stands = Completer<Process>();
            Timer.run(() {
              if (!underWay && !neverStands) stands.complete(stuck);
              terminations.add(null);
              if (underWay && !neverStands) {
                Timer.run(() => stands.complete(stuck));
              }
            });
            return stands.future;
          }),
        ),
      );
      expect(
        await build(
          ['--checkout', checkout.root.path],
          terminations: terminations.stream,
        ).timeout(const Duration(seconds: 20)),
        1,
      );
      expect(
        stuck.signals,
        neverStands ? isEmpty : [ProcessSignal.sigterm, ProcessSignal.sigkill],
      );
      expect(
        said,
        containsAllInOrder([
          _terminated,
          if (neverStands)
            'parent: tools/build-android.sh could not start: its start did '
                'not answer within 20 ms of the run being stopped, and is no '
                'longer waited for: the temporary folder is left, as a tool that '
                'did not end may still write in it, and nothing stands under '
                'the final name; the checkout keeps its build state, so a rerun '
                'takes up where this one stopped.'
          else
            'parent: terminated while tools/build-android.sh ran: '
                '$_leftForTool',
          if (neverStands)
            'parent: the start of a tool of the stopped build did not answer '
                'in time, so it may be at work: the lock stays, and the run it '
                'refuses is told how to see whether one is'
          else
            'parent: process ${stuck.pid} of the stopped tool did not end, so '
                'the lock stays: see it with ps -p ${stuck.pid}, and once it '
                'has gone, remove the lock and run again',
        ]),
      );
      expect(buildLockIn(parents.path).existsSync(), isTrue);
      expect(temporaryParentIn(parents.path, commit).existsSync(), isTrue);
      expect(builtParentIn(parents.path, commit).existsSync(), isFalse);
    }

    test('stops waiting for a tool that will not end, names it, and leaves '
        'the lock and what it half wrote', () async {
      await stoppedWithStuckTool(StuckProcess(), underWay: false);
    });

    test('names a tool that will not end whose start was under way when the '
        'termination came, and keeps the lock for it', () async {
      await stoppedWithStuckTool(StuckProcess(), underWay: true);
    });

    test('names a tool whose start never answered when the termination came, '
        'stops waiting for it, and keeps the lock', () async {
      await stoppedWithStuckTool(
        StuckProcess(),
        underWay: true,
        neverStands: true,
      );
    });

    test('lets the step that seals a complete parent finish when a '
        'termination comes during it: the parent stands whole', () async {
      final terminations = StreamController<void>(sync: true);
      closeAfterTheTest(terminations);
      shell = machine(
        real: const {'git', 'rsync'},
        tool: (executable, arguments) {
          if (executable != 'chmod') return null;
          terminations.add(null);
          return Process.runSync(executable, arguments).exitCode;
        },
      );
      final checkout = makeCheckout();
      final commit = headOf(checkout);
      pin(commit: commit);
      expect(
        await build([
          '--checkout',
          checkout.root.path,
        ], terminations: terminations.stream),
        0,
        reason: said.join('\n'),
      );
      expect(
        said,
        contains(
          'parent: terminated: the parent is complete, and the step that '
          'makes it read-only finishes first.',
        ),
      );
      expect(shell.endings, 0);
      expectReadOnly(builtParentIn(parents.path, commit));
      expect(buildLockIn(parents.path).existsSync(), isFalse);
    });

    test('finishes a parent already complete when interrupted while it is '
        'sealed', () async {
      final interrupts = StreamController<void>(sync: true);
      closeAfterTheTest(interrupts);
      shell = machine(
        real: {'git', 'rsync'},
        tool: (executable, _) {
          if (executable == 'chmod') interrupts.add(null);
          return null;
        },
      );
      expect(
        await build(['--checkout', here], interrupts: interrupts.stream),
        0,
        reason: said.join('\n'),
      );
      expect(said.last, 'parent: built ${finished.path}');
    });

    test('names a parent it could not seal, with the line that seals '
        'it', () async {
      shell = machine(
        real: {'git', 'rsync'},
        tool: (executable, _) => executable == 'chmod' ? 1 : null,
      );
      expect(await build(['--checkout', here]), 1);
      expect(
        said.last,
        'parent: chmod failed with exit 1: ${finished.path} is complete under '
        'its final name but not read-only; make it so by hand: chmod -R a-w '
        '"${finished.path}"',
      );
      expect(buildLockIn(parents.path).existsSync(), isFalse);
    });

    test('names and replaces the temporary folder a killed run left '
        'behind', () async {
      File(p.join(temporary.path, 'maven', 'half'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('x');
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      expect(
        said.first,
        'parent: removing the temporary folder a killed run left behind: '
        '${temporary.path}',
      );
      expect(
        File(p.join(finished.path, 'maven', 'half')).existsSync(),
        isFalse,
        reason: 'nothing of the killed run is in the built parent',
      );
    });

    test('says what became of a temporary folder it could not remove, as on '
        'a file system that refuses', () async {
      // The stand-in for the first tool takes the write permission from the
      // temporary folder, so a later copy fails, and so does the removal.
      shell = machine(
        tool: (executable, _) {
          if (executable.endsWith('build-android.sh')) {
            Process.runSync('chmod', ['a-w', temporary.path]);
          }
          return executable.endsWith('gradlew') ? 0 : null;
        },
      );
      expect(await build(['--checkout', here]), 1);
      expect(
        said.last,
        allOf(
          startsWith(
            'parent: the copy of the generated models failed with exit ',
          ),
          contains(
            ': the temporary folder could not be removed (Deletion failed '
            '${temporary.path}',
          ),
          endsWith(
            ') and is left for the next run to remove, and nothing stands '
            'under the final name; the checkout keeps its build state, so a '
            'rerun takes up where this one stopped.',
          ),
        ),
      );
      expect(finished.existsSync(), isFalse);
      expect(buildLockIn(parents.path).existsSync(), isFalse);
    });

    test('says what the file system refused, as a full disk would, with '
        'the path and the system\'s own words', () async {
      // A file where the temporary folder goes: the folder cannot be made.
      parents.createSync();
      File(temporary.path).writeAsStringSync('in the way');
      expect(await build(['--checkout', here]), 1);
      expect(said, [
        'parent: Creation failed ${temporary.path} (Not a directory): '
            'nothing stands under the final name.',
      ]);
      expect(built(), isEmpty);
      expect(finished.existsSync(), isFalse);
      expect(buildLockIn(parents.path).existsSync(), isFalse);
    });
  });

  group('a parent built before it held every part the command makes,', () {
    late TestTree checkout;
    late String commit;
    late Directory finished;
    late Directory scratch;
    late String here;
    late String all;

    /// Makes the built parent as an older build left it, holding [parts] of
    /// the parts the command makes, and read-only.
    void builtBefore([List<String> parts = const []]) {
      File(p.join(finished.path, 'maven', 'io', 'core.pom'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('<pom/>');
      File(p.join(finished.path, 'model', 'api-surface.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{"pin": "e"}');
      for (final part in parts) {
        File(p.joinAll([finished.path, ...part.split('/')]))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('the older part');
      }
      Process.runSync('chmod', ['-R', 'a-w', finished.path]);
    }

    void expectUntouched() {
      expectReadOnly(finished);
      expect(scratch.existsSync(), isFalse);
      expect(buildLockIn(parents.path).existsSync(), isFalse);
    }

    setUp(() {
      checkout = makeCheckout();
      commit = headOf(checkout);
      pin(commit: commit);
      finished = builtParentIn(parents.path, commit);
      scratch = temporaryPartsIn(parents.path, commit);
      here = checkout.root.path;
      all = builtParentMadeParts.map((made) => made.part).join(' and ');
    });

    test('is added to, by the parent\'s own scripts, in a folder of its own '
        'moved in whole, and is read-only again, with no library built '
        'and no JDK or SDK asked for', () async {
      builtBefore();
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      expect(said, [
        'parent: ${finished.path} was built before the command made $all: '
            'adding it',
        'parent: running tools/birthday-card.sh ${scratch.path}/template in '
            '$here',
        'parent: running tools/oracle.sh in $here',
        'parent: copying ${commandLine.path} into ${scratch.path}/command-line',
        'parent: running tools/answers.sh in $here',
        'parent: copying ${answers.path} into ${scratch.path}/answers',
        ...copiesSaid(scratch),
        'parent: making ${finished.path} writable to add $all',
        'parent: copying everything but $all into ${finished.path}',
        'parent: copying $builtParentBirthdayCard into ${finished.path}',
        'parent: copying $builtParentCommandLine into ${finished.path}',
        'parent: copying $builtParentAnswers into ${finished.path}',
        for (final part in copiedParts)
          'parent: copying $part into ${finished.path}',
        'parent: making ${finished.path} read-only again',
        'parent: the folder of parts is removed.',
        'parent: added $all to ${finished.path}',
      ]);
      expect(shell.ran.map((each) => (each.command, each.directory.path)), [
        ('$here/tools/birthday-card.sh ${scratch.path}/template', here),
        ('rsync -a ${commandLine.path} ${scratch.path}/command-line/', here),
        ('rsync -a ${answers.path} ${scratch.path}/answers/', here),
        for (final copy in copiesRun(here, scratch)) (copy, here),
        ('chmod -R u+w ${finished.path}', parents.path),
        (
          'rsync -a --exclude $builtParentBirthdayCard '
              '--exclude $builtParentCommandLine '
              '--exclude $builtParentAnswers '
              '${copiedParts.map((part) => '--exclude $part ').join()}'
              '${scratch.path}/ ${finished.path}/',
          parents.path,
        ),
        (
          'rsync -a ${scratch.path}/template/Birthday Card.ectemplate '
              '${finished.path}/template/',
          parents.path,
        ),
        (
          'rsync -a ${scratch.path}/command-line/effectcraft-cli '
              '${finished.path}/command-line/',
          parents.path,
        ),
        (
          'rsync -a ${scratch.path}/$builtParentAnswers '
              '${finished.path}/answers/',
          parents.path,
        ),
        for (final part in copiedParts)
          (
            'rsync -a ${scratch.path}/$part '
                '${finished.path}/${p.url.dirname(part)}/',
            parents.path,
          ),
        ('chmod -R a-w ${finished.path}', parents.path),
      ]);
      expect(
        shell.asked.where((each) => each.command.startsWith('flutter')),
        isEmpty,
        reason: 'no JDK and no SDK are looked for',
      );
      expect(
        shell.captured.where((each) => each.command.endsWith('java -version')),
        isEmpty,
      );
      String at(String part) =>
          File(p.joinAll([finished.path, ...part.split('/')]))
              .readAsStringSync();
      expect(at(builtParentBirthdayCard), '<card>');
      expect(at(builtParentCommandLine), commandLine.readAsStringSync());
      expect(at(builtParentAnswers), answers.readAsStringSync());
      expect(
        File(p.join(finished.path, 'maven', 'io', 'core.pom'))
            .readAsStringSync(),
        '<pom/>',
        reason: 'what the parent held is as it was',
      );
      expect(
        finished.listSync().map((each) => p.basename(each.path)),
        unorderedEquals([
          'maven',
          'model',
          'template',
          'command-line',
          'answers',
          'conformance',
        ]),
      );
      expectUntouched();
      expect(parents.listSync().map((e) => p.basename(e.path)), [
        commit.substring(0, 12),
      ]);
    });

    test('adds only the part it lacks, and leaves the part it holds as it '
        'is', () async {
      builtBefore([
        builtParentBirthdayCard,
        builtParentAnswers,
        ...copiedParts,
      ]);
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      expect(
        said.first,
        'parent: ${finished.path} was built before the command made '
        '$builtParentCommandLine: adding it',
      );
      expect(
        shell.ran.map((each) => each.command),
        isNot(contains(contains('birthday-card.sh'))),
      );
      expect(
        File(p.join(finished.path, builtParentBirthdayCard)).readAsStringSync(),
        'the older part',
      );
      expect(
        File(p.join(finished.path, builtParentCommandLine)).existsSync(),
        isTrue,
      );
      expectUntouched();
    });

    test('adds only what it copies from the checkout, byte for byte, and '
        'leaves the parts it holds as they are', () async {
      builtBefore([
        builtParentBirthdayCard,
        builtParentCommandLine,
        builtParentAnswers,
      ]);
      final copied = copiedParts.join(' and ');
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      expect(said, [
        'parent: ${finished.path} was built before the command made '
            '$copied: adding it',
        ...copiesSaid(scratch),
        'parent: making ${finished.path} writable to add $copied',
        'parent: copying everything but $copied into ${finished.path}',
        for (final part in copiedParts)
          'parent: copying $part into ${finished.path}',
        'parent: making ${finished.path} read-only again',
        'parent: the folder of parts is removed.',
        'parent: added $copied to ${finished.path}',
      ]);
      expect(shell.ran.map((each) => each.command), [
        ...copiesRun(here, scratch),
        'chmod -R u+w ${finished.path}',
        'rsync -a ${copiedParts.map((part) => '--exclude $part ').join()}'
            '${scratch.path}/ ${finished.path}/',
        for (final part in copiedParts)
          'rsync -a ${scratch.path}/$part '
              '${finished.path}/${p.url.dirname(part)}/',
        'chmod -R a-w ${finished.path}',
      ]);
      expectCorpusOf(checkout.root, finished);
      for (final part in [
        builtParentBirthdayCard,
        builtParentCommandLine,
        builtParentAnswers,
      ]) {
        expect(
          File(p.joinAll([finished.path, ...part.split('/')]))
              .readAsStringSync(),
          'the older part',
          reason: 'what the parent held is as it was',
        );
      }
      expectUntouched();
    });

    test('holds no part half in when the copy into the parent ends midway: '
        'the file a part is weighed by goes in last, and the run after finds '
        'the part lacking still and makes it whole', () async {
      builtBefore([
        builtParentBirthdayCard,
        builtParentCommandLine,
        builtParentAnswers,
      ]);
      final copied = copiedParts.join(' and ');
      // A folder standing where a fixture belongs ends the copy of the
      // folders past the corpus file: rsync lays that file down before the
      // folder of fixtures beside it, so the single copy would end with the
      // part's file standing above fixtures that never were. The file goes
      // in last of all instead, and what such a run leaves is a parent
      // holding none of the part.
      Process.runSync('chmod', ['-R', 'u+w', finished.path]);
      final blocked = p.joinAll([
        finished.path,
        ...builtParentCorpusFixtures.split('/'),
        'a.json',
      ]);
      File(p.join(blocked, 'holds the folder')).createSync(recursive: true);
      expect(await build(['--checkout', here]), 1, reason: said.join('\n'));
      expect(
        said.last,
        'parent: the copy of the parts failed with exit 23: '
        '${finished.path} may hold only some of $copied; '
        'run the command again, and make it read-only by hand if it is '
        'not: chmod -R a-w "${finished.path}"',
      );
      for (final part in copiedParts) {
        expect(
          File(p.joinAll([finished.path, ...part.split('/')])).existsSync(),
          isFalse,
          reason:
              'the copy that ended midway left no part standing on its '
              'file alone: $part',
        );
      }
      // Take the block away and run again: the part was never stood, so the
      // run after finds it lacking still, and ends with the whole part.
      Process.runSync('chmod', ['-R', 'u+w', finished.path]);
      Directory(blocked).deleteSync(recursive: true);
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      expect(
        said,
        contains(
          'parent: ${finished.path} was built before the command made '
          '$copied: adding it',
        ),
      );
      expectCorpusOf(checkout.root, finished);
      expectUntouched();
    });

    test('is left as it is when the run is asked to add nothing, as a move of '
        'a pin asks', () async {
      builtBefore();
      expect(await build(['--checkout', here], addMissingParts: false), 0);
      expect(said, [
        'parent: ${finished.path} is built already: a built parent never '
            'changes, so nothing is done.',
      ]);
      expect(shell.ran, isEmpty);
      expect(
        File(p.join(finished.path, builtParentBirthdayCard)).existsSync(),
        isFalse,
      );
      expectUntouched();
    });

    test('is left as it is when a script fails, and the folder of parts goes, '
        'pointing at the parent\'s own doctor', () async {
      builtBefore();
      shell = machine(
        tool: (executable, _) =>
            executable.endsWith('birthday-card.sh') ? 3 : null,
      );
      expect(await build(['--checkout', here]), 1);
      expect(
        said.last,
        'parent: tools/birthday-card.sh failed with exit 3: the folder of '
        'parts is removed; ${finished.path} is as it was. What the parent\'s '
        'build needs of a machine, its own doctor names with each fix: '
        '"$here/tools/doctor.sh"',
      );
      expect(
        File(p.join(finished.path, builtParentCommandLine)).existsSync(),
        isFalse,
      );
      expect(shell.ran.map((each) => each.command), [
        '$here/tools/birthday-card.sh ${scratch.path}/template',
      ]);
      expectUntouched();
    });

    for (final (script, part) in [
      ('oracle.sh', builtParentCommandLine),
      ('answers.sh', builtParentAnswers),
    ]) {
      final program = p.basename(part);
      RecordingShell printing(RunResult prints) => script == 'oracle.sh'
          ? machine(oraclePrints: (_) => prints)
          : machine(answersPrints: (_) => prints);
      for (final (what, prints, failure) in [
        (
          'a path that stands for no file',
          RunResult(0, '/nowhere/$program\n', ''),
          'tools/$script printed no program that stands: /nowhere/$program',
        ),
        (
          'nothing',
          RunResult(0, '\n', ''),
          'tools/$script printed no program that stands: nothing',
        ),
        (
          'a failure',
          RunResult(1, '', 'could not compile\nthe engine\n'),
          'tools/$script failed with exit 1',
        ),
      ]) {
        test('is left as it is when tools/$script, which builds a program it '
            'holds, prints $what', () async {
          builtBefore();
          shell = printing(prints);
          expect(await build(['--checkout', here]), 1);
          expect(said, contains(startsWith('parent: $failure: ')));
          if (prints.exitCode != 0) {
            expect(
              said,
              containsAllInOrder([
                'parent:   could not compile',
                'parent:   the engine',
              ]),
              reason: 'what the script said of its failure is said',
            );
          }
          expect(File(p.join(finished.path, part)).existsSync(), isFalse);
          expectUntouched();
        });
      }

      test('is left as it is when the program tools/$script prints is not '
          'the one a built parent holds', () async {
        builtBefore();
        final other = File(p.join(sandbox.path, 'engine', 'other-program'))
          ..writeAsStringSync('x');
        shell = printing(RunResult(0, '${other.path}\n', ''));
        expect(await build(['--checkout', here]), 1);
        expect(
          said,
          contains(
            startsWith(
              'parent: tools/$script built other-program, where a built '
              'parent holds $program: ',
            ),
          ),
        );
        expectUntouched();
      });
    }

    test('seals the parent again, and says what may be missing, when the '
        'copy in fails', () async {
      builtBefore();
      shell = machine(
        real: const {'git', 'chmod'},
        tool: (executable, arguments) =>
            executable == 'rsync' &&
                arguments.last.endsWith('/${p.basename(finished.path)}/')
            ? 23
            : null,
      );
      expect(await build(['--checkout', here]), 1);
      expect(
        said.last,
        'parent: the copy of the parts failed with exit 23: ${finished.path} '
        'may hold only some of $all; run the command again, and make it '
        'read-only by hand if it is not: chmod -R a-w "${finished.path}"',
      );
      expect(shell.ran.last.command, 'chmod -R a-w ${finished.path}');
      expectReadOnly(finished);
      expect(buildLockIn(parents.path).existsSync(), isFalse);
    });

    test('removes the folder of parts a killed run left, before it makes '
        'them', () async {
      builtBefore();
      File(p.join(scratch.path, 'template', 'stale'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('half');
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      expect(
        said.first,
        'parent: removing the folder of parts a killed run left behind: '
        '${scratch.path}',
      );
      expect(
        File(p.join(finished.path, 'template', 'stale')).existsSync(),
        isFalse,
      );
    });

    test('is added to only once: a parent that holds every part is built '
        'already', () async {
      builtBefore();
      expect(await build(['--checkout', here]), 0, reason: said.join('\n'));
      shell = machine();
      expect(await build(['--checkout', here]), 0);
      expect(said, [
        'parent: ${finished.path} is built already: a built parent never '
            'changes, so nothing is done.',
      ]);
      expect(shell.ran, isEmpty);
    });

    test('is refused, naming the script, when the commit\'s checkout has '
        'none of the scripts that make the parts, and stays as it is', () async {
      final bare = makeCheckout(cardScript: false);
      pin(commit: headOf(bare));
      final bareFinished = builtParentIn(parents.path, headOf(bare));
      File(p.join(bareFinished.path, 'maven', 'io', 'core.pom'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('<pom/>');
      Process.runSync('chmod', ['-R', 'a-w', bareFinished.path]);
      expect(await build(['--checkout', bare.root.path]), 1);
      expect(said, [
        'parent: the checkout at ${headOf(bare)} has no tools/birthday-card.sh: '
            '${bare.root.path} gives no way to make a part a built parent '
            'holds; name a commit that has it.',
      ]);
      expect(shell.ran, isEmpty);
      expectReadOnly(bareFinished);
    });
  });

  group('what a built parent holds beyond its libraries and models', () {
    test('is named once, by the path each has in the built parent', () {
      expect(builtParentMadeParts, [
        (
          part: 'template/Birthday Card.ectemplate',
          what: 'Birthday Card template',
        ),
        (part: 'command-line/effectcraft-cli', what: "engine's command line"),
        (
          part: 'answers/craftbridge-effects-conformance',
          what: "host command line of the SDKs' answers",
        ),
        (part: 'conformance/effects/corpus.toml', what: 'conformance corpus'),
        (
          part: 'conformance/effects/runner-rules.toml',
          what: "file of the corpus's rules",
        ),
        (
          part: 'conformance/effects/figures/generated/pin-figures.json',
          what: "file of the corpus's figures",
        ),
      ]);
    });

    for (final (part, words) in [
      (builtParentCommandLine, "engine's command line"),
      (builtParentAnswers, "host command line of the SDKs' answers"),
      (builtParentCorpus, 'conformance corpus'),
      (builtParentCorpusRules, "file of the corpus's rules"),
      (builtParentCorpusFigures, "file of the corpus's figures"),
    ]) {
      test('is asked of a built parent through the pin, which refuses one '
          'built before the part was made, by name and with the command that '
          'adds it: $words', () {
        final built = Directory.systemTemp.createTempSync('built-');
        addTearDown(() => built.deleteSync(recursive: true));
        const commit = 'b4d84897331f4d8628e674c1a1e644924f28862a';
        final pinned = Parent(
          file: File('parent.yaml'),
          repository: 'r',
          commit: commit,
          version: '0.1.0',
        );
        final refused = throwsA(
          isA<PinRefusal>().having(
            (refusal) => refusal.message,
            'message',
            'the built parent in ${built.path} holds no $words ($part): it '
                'was built before the command made one, and the command adds '
                'it to a parent built before: '
                'dart run craft_gate:parent build $commit',
          ),
        );
        expect(() => pinned.madePart(built, part), refused);
        // A folder of the part's name is no part: the file is what is read.
        Directory(p.dirname(p.join(built.path, part)))
            .createSync(recursive: true);
        expect(() => pinned.madePart(built, part), refused);
        File(p.joinAll([built.path, ...part.split('/')]))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('x');
        expect(
          pinned.madePart(built, part).path,
          p.joinAll([built.path, ...part.split('/')]),
        );
      });
    }

    group('the engine commit of a built parent', () {
      late Directory built;
      setUp(() {
        built = Directory.systemTemp.createTempSync('built-');
        Directory(p.join(built.path, builtParentModels)).createSync();
      });
      tearDown(() => built.deleteSync(recursive: true));
      File surface() =>
          File(p.join(built.path, builtParentModels, 'api-surface.json'));

      test('is the pin of its API surface', () {
        surface().writeAsStringSync('{"pin": "feedface", "other": 1}');
        expect(engineCommitIn(built), 'feedface');
      });

      for (final (what, text) in [
        ('no pin', '{"other": 1}'),
        ('an empty pin', '{"pin": ""}'),
        ('a pin that is no text', '{"pin": 4}'),
        ('no JSON', 'pin'),
      ]) {
        test('is refused, naming the file, for $what', () {
          surface().writeAsStringSync(text);
          expect(
            () => engineCommitIn(built),
            throwsA(
              isA<PinRefusal>().having(
                (refusal) => refusal.message,
                'message',
                '${surface().path} names no engine commit under `pin`',
              ),
            ),
          );
        });
      }

      test('is refused, naming the file, for a surface that is not there', () {
        expect(() => engineCommitIn(built), throwsA(isA<PinRefusal>()));
      });
    });
  });

  test('the corpus is held to its bytes, so a file a decoder would read '
      'as the same text is told apart', () {
    final scratch = Directory.systemTemp.createTempSync('corpus-bytes');
    addTearDown(() => scratch.deleteSync(recursive: true));
    Directory side(String name, List<int> corpus) {
      final root = Directory(p.join(scratch.path, name));
      for (final part in copiedParts) {
        File(p.joinAll([root.path, ...part.split('/')]))
          ..createSync(recursive: true)
          ..writeAsBytesSync(corpus);
      }
      Directory(p.joinAll([root.path, ...builtParentCorpusFixtures.split('/')]))
          .createSync(recursive: true);
      return root;
    }

    // The same text, but for a byte-order mark before it on the built side.
    final checkout = side('checkout', [97]);
    final built = side('built', [0xEF, 0xBB, 0xBF, 97]);
    expect(() => expectCorpusOf(checkout, built), throwsA(isA<TestFailure>()));
  });

  group('a termination watched as an end of the run', () {
    // What a test of this group holds never turns on how fast a real process
    // ends. It either gives the shell a handle through the `starter` seam,
    // standing for a tool that ends at the test's say or never — a test with
    // no real process in it is wholly said by that seam and no more — or it
    // ends a real process whose end holds whatever the timing, and says so
    // beside itself: an ending the process answers of its own, waited for by
    // a bound that says when an answer is too late, never raced against a
    // moment.

    // A watch of a signal is only proven by the signal: a test process of
    // its own is started, watches through `parentTerminations`, and is
    // sent the real signal. Were the signal unwatched, the machine's
    // default would end that process outright and nothing would be heard.
    const watcher = '''
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

Future<void> main() async {
  // The watch is in place before the word goes out: the listener too,
  // so a signal from then on is heard, never met by the default.
  final heard = parentTerminations().first;
  stdout.writeln('armed');
  await stdout.flush();
  await heard;
  print('heard');
}
''';

    for (final (name, signal) in [
      ('SIGTERM', ProcessSignal.sigterm),
      ('SIGHUP', ProcessSignal.sighup),
    ]) {
      test('a $name of the machine is heard, not left to the default that '
          'ends the process', () async {
        final script = File(p.join(sandbox.path, 'watch.dart'))
          ..writeAsStringSync(watcher);
        final child = await Process.start('dart', [
          '--packages=${packageConfigFile()}',
          script.path,
        ], workingDirectory: sandbox.path);
        // Wait until the child says the watch is in place — `dart run`
        // takes its time arriving — and only then send the signal. The
        // waits bound endings: the signal goes once the watch stands, and
        // the child then answers its own exit code whenever it gets to it.
        final armed = Completer<void>();
        late final Printed words;
        words = Printed(
          child,
          onWords: () {
            if ('$words'.contains('armed') && !armed.isCompleted) {
              armed.complete();
            }
          },
        );
        await armed.future.timeout(const Duration(seconds: 60));
        child.kill(signal);
        expect(
          await child.exitCode.timeout(const Duration(seconds: 20)),
          0,
          reason:
              'a watched signal ends the child by its own code, not by '
              'the default that ends a process with no word printed',
        );
        await words.whole();
        expect('$words', contains('heard'));
      }, timeout: const Timeout(Duration(minutes: 2)));
    }

    test('a run refused before it builds ends by itself: the watch holds '
        'the program open only while a build listens', () async {
      // Holds whatever the timing: the refusal reaches the exit code of the
      // program's own accord, and the wait only bounds that answer.
      final program = await Process.start('dart', [
        '--packages=${packageConfigFile()}',
        p.join(Directory.current.path, 'bin', 'parent.dart'),
      ], workingDirectory: sandbox.path);
      unawaited(program.stdout.drain<void>());
      unawaited(program.stderr.drain<void>());
      final code = await program.exitCode.timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          program.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
      expect(code, usageError);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a tool whose start was under way when the run was stopped is '
        'ended as soon as it stands', () async {
      // Holds whatever the timing: the stand-in start answers when the test
      // says, and the sleep it then stands for ignores no ask — the default
      // seconds bound its ending, and none of them is the moment it comes.
      final stands = Completer<void>();
      final system = SystemShell(
        starter: startsAs(
          (executable) =>
              stands.future.then((_) => Process.start(executable, ['30'])),
        ),
      );
      final running = system.run('sleep', ['30'], directory: sandbox);
      final ending = system.endRunning();
      stands.complete();
      expect(await ending, isA<ToolGone>());
      final code = await running.timeout(const Duration(seconds: 20));
      expect(code, isNot(0));
    });

    /// A tool that writes to [writes] until something ends it, and ends
    /// itself after [seconds] whatever happens, so no test needs a number to
    /// clean up: with [ignoreTerm] it ignores a request to end, as a tool
    /// that will not stop does. [daemon], when given, is a process the tool
    /// leaves behind at once, writing there for a few seconds and ending by
    /// itself.
    String toolAtWork(
      String writes, {
      bool ignoreTerm = false,
      String? daemon,
      int seconds = 40,
    }) =>
        '#!/bin/sh\n'
        '${ignoreTerm ? "trap '' TERM\n" : ''}'
        '${daemon == null ? '' : '( i=0; while [ \$i -lt 40 ]; do '
                  'echo x >> "$daemon"; sleep 0.1; i=\$((i+1)); done ) '
                  '</dev/null >/dev/null 2>&1 &\n'}'
        'i=0\n'
        'while [ \$i -lt ${seconds * 50} ]; do echo x >> "$writes"; '
        'sleep 0.02; i=\$((i+1)); done\n';

    Future<void> untilWritten(File file) async {
      final deadLine = DateTime.now().add(const Duration(seconds: 60));
      while (!file.existsSync() || file.lengthSync() < 4) {
        if (DateTime.now().isAfter(deadLine)) fail('the tool never wrote');
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    /// Whether [file] has grown over a moment: whatever writes to it is
    /// still at work.
    Future<bool> grows(File file) async {
      final length = file.lengthSync();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      return file.lengthSync() > length;
    }

    /// Runs the Dart program [script] over this package with [words], and
    /// answers its exit code and what it printed, failing past [within].
    Future<({int code, Printed printed})> programRan(
      File script,
      List<String> words, {
      required Duration within,
    }) async {
      final program = await Process.start('dart', [
        '--packages=${packageConfigFile()}',
        script.path,
        ...words,
      ], workingDirectory: sandbox.path);
      final printed = Printed(program);
      final code = await program.exitCode.timeout(within);
      return (code: code, printed: printed);
    }

    File tool(String name, String text) {
      final file = File(p.join(sandbox.path, name))..writeAsStringSync(text);
      Process.runSync('chmod', ['+x', file.path]);
      return file;
    }

    test('the machine\'s tool, once ended, writes nothing more', () async {
      // Holds whatever the timing: the tool traps nothing, so it ends as
      // soon as it is asked, within default seconds that bound that ending;
      // and once the run has answered its exit code the tool is gone, so the
      // window after looks for writing that can no longer be missed.
      final system = SystemShell();
      final writes = File(p.join(sandbox.path, 'writes'));
      final ended = system.run(
        tool('tool.sh', toolAtWork(writes.path)).path,
        const [],
        directory: sandbox,
      );
      await untilWritten(writes);
      expect(await system.endRunning(), isA<ToolGone>());
      expect(await ended.timeout(const Duration(seconds: 30)), isNot(0));
      expect(await grows(writes), isFalse, reason: 'no writing after the end');
    });

    test('a tool that ignores the request to end is killed after it, and '
        'the run is told it has gone', () async {
      // Holds whatever the timing: the tool refuses the ask by design, and
      // nothing refuses the kill — the seconds bound the ask, the kill and
      // the reading of the code the kill makes sure comes; no wait is zero.
      final system = SystemShell(
        endingWait: const Duration(seconds: 1),
        endGrace: const Duration(seconds: 1),
      );
      final writes = File(p.join(sandbox.path, 'writes'));
      final ended = system.run(
        tool('stubborn.sh', toolAtWork(writes.path, ignoreTerm: true)).path,
        const [],
        directory: sandbox,
      );
      await untilWritten(writes);
      expect(await system.endRunning(), isA<ToolGone>());
      // Killed, so no code of its own: the signal that ended it.
      expect(await ended.timeout(const Duration(seconds: 30)), -9);
      expect(await grows(writes), isFalse);
    });

    test('a tool not seen to have gone within the wait is named by its '
        'number, so a lock is kept for it', () async {
      // Whether a real process has ended by the time a zero wait is answered
      // is that process's own speed, which no test may hold: one machine
      // would see the gone and answer ToolGone, another not. So the handle
      // is this test's own stand-in, whose exit can answer nothing at all:
      // no wait, however short, can see it go, and the answer is ToolNotEnded
      // naming the handle's own number on any machine, by construction.
      final stuck = StuckProcess();
      final system = SystemShell(
        endingWait: Duration.zero,
        endGrace: Duration.zero,
        starter: startsAs((_) async => stuck),
      );
      final ended = system.run('tool', const [], directory: sandbox);
      await pumpEventQueue();
      expect(await system.endRunning(), notEnded(stuck));
      // The run stops waiting for the tool too, and answers a failure.
      expect(await ended, isNot(0));
    });

    test('a process the tool left behind, as a daemon is left, is not '
        'reached: the tool is ended and the run goes on', () async {
      // Holds whatever the timing: the tool ends as it is asked, within the
      // default seconds that bound that ending, and what proves the daemon
      // still lives is that it writes — a yes whenever the machine answers,
      // ended afterwards by its own timer and by no one else.
      final system = SystemShell();
      final writes = File(p.join(sandbox.path, 'writes'));
      final daemon = File(p.join(sandbox.path, 'daemon'));
      final ended = system.run(
        tool('left.sh', toolAtWork(writes.path, daemon: daemon.path)).path,
        const [],
        directory: sandbox,
      );
      await untilWritten(writes);
      await untilWritten(daemon);
      expect(await system.endRunning(), isA<ToolGone>());
      expect(await ended.timeout(const Duration(seconds: 30)), isNot(0));
      expect(await grows(writes), isFalse, reason: 'the tool was ended');
      expect(await grows(daemon), isTrue, reason: 'the daemon was no one\'s');
    });

    test('a captured tool that will not end is stopped being waited for, '
        'though its output never closes', () async {
      final stuck = StuckProcess();
      final system = SystemShell(
        endingWait: const Duration(milliseconds: 20),
        endGrace: const Duration(milliseconds: 20),
        starter: startsAs((_) async => stuck),
      );
      final captured = system.capture('tool', const [], directory: sandbox);
      await pumpEventQueue();
      expect(await system.endRunning(), notEnded(stuck));
      final result = await captured.timeout(const Duration(seconds: 10));
      expect(result.exitCode, isNot(0));
    });

    test('a helper left holding a captured tool\'s output does not hold up a '
        'stopped run, and is not reached', () async {
      // Holds whatever the timing: the tool execs into a sleep, which lets
      // no ask go unanswered, and default seconds bound that ending; the
      // two hundred milliseconds bound only the stopped reading of pipes a
      // helper holds, and the check is that the run came in under them.
      final system = SystemShell(endingWait: const Duration(milliseconds: 200));
      final helper = File(p.join(sandbox.path, 'helper'));
      // The helper keeps the tool's output open as it writes, for five
      // seconds, and ends itself.
      final captured = system.capture(
        tool(
          'holder.sh',
          '#!/bin/sh\n'
              '( i=0; while [ \$i -lt 50 ]; do echo x >> "${helper.path}"; '
              'sleep 0.1; i=\$((i+1)); done ) &\n'
              'exec sleep 20\n',
        ).path,
        const [],
        directory: sandbox,
      );
      await untilWritten(helper);
      final clock = Stopwatch()..start();
      expect(await system.endRunning(), isA<ToolGone>());
      final result = await captured.timeout(const Duration(seconds: 20));
      expect(result.exitCode, isNot(0));
      expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
      expect(await grows(helper), isTrue, reason: 'the helper was no one\'s');
    });

    test('a capture that was not stopped waits for the output a helper holds '
        'open, however much longer than the wait', () async {
      // Nothing is stopped here, so no ending is timed at all: the proof is
      // the whole of what the capture prints and its exit code, whenever the
      // helper gets round to its last line.
      final system = SystemShell(endingWait: const Duration(milliseconds: 100));
      final result = await system
          .capture(
            tool(
              'helped.sh',
              '#!/bin/sh\n'
                  'echo early\n'
                  '( sleep 1; echo late ) &\n',
            ).path,
            const [],
            directory: sandbox,
          )
          .timeout(const Duration(seconds: 20));
      expect(result.exitCode, 0);
      expect(result.stdout, 'early\nlate\n');
    });

    test('a start that never answers is waited for no longer than the wait, '
        'and the run stops waiting for it too', () async {
      final system = SystemShell(
        endingWait: const Duration(milliseconds: 20),
        starter: startsAs((_) => Completer<Process>().future),
      );
      final refused = expectLater(
        system.run('tool', const [], directory: sandbox),
        throwsA(isA<ProcessException>()),
      );
      expect(
        await system.endRunning().timeout(const Duration(seconds: 10)),
        isA<ToolStartUnanswered>(),
      );
      await refused.timeout(const Duration(seconds: 10));
    });

    /// A shell stopped while the start [start] answers for has not answered,
    /// and given up on it.
    Future<SystemShell> gaveUpOn(Completer<Process> start) async {
      final system = SystemShell(
        endingWait: const Duration(milliseconds: 20),
        endGrace: const Duration(milliseconds: 20),
        starter: startsAs((_) => start.future),
      );
      final refused = expectLater(
        system.run('tool', const [], directory: sandbox),
        throwsA(isA<ProcessException>()),
      );
      expect(await system.endRunning(), isA<ToolStartUnanswered>());
      await refused;
      return system;
    }

    test('a start that answers after it was given up on is ended through '
        'the handle it gives', () async {
      final start = Completer<Process>();
      await gaveUpOn(start);
      final late = StuckProcess();
      start.complete(late);
      final deadLine = DateTime.now().add(const Duration(seconds: 10));
      while (late.signals.length < 2 && DateTime.now().isBefore(deadLine)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(late.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
    });

    test('a start that fails after it was given up on leaves nothing to end '
        'and no error unheard', () async {
      final start = Completer<Process>();
      await gaveUpOn(start);
      start.completeError(const ProcessException('tool', [], 'no such', 2));
      await pumpEventQueue();
    });

    test('a stopped run whose start never answered starts nothing more, and '
        'says why', () async {
      var starts = 0;
      final system = SystemShell(
        endingWait: const Duration(milliseconds: 20),
        starter: startsAs((_) {
          starts++;
          return Completer<Process>().future;
        }),
      );
      final refused = expectLater(
        system.run('tool', const [], directory: sandbox),
        throwsA(isA<ProcessException>()),
      );
      await system.endRunning();
      await refused;
      for (final next in [
        () => system.run('next', const [], directory: sandbox),
        () => system.capture('next', const [], directory: sandbox),
      ]) {
        await expectLater(
          next(),
          throwsA(
            isA<ProcessException>().having(
              (error) => error.message,
              'message',
              'not started: the run was stopped',
            ),
          ),
        );
      }
      expect(starts, 1);
    });

    test('a program whose late start answers before it leaves sees that tool '
        'killed first, though it ignores the request to end', () async {
      final writes = File(p.join(sandbox.path, 'writes'));
      final stubborn = tool(
        'late.sh',
        toolAtWork(writes.path, ignoreTerm: true, seconds: 6),
      );
      // The start answers once the tool writes, so its request to end comes
      // after it has set itself to ignore one; and the tool ends itself, so
      // nothing needs ending afterwards. Holds whatever the timing: the
      // start holds itself off for 600 milliseconds, longer than the 300
      // the wait may ever see it take, and the kill that ends the tool is
      // one no tool can ignore.
      final script = File(p.join(sandbox.path, 'late_start.dart'))
        ..writeAsStringSync('''
import 'dart:async';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

Future<void> main(List<String> words) async {
  final answered = Completer<void>();
  final writes = File(words[1]);
  final shell = SystemShell(
    endingWait: const Duration(milliseconds: 300),
    endGrace: const Duration(milliseconds: 300),
    starter: (
      executable,
      arguments, {
      workingDirectory,
      environment,
      mode = ProcessStartMode.normal,
    }) async {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final process = await Process.start(executable, arguments, mode: mode);
      while (!writes.existsSync() || writes.lengthSync() < 4) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      answered.complete();
      return process;
    },
  );
  final running = shell
      .run(words[0], const [], directory: Directory.current)
      .then<void>((_) {}, onError: (Object _) {});
  print('unanswered \${await shell.endRunning() is ToolStartUnanswered}');
  await running;
  await answered.future;
  await Future<void>.delayed(Duration.zero);
  exitCode = 7;
  await shell.exitIfHeldOpen();
}
''');
      final (:code, :printed) = await programRan(script, [
        stubborn.path,
        writes.path,
      ], within: const Duration(seconds: 60));
      expect(code, 7, reason: '$printed');
      // Asked before the words are waited for: a tool that was left holds them
      // open until it ends by itself, and writes no more then either.
      expect(await grows(writes), isFalse, reason: 'it was killed first');
      await printed.whole();
      expect('$printed', contains('unanswered true'));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a program whose start never answers leaves with its exit code, '
        'though that start would hold it open', () async {
      // The timer holds the program as a start the system never answers does,
      // and ends by itself, so nothing needs ending afterwards.
      final script = File(p.join(sandbox.path, 'unanswered.dart'))
        ..writeAsStringSync('''
import 'dart:async';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

Future<void> main() async {
  final shell = SystemShell(
    endingWait: const Duration(milliseconds: 50),
    starter: (
      executable,
      arguments, {
      workingDirectory,
      environment,
      mode = ProcessStartMode.normal,
    }) {
      Timer(const Duration(seconds: 25), () {});
      return Completer<Process>().future;
    },
  );
  final running = shell
      .run('tool', const [], directory: Directory.current)
      .then<void>((_) {}, onError: (Object _) {});
  print('unanswered \${await shell.endRunning() is ToolStartUnanswered}');
  await running;
  exitCode = 7;
  await shell.exitIfHeldOpen();
}
''');
      final (:code, :printed) = await programRan(
        script,
        const [],
        within: const Duration(seconds: 20),
      );
      expect(code, 7, reason: '$printed');
      await printed.whole();
      expect('$printed', contains('unanswered true'));
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a start that fails while the run is being stopped leaves nothing '
        'to end', () async {
      final start = Completer<Process>();
      final system = SystemShell(starter: startsAs((_) => start.future));
      final refused = expectLater(
        system.run('tool', const [], directory: sandbox),
        throwsA(isA<ProcessException>()),
      );
      final ending = system.endRunning();
      start.completeError(const ProcessException('tool', [], 'no such', 2));
      expect(await ending, isA<ToolGone>());
      await refused;
    });

    test(
      'two endings at once send each signal once and answer alike',
      () async {
        final stuck = StuckProcess();
        final system = SystemShell(
          endingWait: const Duration(milliseconds: 20),
          endGrace: const Duration(milliseconds: 20),
          starter: startsAs((_) async => stuck),
        );
        final running = system.run('tool', const [], directory: sandbox);
        await pumpEventQueue();
        final answers = await Future.wait([
          system.endRunning(),
          system.endRunning(),
        ]);
        expect(answers, [notEnded(stuck), notEnded(stuck)]);
        expect(stuck.signals, [ProcessSignal.sigterm, ProcessSignal.sigkill]);
        expect(await running.timeout(const Duration(seconds: 10)), isNot(0));
      },
    );

    test('a program whose tool could not be ended leaves with its exit code '
        'while that tool still runs', () async {
      // The handle hands the real process no signal, which is how a process
      // the system holds in a call behaves, and the process is a `sleep` that
      // ends itself, so nothing needs ending afterwards. Holds whatever the
      // timing: the sleep has eight seconds still to run, and the waits have
      // fifty milliseconds each to see an exit that cannot come by then.
      final script = File(p.join(sandbox.path, 'held_open.dart'))
        ..writeAsStringSync('''
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';

final class Deaf implements Process {
  Deaf(this.real);
  final Process real;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
  @override
  Future<int> get exitCode => real.exitCode;
  @override
  int get pid => real.pid;
  @override
  IOSink get stdin => real.stdin;
  @override
  Stream<List<int>> get stdout => real.stdout;
  @override
  Stream<List<int>> get stderr => real.stderr;
}

Future<void> main() async {
  final shell = SystemShell(
    endingWait: const Duration(milliseconds: 50),
    endGrace: const Duration(milliseconds: 50),
    starter: (
      executable,
      arguments, {
      workingDirectory,
      environment,
      mode = ProcessStartMode.normal,
    }) async => Deaf(await Process.start(executable, arguments, mode: mode)),
  );
  final running = shell.run('sleep', ['8'], directory: Directory.current);
  await Future<void>.delayed(const Duration(milliseconds: 200));
  final left = await shell.endRunning();
  await running;
  print('not ended \${left is ToolNotEnded}');
  await stdout.flush();
  exitCode = 7;
  await shell.exitIfHeldOpen();
}
''');
      final program = await Process.start('dart', [
        '--packages=${packageConfigFile()}',
        script.path,
      ], workingDirectory: sandbox.path);
      final clock = Stopwatch();
      final said = Completer<void>();
      final printed = Printed(
        program,
        onWords: () {
          clock.start();
          if (!said.isCompleted) said.complete();
        },
      );
      await said.future.timeout(const Duration(seconds: 60));
      expect(await program.exitCode.timeout(const Duration(seconds: 30)), 7);
      clock.stop();
      // The tool it did not wait for holds the output until it ends itself.
      await printed.whole();
      expect('$printed', contains('not ended true'));
      expect(
        clock.elapsed,
        lessThan(const Duration(seconds: 4)),
        reason: 'it did not wait for the tool, which runs for eight seconds',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));

    /// Runs the real command with stand-ins for its tools, whose tool at
    /// [step] keeps writing, sends it [signal] once that tool writes, and
    /// holds what is left. With [outputGone] whatever read
    /// its output has gone first, as a closed terminal has, so every line the
    /// command says from then on fails to be written. Holds whatever the
    /// timing: the ask goes once the tool has proved itself at work, the
    /// command ends its tool and answers its own exit within bounds of
    /// seconds, and what must not happen again is weighed after that end.
    Future<void> signalledAt(
      String step,
      ProcessSignal signal, {
      bool outputGone = false,
    }) async {
      final stand = Directory(p.join(sandbox.path, 'stand-ins'))..createSync();
      final writes = File(p.join(sandbox.path, 'writes'));
      void script(String path, String text) {
        File(path)
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(text);
        Process.runSync('chmod', ['+x', path]);
      }

      final atWork = p.join(stand.path, 'at-work');
      script(atWork, toolAtWork(writes.path));
      final blocked = '#!/bin/sh\nexec "$atWork"\n';
      final git = (Process.runSync('which', ['git']).stdout as String).trim();
      script(
        p.join(stand.path, 'flutter'),
        "#!/bin/sh\necho '${jsonEncode({'jdk-dir': jdk, 'android-sdk': sdk.path})}'\n",
      );
      script(
        p.join(jdk, 'bin', 'java'),
        '#!/bin/sh\necho \'openjdk version "21.0.1"\' >&2\n',
      );
      if (step == 'clone') {
        script(
          p.join(stand.path, 'git'),
          '#!/bin/sh\n'
          'if [ "\$1" = clone ]; then exec "$atWork"; fi\n'
          'exec "$git" "\$@"\n',
        );
      }
      if (step == 'copy') script(p.join(stand.path, 'rsync'), blocked);

      final checkout = TestTree.bare();
      trees.add(checkout);
      checkout
        ..write('rust/Cargo.toml', '[workspace.package]\nversion = "0.1.0"\n')
        ..write('tools/birthday-card.sh', '#!/bin/sh\n')
        ..write('tools/oracle.sh', '#!/bin/sh\n')
        ..write('tools/answers.sh', '#!/bin/sh\n')
        ..write(
          'tools/build-android.sh',
          step == 'native build' ? blocked : '#!/bin/sh\n',
        )
        ..write('tools/build-xcframework.sh', '#!/bin/sh\n')
        ..write(
          'android/sdk/gradlew',
          step == 'publish' ? blocked : '#!/bin/sh\n',
        )
        ..write('ios/sdk/Package.swift', '// swift-tools-version: 6.0\n')
        ..write(_facade, '{"facade": 1}\n')
        ..write(_surface, '{"surface": 2}\n')
        ..write('$builtParentCorpusFixtures/a.json', 'a\n');
      for (final part in copiedParts) {
        checkout.write(part, 'the $part\n');
      }
      for (final tool in [
        'tools/build-android.sh',
        'tools/build-xcframework.sh',
        'android/sdk/gradlew',
      ]) {
        Process.runSync('chmod', ['+x', p.join(checkout.root.path, tool)]);
      }
      checkout.commit();
      final commit = headOf(checkout);
      pin(commit: commit, repository: checkout.root.path);

      final program = await Process.start(
        'dart',
        [
          '--packages=${packageConfigFile()}',
          p.join(Directory.current.path, 'bin', 'parent.dart'),
          'build',
          if (step != 'clone') ...['--checkout', checkout.root.path],
        ],
        workingDirectory: root().path,
        environment: {
          parentsVariable: parents.path,
          'PATH': '${stand.path}:${Platform.environment['PATH']}',
        },
      );
      final printed = Printed(program);
      addTearDown(() => program.kill(ProcessSignal.sigkill));
      await untilWritten(writes);
      if (outputGone) {
        await printed.stop();
      }
      program.kill(signal);
      expect(
        await program.exitCode.timeout(const Duration(seconds: 30)),
        1,
        reason: '$printed',
      );
      // Asked before the words are waited for, as a tool that was left writes
      // no more once it has let go of them.
      expect(await grows(writes), isFalse, reason: 'nothing writes on');
      if (!outputGone) {
        await printed.whole();
        expect('$printed', contains(_terminated));
      }
      expect(buildLockIn(parents.path).existsSync(), isFalse);
      expect(temporaryParentIn(parents.path, commit).existsSync(), isFalse);
      expect(builtParentIn(parents.path, commit).existsSync(), isFalse);
    }

    for (final (name, signal) in [
      ('SIGTERM', ProcessSignal.sigterm),
      ('SIGHUP', ProcessSignal.sighup),
    ]) {
      for (final step in ['clone', 'native build', 'publish', 'copy']) {
        test(
          '$name during the $step ends the real command with its tool, '
          'leaves nothing and gives the lock back',
          () => signalledAt(step, signal),
          timeout: const Timeout(Duration(minutes: 2)),
        );
      }
    }

    test(
      'a closed terminal, whose every write fails, still ends the tool, '
      'leaves nothing and gives the lock back',
      () => signalledAt('native build', ProcessSignal.sighup, outputGone: true),
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}

/// The folder of a built parent the corpus file stands in, as one path
/// derived from the part: no test of it spells the folder out again.
final String corpusFolder = p.url.dirname(builtParentCorpus);

/// The parts of a built parent that are copies of the checkout's files, in the
/// order they are made.
const copiedParts = [
  builtParentCorpus,
  builtParentCorpusRules,
  builtParentCorpusFigures,
];

/// What a build says as it copies [copiedParts] into [into].
List<String> copiesSaid(Directory into) => [
  for (final part in copiedParts)
    'parent: copying the ${builtParentPartName(part)} into '
        '${into.path}/${p.url.dirname(part)}',
];

/// What a build runs to copy [copiedParts] from the checkout [here] into
/// [into].
List<String> copiesRun(String here, Directory into) => [
  for (final part in copiedParts)
    'rsync -a $here/$part '
        '${part == builtParentCorpus ? '$here/$builtParentCorpusFixtures ' : ''}'
        '${into.path}/${p.url.dirname(part)}/',
];

/// Holds [built] to the corpus of the checkout at [checkout]: each of
/// [copiedParts] and each fixture of its folder of fixtures, byte for byte as
/// the checkout holds them, and none of the file that lies beside the corpus
/// there and is none of it.
void expectCorpusOf(Directory checkout, Directory built) {
  // Bytes, not text: a decoder would take a leading byte-order mark away
  // from one side and call two different files the same.
  List<int> at(Directory folder, String part) =>
      File(p.joinAll([folder.path, ...part.split('/')])).readAsBytesSync();
  final fixtures = Directory(
    p.joinAll([checkout.path, ...builtParentCorpusFixtures.split('/')]),
  );
  for (final part in [
    ...copiedParts,
    for (final entry in fixtures.listSync().whereType<File>())
      '$builtParentCorpusFixtures/${p.basename(entry.path)}',
  ]) {
    expect(
      at(built, part),
      at(checkout, part),
      reason: 'the built parent holds $part as the checkout holds it',
    );
  }
  expect(
    File(p.joinAll([built.path, ...corpusFolder.split('/'), 'baseline.toml']))
        .existsSync(),
    isFalse,
    reason:
        'the corpus is its files and its fixtures, not the folder '
        'they lie in',
  );
}

/// Makes [built] hold every part its own scripts make, as a parent built by
/// the command does.
void holdEveryPart(Directory built) {
  for (final made in builtParentMadeParts) {
    File(p.joinAll([built.path, ...made.part.split('/')]))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('the part');
  }
}

/// Expects [folder] and everything in it to carry no write bit: 0x92 is the
/// three of them, octal 222.

void expectReadOnly(Directory folder) {
  for (final entity in [folder, ...folder.listSync(recursive: true)]) {
    expect(
      entity.statSync().mode & 0x92,
      0,
      reason: '${entity.path} is read-only',
    );
  }
}
