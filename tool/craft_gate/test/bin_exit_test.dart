import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'test_tree.dart';

/// Why the program at [path] does not end its main with the held-open exit of
/// the shell its command ran with, or null when it does. That last statement
/// lets a tool the program could not end take the program down with its own
/// code, rather than hold it open for as long as the tool lives. Only the
/// lying handle of a test can make a tool that truly will not end, so no real
/// process shows the line at work: it is held here in the word, read through
/// the analyzer's own parser, so a line in a comment or a string, a statement
/// after it, or the exit of a shell the command did not run with is no such
/// line; and the programs run below as near to it as a real process allows.
String? heldOpenExitLacking(String path) {
  final unit = parseFile(
    path: File(path).absolute.path,
    featureSet: FeatureSet.latestLanguageVersion(),
  ).unit;
  final body = unit.declarations
      .whereType<FunctionDeclaration>()
      .where((declared) => declared.name.lexeme == 'main')
      .singleOrNull
      ?.functionExpression
      .body;
  if (body is! BlockFunctionBody) return 'it has no main made of statements';
  final statements = body.block.statements;
  // The shell named as `shell:` to the command whose answer is the exit code.
  final ranWith = {
    for (final statement in statements)
      if (statement case ExpressionStatement(
        expression: AssignmentExpression(
          leftHandSide: SimpleIdentifier(name: 'exitCode'),
          rightHandSide: AwaitExpression(
            expression: MethodInvocation(:final argumentList),
          ),
        ),
      ))
        for (final argument in argumentList.arguments)
          if (argument
              case NamedArgument(
                :final name,
                argumentExpression: SimpleIdentifier(name: final given),
              )
              when name.lexeme == 'shell')
            given,
  };
  if (ranWith.length != 1) {
    return 'its exit code is the answer of no one command it hands a shell';
  }
  final shell = ranWith.single;
  return switch (statements.lastOrNull) {
    ExpressionStatement(
      expression: AwaitExpression(
        expression: MethodInvocation(
          target: SimpleIdentifier(:final name),
          methodName: SimpleIdentifier(name: 'exitIfHeldOpen'),
          argumentList: ArgumentList(arguments: []),
        ),
      ),
    )
        when name == shell =>
      null,
    _ => 'its last statement is not `await $shell.exitIfHeldOpen();`',
  };
}

/// Collects the source of the argument named [argument] of each call of
/// [method] into [found].
final class _Arguments extends RecursiveAstVisitor<void> {
  _Arguments(this.method, this.argument, this.found);

  final String method;
  final String argument;
  final List<String> found;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == method) {
      for (final each in node.argumentList.arguments) {
        if (each case NamedArgument(:final name, :final argumentExpression)
            when name.lexeme == argument) {
          found.add(argumentExpression.toSource());
        }
      }
    }
    super.visitMethodInvocation(node);
  }
}

/// A tool that will not end when asked. For the one word [what] of a command
/// line it sends the ask away and beats for [beat], which outlasts every wait
/// the program makes before it kills it, and then ends itself, never handing
/// that command line on: so the real tool never runs it, and nothing of a test
/// outlives the test by more than [beat]. Every other command line it hands
/// to [real], the machine's own tool, which a run needs for the questions of
/// its own machine checks. Where [guard] names a file, the tool makes it once
/// the ask is sent away and takes it away only when its beat runs out: a test
/// waits for the file, so an ask it sends after seeing it certainly meets a
/// tool that will not end, and a file still standing once the tool has gone
/// says something ended it before its beat was over.
String unstoppableTool(
  String what,
  String real, {
  required Duration beat,
  String? guard,
}) {
  final (armed, disarmed) = guard == null
      ? ('', '')
      : ('    : > ${shellQuote(guard)}\n', '    rm -f ${shellQuote(guard)}\n');
  final beats = beat.inMilliseconds ~/ 100;
  return '#!/bin/sh\n'
      'for a in "\$@"; do\n'
      '  if [ "\$a" = $what ]; then\n'
      '    trap \'\' TERM\n'
      '$armed'
      '    n=0; while [ \$n -lt $beats ]; do sleep 0.1; n=\$((n+1)); done\n'
      '$disarmed'
      '    exit 1\n'
      '  fi\n'
      'done\n'
      'exec ${shellQuote(real)} "\$@"\n';
}

/// [text] quoted as one word of a shell command.
String shellQuote(String text) => "'${text.replaceAll("'", r"'\''")}'";

/// The pin both programs run on: a repository on no host, so no run of
/// theirs can reach a real parent's.
const _pin =
    'craftbridge:\n'
    '  repository: file:///no-one/craftbridge\n'
    '  commit: $pinnedCommit\n'
    '  version: 0.1.0\n';

