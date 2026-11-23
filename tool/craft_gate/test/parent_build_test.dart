import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'recording_shell.dart';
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
  }) {
    final checkout = TestTree.bare();
    trees.add(checkout);
    if (cargo != null) checkout.write('rust/Cargo.toml', cargo);
    checkout
      ..write('tools/build-android.sh', '#!/bin/sh\n')
      ..write('tools/build-xcframework.sh', '#!/bin/sh\n')
      ..write('android/sdk/gradlew', '#!/bin/sh\n')
      ..write('ios/sdk/Package.swift', '// swift-tools-version: 6.0\n')
      ..write('ios/sdk/.build/state', 'x')
      ..write('ios/sdk/.swiftpm/state', 'x');
    if (facade) checkout.write(_facade, '{"facade": 1}\n');
    if (surface) checkout.write(_surface, '{"surface": 2}\n');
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
  /// asks before it takes its lock.
  RecordingShell machine({
    int? Function(String executable, List<String> arguments)? tool,
    Set<String> real = const {'git', 'rsync', 'chmod'},
    void Function(String command)? heard,
  }) => RecordingShell(
    real: real,
    readOf: (executable, arguments, _) {
      final command = '$executable ${arguments.join(' ')}';
      heard?.call(command);
      return reads[command];
    },
    captureOf: (executable, arguments, _) =>
        javas[executable] ??
        (throw ProcessException(executable, arguments, 'No such file', 2)),
    exitCodeOf: (executable, arguments, _) {
      final scripted = tool?.call(executable, arguments);
      if (scripted != null) return scripted;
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
  }) {
    said = [];
    return runParentBuild(
      ['build', ...arguments],
      root: root(),
      shell: shell,
      environment: machineEnvironment ?? environment,
      say: said.add,
      interrupts: interrupts,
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
          'checkout; this lists what runs there: pgrep -fl "/its/checkout"',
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
      // The temporary folder of the machine is not this test's to name:
      // whatever stands in its path is written as the listing takes it.
      'parent:   If none is, see that no tool of one is still at work in '
          'this folder, which this lists: pgrep -fl '
          '"${RegExp.escape(parents.path)}"',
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

    test('a second build is handed a listing that takes the holder\'s '
        'checkout as it is written, whatever a pattern would make of its '
        'name', () async {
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
        endsWith(
          r'this lists what runs there: '
          r'pgrep -fl "/its/c\+\+ \(old\) \[x\]/\.checkouts/y"',
        ),
      );
    });

    test('a second build while a lock that says nothing stands in a folder '
        'of parents named with such characters: the listing takes that '
        'folder as it is written too', () async {
      nameParentsOddly();
      parents.createSync();
      final lock = buildLockIn(parents.path)..createSync();
      expect(await build(['--checkout', checkout.root.path]), 1);
      expect(said, hasLength(4));
      expect(
        said[2],
        'parent:   If none is, see that no tool of one is still at work in '
        'this folder, which this lists: pgrep -fl '
        '"${RegExp.escape(sandbox.path)}${r'/c\+\+ parents \(old\)'}"',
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
        'parent: renamed ${temporary.path} to ${finished.path}, and making '
            'it read-only',
        'parent: built ${finished.path}',
      ]);
      expect(shell.ran.map((each) => (each.command, each.directory.path)), [
        ('$here/tools/build-android.sh --keep-bindings', here),
        ('$here/tools/build-xcframework.sh --keep-bindings', here),
        (
          '$here/android/sdk/gradlew --no-daemon --warning-mode=fail '
              '--console=plain publishReleasePublicationToLocalProofRepository '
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
        ('chmod -R a-w ${finished.path}', parents.path),
      ]);
      // The parent's tools are handed the JDK and the SDK Flutter builds
      // with; the machine's own tools are handed nothing.
      expect(shell.ran.map((each) => each.environment), [
        for (var count = 0; count < 3; count++)
          {'JAVA_HOME': jdk, 'ANDROID_HOME': sdk.path},
        null,
        null,
        null,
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
        unorderedEquals(['maven', 'ios', 'model']),
      );
      expectReadOnly(finished);
      expect(parents.listSync().map((e) => p.basename(e.path)), [short]);
    });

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
