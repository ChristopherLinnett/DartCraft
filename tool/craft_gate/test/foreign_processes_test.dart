// The process rule over code written for it, each case a file of one scratch
// tree that the analyzer reads once, against the SDK's own libraries. Nothing
// here is run: it is text the rule reads.

import 'package:craft_gate/craft_gate.dart';
import 'package:craft_gate/src/foreign_processes.dart';
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

/// What the rule says of the code at [place], a file and a place in it, that
/// reaches [what].
String _refused(String place, String what) =>
    '$place: this reaches a process the code did not start, $what: code '
    'signals or waits on a process only through the handle its own '
    'Process.start gave it, and lists none';

/// The statement `«…»` of a case is where the rule must point.
const _open = '«', _close = '»';

/// A case: the body of a function, with what the rule must point at marked,
/// and what it says it reaches, null for a body it has nothing to say of.
typedef _Case = ({String body, String? reaches});

_Case _refuses(String body, String reaches) => (body: body, reaches: reaches);

_Case _passes(String body) => (body: body, reaches: null);

/// What every case's file holds beside its body: the gate's own way of
/// starting a tool, and names for a body to use.
const _before = r'''
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:io' as io;
import 'dart:io' show Process;
import 'another.dart' as another;
import 'other.dart' as other;

typedef Proc = Process;
typedef Starter = Future<Process> Function(
  String executable,
  List<String> arguments,
);

abstract interface class Shell {
  Future<int> run(String executable, List<String> arguments, {String? folder});
}

const listing = 'ps';
const folder = '/usr/bin';
const path = '$folder/pgrep';
const sum = '/bin/' + 'lsof';
const line = ['-c', 'cd /tmp && pkill -f x'];
final chosen = 'killall';
var lines = ['-c', 'echo; kill 1'];
const byName = {'ps': 'tool'};
const tools = {'list': 'lsof'};
final found = {'kill': 'tool'};

void body(Shell shell, Starter starter, String unknown, bool flag) {
''';