void main() {
  for (final program in ['gate.dart', 'update.dart', 'parent.dart']) {
    test('bin/$program ends its main with the held-open exit', () {
      expect(
        heldOpenExitLacking(p.join('bin', program)),
        isNull,
        reason:
            'a program whose shell can leave a tool not ended must end itself '
            'through that shell, last, or its own exit waits for a tool '
            'that may never end',
      );
    });
  }

  for (final (program, command) in [
    ('gate.dart', 'runGate'),
    ('update.dart', 'runUpdate'),
  ]) {
    test('bin/$program hands the gate Ctrl-C, for the stage that has a '
        'simulator to give back', () {
      final unit = parseFile(
        path: File(p.join('bin', program)).absolute.path,
        featureSet: FeatureSet.latestLanguageVersion(),
      ).unit;
      final watched = <String>[];
      unit.accept(_Arguments(command, 'interrupts', watched));
      expect(watched, ['ProcessSignal.sigint.watch()']);
    });
  }

  test('the tool that will not end ends itself after its beat, takes its '
      'file away, and hands what it stands for to no real tool', () async {
    final scratch = Directory(
      Directory.systemTemp
          .createTempSync('craft-gate-stand-in-')
          .resolveSymbolicLinksSync(),
    );
    addTearDown(() => scratch.deleteSync(recursive: true));
    final handedOn = File(p.join(scratch.path, 'handed-on'));
    final guard = File(p.join(scratch.path, 'at-work'));
    final real = File(p.join(scratch.path, 'real'))
      ..writeAsStringSync('#!/bin/sh\n: > ${shellQuote(handedOn.path)}\n');
    final tool = File(p.join(scratch.path, 'tool'))
      ..writeAsStringSync(
        unstoppableTool(
          'clone',
          real.path,
          beat: const Duration(seconds: 1),
          guard: guard.path,
        ),
      );
    Process.runSync('chmod', ['+x', real.path, tool.path]);
    final beating = await Process.start(tool.path, ['clone', 'somewhere']);
    int? code;
    final ended = beating.exitCode.then((each) => code = each);
    var armed = false;
    while (code == null && !armed) {
      armed = guard.existsSync();
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(armed, isTrue, reason: 'the tool makes its file while it beats');
    expect(await ended, 1);
    expect(guard.existsSync(), isFalse);
    expect(handedOn.existsSync(), isFalse);
    expect((await Process.run(tool.path, ['status'])).exitCode, 0);
    expect(handedOn.existsSync(), isTrue);
  });

  test('a release whose tag question outlives its deadline and cannot be '
      'asked to end ends with its code, saying the package did not '
      'answer', () async {
    final tree = TestTree()
      ..write(parentFile, _pin)
      ..write(
        'pubspec.yaml',
        'name: craft_workspace\npublish_to: none\n'
            'workspace:\n  - packages/dart_craft\n',
      )
      ..write(
        'packages/dart_craft/pubspec.yaml',
        'name: dart_craft\nversion: 0.1.0\nresolution: workspace\n',
      )
      ..write(
        'packages/dart_craft/CHANGELOG.md',
        '# Changelog\n\n## 0.1.0\n\nPre-release.\n',
      )
      ..commit();
    final stand = Directory(p.join(tree.root.path, 'stand-ins'))..createSync();
    final git = (Process.runSync('which', ['git']).stdout as String).trim();
    // Past the release's deadline of 45 seconds and the ending's wait of five
    // after the ask, so what ends the question is the kill.
    final unstopping = File(p.join(stand.path, 'git'))
      ..writeAsStringSync(
        unstoppableTool('ls-remote', git, beat: const Duration(seconds: 60)),
      );
    Process.runSync('chmod', ['+x', unstopping.path]);
    addTearDown(() => tree.root.deleteSync(recursive: true));

    final program = await Process.start(
      Platform.resolvedExecutable,
      [
        '--packages=${packageConfigFile()}',
        p.join(Directory.current.path, 'bin', 'update.dart'),
        '--release',
        '0.1.0',
        '--swift',
        'file:///no-one/SwiftEffects',
        '--maven',
        'file:///no-one/maven',
      ],
      workingDirectory: tree.root.path,
      environment: {
        'PATH': '${stand.path}:${Platform.environment['PATH']}',
        'HOME': Platform.environment['HOME'] ?? '/tmp',
        'TMPDIR': '/tmp',
        // A hosted-shaped run, so the question is the release's own and
        // nothing else of the machine is asked.
        'CRAFT_GATE_NO_PARENT': 'true',
      },
      includeParentEnvironment: false,
    );
    addTearDown(() => program.kill(ProcessSignal.sigkill));
    final printed = StringBuffer();
    program.stdout.transform(utf8.decoder).listen(printed.write);
    program.stderr.transform(utf8.decoder).listen(printed.write);

    // The deadline is the release's own, and the tool outlives the ask to
    // end it that follows it, so this waits the deadline out in truth.
    final code = await program.exitCode.timeout(
      const Duration(seconds: 90),
      onTimeout: () => fail(
        'the release program did not end within 90 seconds; it said: '
        '$printed',
      ),
    );
    expect(code, 1);
    expect('$printed', contains('did not answer within 45 seconds'));
    expect('$printed', contains('Nothing changed.'));
    // The tool was ended, however hard the ask had to be, so no word may
    // claim it is still at work, and nothing of the release was written.
    expect('$printed', isNot(contains('could not be ended')));
    expect(
      tree.textOf(parentFile),
      contains('version: 0.1.0'),
      reason: 'the pin stands as it was, with no release block',
    );
    expect(tree.textOf(parentFile), isNot(contains('release:')));
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a build terminated while its clone will not end ends with its code, '
      'ends the clone by force, and gives its lock back', () async {
    final tree = TestTree()
      ..write(parentFile, _pin)
      ..commit();
    final parents = Directory(
      Directory.systemTemp
          .createTempSync('craft-gate-parents-')
          .absolute
          .resolveSymbolicLinksSync(),
    );
    addTearDown(() => parents.deleteSync(recursive: true));
    final stand = Directory(p.join(tree.root.path, 'stand-ins'))..createSync();
    final jdk = Directory(p.join(tree.root.path, 'jdk'))..createSync();
    final sdk = Directory(p.join(tree.root.path, 'sdk'))..createSync();
    final git = (Process.runSync('which', ['git']).stdout as String).trim();
    void script(String path, String text) {
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
      Process.runSync('chmod', ['+x', path]);
    }

    final guard = File(p.join(tree.root.path, 'clone-at-work'));
    // Past the ending's wait of five seconds after the ask, so what ends the
    // clone is the kill.
    script(
      p.join(stand.path, 'git'),
      unstoppableTool(
        'clone',
        git,
        beat: const Duration(seconds: 15),
        guard: guard.path,
      ),
    );
    script(
      p.join(stand.path, 'flutter'),
      "#!/bin/sh\n"
      'echo \'{"jdk-dir": "${jdk.path}", "android-sdk": "${sdk.path}"}\'\n',
    );
    script(
      p.join(jdk.path, 'bin', 'java'),
      '#!/bin/sh\necho \'openjdk version "21.0.1"\' >&2\n',
    );
    addTearDown(() => tree.root.deleteSync(recursive: true));

    final program = await Process.start(
      Platform.resolvedExecutable,
      [
        '--packages=${packageConfigFile()}',
        p.join(Directory.current.path, 'bin', 'parent.dart'),
        'build',
        '0' * 40,
      ],
      workingDirectory: tree.root.path,
      environment: {
        'PATH': '${stand.path}:${Platform.environment['PATH']}',
        'HOME': Platform.environment['HOME'] ?? '/tmp',
        parentsVariable: parents.path,
      },
    );
    addTearDown(() => program.kill(ProcessSignal.sigkill));
    final printed = StringBuffer();
    // The clone runs on the build's own output, so that output closes only
    // once the build and its clone have both gone.
    final output = Future.wait([
      for (final stream in [program.stdout, program.stderr])
        stream.transform(utf8.decoder).listen(printed.write).asFuture<void>(),
    ]);

    // Terminate once the clone is certainly running and certainly will not
    // end when asked, which is when the clone has written its file: the
    // tool sets the ask away before the file stands, and says it works in
    // the file.
    final waited = Stopwatch();
    Future<bool> untilClone() async {
      for (var wait = 0; wait < 600; wait++) {
        if (guard.existsSync()) {
          waited.start();
          return true;
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      return false;
    }

    expect(await untilClone(), isTrue, reason: 'the build said: $printed');
    program.kill(ProcessSignal.sigterm);
    final code = await program.exitCode.timeout(
      const Duration(seconds: 45),
      onTimeout: () => fail(
        'the build did not end within 45 seconds of SIGTERM; it said: '
        '$printed',
      ),
    );
    expect(code, 1);
    // The ask came to a tool that would not end, so the program had to wait
    // its ending wait and ask the harder ask before the tool was gone; a
    // program that left at once would not have ended the clone at all.
    expect(
      waited.elapsed,
      greaterThan(const Duration(seconds: 4)),
      reason: 'the ending had to wait for a clone that ignored the first ask',
    );
    expect('$printed', contains('terminated: ending the tool'));
    expect('$printed', contains('terminated while git clone ran'));
    // The clone ignored the first ask and went by the second, so no word
    // may claim it is still at work, and the lock came back with the build.
    expect('$printed', isNot(contains('could not be ended')));
    expect(buildLockIn(parents.path).existsSync(), isFalse);
    expect(
      guard.existsSync(),
      isTrue,
      reason:
          'the clone ran out its beat and ended itself: the build waited for '
          'it rather than end it',
    );
    // A clone that is gone leaves the output at once. One the build said it
    // ended and left at work holds it open for the rest of its beat, which
    // lasts well past this bound.
    await output.timeout(
      const Duration(seconds: 3),
      onTimeout: () => fail(
        "the build's output was still held open 3 seconds after it ended: "
        'its clone is still at work; it said: $printed',
      ),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