final _cases = <String, _Case>{
  'a call of killPid': _refuses('Process.«killPid»(1);', 'Process.killPid'),
  'killPid by a prefix': _refuses(
    'io.Process.«killPid»(1, io.ProcessSignal.sigkill);',
    'Process.killPid',
  ),
  'killPid through a library that exports it': _refuses(
    'other.Process.«killPid»(1);',
    'Process.killPid',
  ),
  'killPid through another name of the type': _refuses(
    'Proc.«killPid»(1);',
    'Process.killPid',
  ),
  'killPid handed on': _refuses(
    'final end = Process.«killPid»;',
    'Process.killPid',
  ),
  'killPid in a cascade': _refuses(
    '[1]..map(Process.«killPid»);',
    'Process.killPid',
  ),
  for (final how in ['run', 'runSync', 'start'])
    for (final program in foreignProcessPrograms)
      'Process.$how of $program': _refuses(
        "Process.$how(«'$program'», ['x']);",
        'a start of $program',
      ),
  'a program by its path': _refuses(
    "Process.runSync(«'/bin/ps'», []);",
    'a start of ps',
  ),
  'a program as Windows names one': _refuses(
    r"Process.run(«r'C:\Windows\System32\TaskKill.EXE'», []);",
    'a start of taskkill',
  ),
  'a constant': _refuses('Process.run(«listing», []);', 'a start of ps'),
  'a constant of another library': _refuses(
    'Process.run(«other.listing», []);',
    'a start of ps',
  ),
  'a constant that puts a path together': _refuses(
    'Process.run(«path», []);',
    'a start of pgrep',
  ),
  'a constant that adds one up': _refuses(
    'Process.run(«sum», []);',
    'a start of lsof',
  ),
  'a path put together where it is used': _refuses(
    r"Process.run(«'$folder/ps'», []);",
    'a start of ps',
  ),
  'a path in a folder that is not known': _refuses(
    r"Process.run(«'$unknown/pkill'», []);",
    'a start of pkill',
  ),
  'a name that is put after a path': _refuses(
    "Process.run(«unknown + '/ps'», []);",
    'a start of ps',
  ),
  'strings side by side': _refuses(
    "Process.run(«'p' 's'», []);",
    'a start of ps',
  ),
  'a variable of the library': _refuses(
    'Process.run(«chosen», []);',
    'a start of killall',
  ),
  'a variable of the function': _refuses(
    "final tool = 'kill'; Process.run(«tool», ['1']);",
    'a start of kill',
  ),
  'what a map answers': _refuses(
    "final tools = {'list': 'ps'}; Process.run(«tools['list']!», []);",
    'a start of ps',
  ),
  'what a constant map answers': _refuses(
    "Process.run(«tools['list']!», []);",
    'a start of lsof',
  ),
  'one side of a choice': _refuses(
    "Process.run(«flag ? 'tool' : 'tasklist'», []);",
    'a start of tasklist',
  ),
  'one case of a switch': _refuses(
    "Process.run(«switch (flag) { true => 'ps', false => 'x' }», []);",
    'a start of ps',
  ),
  'what stands for a missing name': _refuses(
    "Process.run(«io.Platform.environment['PS'] ?? 'ps'», []);",
    'a start of ps',
  ),
  'Process.start handed on and called': _refuses(
    "final start = Process.start; start(«'ps'», []);",
    'a start of ps',
  ),
  'Process.run in parentheses': _refuses(
    "(Process.run)(«'ps'», []);",
    'a start of ps',
  ),
  'Process.run by its call': _refuses(
    "Process.run.call(«'ps'», []);",
    'a start of ps',
  ),
  'Process.start by a shorthand': _refuses(
    "FutureOr<Process> tool = .start(«'ps'», []);",
    'a start of ps',
  ),
  'what starts a tool as the gate does': _refuses(
    "shell.run(«'pkill'», ['x'], folder: folder);",
    'a start of pkill',
  ),
  'a starter that was handed in': _refuses(
    "starter(«'lsof'», []);",
    'a start of lsof',
  ),
  for (final program in runningPrograms)
    'a program of the list run by $program': _refuses(
      "Process.start(«'$program'», ['-x', 'kill 12']);",
      'a command line that names kill',
    ),
  'a command line in a chain': _refuses(
    "Process.start(«'bash'», ['-c', 'cd /tmp && /bin/kill 12']);",
    'a command line that names kill',
  ),
  'a command line in a pipe': _refuses(
    "Process.run(«'sh'», ['-c', 'echo x|pkill -f y']);",
    'a command line that names pkill',
  ),
  'a command line in a command of its own': _refuses(
    r"Process.run(«'/bin/zsh'», ['-c', 'x=$(pgrep y); echo `z`']);"
        .replaceFirst(r'$(', r'\$('),
    'a command line that names pgrep',
  ),
  'a command line with something in it that is not known': _refuses(
    r"Process.run(«'sh'», ['-c', 'echo $unknown; pkill x']);",
    'a command line that names pkill',
  ),
  'a command line in a constant': _refuses(
    "Process.run(«'sh'», line);",
    'a command line that names pkill',
  ),
  'a command line in a list spread into another': _refuses(
    "Process.run(«'sh'», ['-e', ...lines]);",
    'a command line that names kill',
  ),
  'a command line handed to a shell that is not known': _refuses(
    "Process.run(«io.Platform.environment['SHELL']!», ['-lc', 'pkill x']);",
    'a command line that names pkill',
  ),
  'a command line handed to a Windows shell that is not known': _refuses(
    "Process.run(«io.Platform.environment['COMSPEC']!», "
        "['/k', 'taskkill /f /im x']);",
    'a command line that names taskkill',
  ),
  'a command line handed to a path that is not known': _refuses(
    r"Process.run(«'$unknown/$unknown'», ['-c', 'pkill x']);",
    'a command line that names pkill',
  ),
  'a command line handed on through the gate': _refuses(
    "shell.run(«'sh'», ['-c', 'kill 1'], folder: folder);",
    'a command line that names kill',
  ),
  'arguments run in a shell': _refuses(
    "Process.run(«'ls'», ['; ps -p 1'], runInShell: true);",
    'a command line that names ps',
  ),
  'arguments that may be run in a shell': _refuses(
    "Process.run(«unknown», ['ps -p 1'], runInShell: flag);",
    'a command line that names ps',
  ),
  'a program of more than one word run in a shell': _refuses(
    "Process.run(«'echo x; ps'», [], runInShell: true);",
    'a command line that names ps',
  ),
  for (final function in foreignProcessFunctions)
    'the function $function looked up': _refuses(
      "DynamicLibrary.process().lookup<NativeFunction<Void Function()>>(«'$function'»);",
      'the native function $function',
    ),
  'a function looked up to be called': _refuses(
    'DynamicLibrary.process().lookupFunction<Int32 Function(Int32, Int32), '
        "int Function(int, int)>(«'kill'»);",
    'the native function kill',
  ),
  'a function bound under its own name': _refuses(
    '} «@Native<Int32 Function(Int32, Int32)>()» '
        'external int kill(int process, int signal); void after() {',
    'the native function kill',
  ),
  'a function bound under another name': _refuses(
    "} «@Native<Int32 Function(Int32)>(symbol: 'setsid')» "
        'external int other1(int process); void after() {',
    'the native function setsid',
  ),
  'a function bound in a class': _refuses(
    '} class Bound { «@Native<Int32 Function(Int32, Int32)>()» '
        'external static int killpg(int group, int signal); } void after() {',
    'the native function killpg',
  ),
  'a signal through the handle of a start': _passes(
    "Process.start('sleep', ['5']).then((tool) => "
    'tool.kill(io.ProcessSignal.sigkill));',
  ),
  'programs that are none of them': _passes(
    "Process.run('git', ['log', '--grep', 'kill', '-c', 'ps']); "
    "Process.runSync('dart', ['--version']); shell.run('psql', ['kill']);",
  ),
  'a command line that names none': _passes(
    "Process.run('sh', ['-c', 'echo done && ls /tmp/kills']); "
    "Process.run('ls', ['-l'], runInShell: true); "
    "Process.run('ls', ['; ps'], runInShell: false);",
  ),
  'a name in what is said': _passes(
    "io.stderr.writeln('run ps -p 12, or kill 12 yourself');",
  ),
  'a name in a comment': _passes(
    '// Process.killPid(1) and kill 1 are what this never does.\n'
    '}\n'
    '/// Nor is [Process.killPid], or [io.Process.run] of ps.\n'
    'void after() {',
  ),
  'a name that is not the program': _passes(
    "Process.run('echo', ['ps'], workingDirectory: 'kill'); "
    "Process.run('sh', ['-c', 'ls'], environment: {'kill': 'ps'}); "
    "Process.run(byName['ps'] ?? 'x', []); "
    "Process.run(found['kill']!, []); "
    "Process.run(unknown == 'ps' ? 'x' : 'y', []);",
  ),
  'a program that is not known here': _passes("Process.run(unknown, ['ps']);"),
  'an exception that keeps the program that would not start': _passes(
    "throw io.ProcessException('ps', ['x']);",
  ),
  'methods of other types': _passes(
    "another.Process.killPid(1); another.Process.run('ps', []);",
  ),
  'a function of the code\'s own by one of the names': _passes(
    "void kill() {} kill(); DynamicLibrary.open('kill'); "
    "DynamicLibrary.process().providesSymbol('kill');",
  ),
};

void main() {
  late TestTree tree;
  final found = <String, List<String>>{};

  /// The file of the case [name].
  String fileOf(String name) =>
      'lib/case_${_cases.keys.toList().indexOf(name)}.dart';

  setUpAll(() async {
    tree = TestTree();
    tree
      ..write(
        'lib/other.dart',
        "export 'dart:io' show Process;\n\nconst listing = 'ps';\n",
      )
      ..write('lib/another.dart', '''
final class Process {
  static void killPid(int number) {}
  static void run(String program, List<String> words) {}
}
''');
    for (final MapEntry(key: name, value: (:body, reaches: _))
        in _cases.entries) {
      tree.write(
        fileOf(name),
        '$_before${body.replaceAll(_open, '').replaceAll(_close, '')}\n}\n',
      );
    }
    final lines = await foreignProcesses(tree.root, [
      for (final name in _cases.keys) fileOf(name),
    ]);
    for (final line in lines) {
      (found[line.split(':').first] ??= []).add(line);
    }
  });
  tearDownAll(() => tree.root.deleteSync(recursive: true));

  group('the process rule refuses', () {
    for (final MapEntry(key: name, value: (:body, :reaches))
        in _cases.entries) {
      if (reaches == null) continue;
      test(name, () {
        final line = '\n'.allMatches(_before).length + 1;
        final column = body.indexOf(_open) + 1;
        expect(found[fileOf(name)], [
          _refused('${fileOf(name)}:$line:$column', reaches),
        ]);
      });
    }
  });

  group('the process rule passes', () {
    for (final MapEntry(key: name, value: (body: _, :reaches))
        in _cases.entries) {
      if (reaches != null) continue;
      test(name, () => expect(found[fileOf(name)], isNull));
    }
  });

  test('a file that cannot be read is said, since what it reaches is not '
      'known', () async {
    expect(await foreignProcesses(tree.root, ['lib/none.dart']), [
      'lib/none.dart: the analyzer cannot read it, so whether it reaches a '
          'process the code did not start is not known',
    ]);
  });

  group('the program the analyze stage runs', () {
    const kills =
        "import 'dart:io';\n"
        'void end() => Process.killPid(1);\n';
    late TestTree repo;
    late List<String> said;
    setUp(() => repo = TestTree());
    tearDown(() => repo.root.deleteSync(recursive: true));

    Future<int> run([List<String> arguments = const []]) {
      said = [];
      return runForeignProcesses(
        arguments: arguments,
        root: repo.root,
        shell: RecordingShell(),
        say: said.add,
      );
    }

    test('passes a tree that reaches no process but its own, saying '
        'nothing', () async {
      repo.write('lib/a.dart', 'void a() {}\n');
      expect(await run(), 0);
      expect(said, isEmpty);
    });

    test('fails naming the file and the line, in every folder of every '
        'package, whatever its options say, and whatever a comment '
        'says', () async {
      repo
        ..write('pubspec.yaml', 'name: top\nenvironment:\n  sdk: ^3.14.0\n')
        ..write(
          'example/pubspec.yaml',
          'name: example\nenvironment:\n  sdk: ^3.14.0\n',
        )
        // Options that leave out a folder, and a package with none of the
        // gate's.
        ..write(
          'analysis_options.yaml',
          'analyzer:\n  exclude:\n    - test/**\n    - android/**\n',
        )
        ..write('example/analysis_options.yaml', 'linter:\n  rules: []\n');
      const places = [
        '.hidden/a.dart',
        'android/a.dart',
        'bin/a.dart',
        'example/lib/a.dart',
        'example/tool/a.dart',
        'lib/a.dart',
        'test/a.dart',
        'tool/a.dart',
      ];
      for (final place in places) {
        repo.write(
          place,
          '// ignore_for_file: type=lint, no_foreign_process\n$kills',
        );
      }
      expect(await run(), 1);
      expect(said, [
        for (final place in places) _refused('$place:3:23', 'Process.killPid'),
      ]);
    });

    test('reads no file git ignores, and none that is a link', () async {
      repo
        ..write('.gitignore', 'build/\n')
        ..write('build/a.dart', kills)
        ..link('lib/a.dart', '../build/a.dart');
      expect(await run(), 0);
    });

    test('takes no argument', () async {
      expect(await run(['lib']), usageError);
      expect(said, ['usage: dart run craft_gate:foreign_processes']);
    });
  });
}
