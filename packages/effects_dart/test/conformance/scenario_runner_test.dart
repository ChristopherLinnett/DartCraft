// The runner of the parent's conformance corpus, over a stand-in for the engine: what it sends,
// what it holds each answer to, and the words of each failure it finds. A deliberate wrong answer
// of the door fails the scenario it is held to, naming the step and the value.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/conformance/corpus.dart';
import '../../example/integration_test/conformance/scenario_runner.dart';
import '../../example/integration_test/engine_questions.dart';
import '../../example/integration_test/refusal_kind.dart';
import '../support/corpus_text.dart';
import '../support/engine_life.dart';
import '../support/recording_transport.dart';

/// Answers a request of the stand-in engine: what it throws is what the request fails with.
typedef Answer = Object? Function(String method, Map<String, Object?> params);

/// What a run of the runner is given, and what it started.
final class Rig {
  Rig({
    this.answer,
    this.onTheCPU,
    this.line,
    this.frameIn,
    this.frameInOnTheCPU,
    Map<String, List<int>>? files,
  }) : files = files ?? <String, List<int>>{} {
    root = Directory.systemTemp.createTempSync('conformance-runner-');
    addTearDown(() => root.deleteSync(recursive: true));
  }

  final Answer? answer;

  /// What an engine started after the first answers with, and what it answers a frame with: the
  /// runner makes a scenario held to the CPU's render twice, and its second making starts fresh
  /// engines after the first's.
  final Answer? onTheCPU;
  final FrameData Function(FrameLayout layout)? frameInOnTheCPU;
  final String? Function(String line)? line;

  /// What the engine answers a frame with, by its layout.
  final FrameData Function(FrameLayout layout)? frameIn;
  final Map<String, List<int>> files;
  late final Directory root;

  /// The transport of each engine the runner started, in order.
  final List<RecordingTransport> transports = <RecordingTransport>[];

  /// The folders and the GPU choice each engine was started with.
  final List<(Folders, GpuChoice)> starts = <(Folders, GpuChoice)>[];

  /// The start of an engine the next call of the runner makes. An engine started in the folder of
  /// the CPU's making answers with what the CPU's engine was told to answer with.
  Future<EffectsEngine> start(Folders folders, GpuChoice gpu) async {
    starts.add((folders, gpu));
    final bool again = folders.container.endsWith(' on the CPU');
    final Answer? answerOf = again ? onTheCPU ?? answer : answer;
    final RecordingTransport transport = RecordingTransport(
      answerRequest:
          answerOf ??
          (String method, Map<String, Object?> params) => <String, Object?>{},
      answerLine: line,
    );
    transport.life.frameIn = again ? frameInOnTheCPU ?? frameIn : frameIn;
    transports.add(transport);
    return EffectsEngine(transport);
  }

  ScenarioRunner get runner => ScenarioRunner(
    root: root,
    start: start,
    read: (String path) async =>
        files[path] ?? (throw StateError('the corpus has no file $path')),
    failures: refusals,
  );

  Future<Outcome> run(String corpus) async =>
      runner.run(Corpus.parse(corpus).scenarios.single);
}

/// The failures the runner is told an answer can report.
final List<ReportedFailure> refusals = ReportedFailure.listIn(refusalRules);

/// The words of the runner for [document], an answer of step [step] that reports a failure the scenario
/// states nothing of.
String unstated(Object? document, {int step = 0}) =>
    'step $step: the answer reports a failure the scenario states nothing of: ${shown(document)}';

/// A scenario with one step that makes the request `info` and holds [expects].
String info(String expects) => scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "info"
$expects''');

const String versionIs = '''
[[scenario.expect]]
step = 0
pointer = "/version"
equals = "0.24.1"
''';

/// Waits for the stand-in engine's job [index] to be listened to, which is when its reports are
/// heard.
Future<StandInJob> jobHeard(
  RecordingTransport transport, [
  int index = 0,
]) async {
  while (transport.life.jobs.length <= index ||
      !transport.life.jobs[index].isListened) {
    await Future<void>.delayed(Duration.zero);
  }
  return transport.life.jobs[index];
}

/// A half transparent pixel of no grey and one that is opaque, straight: what a straight pixel is
/// and what a premultiplied one is differ in the first alone.
const List<int> straight = <int>[255, 128, 64, 128, 10, 20, 30, 255];

/// The engine's PNG of [straight], which no encoder of `dart:ui` makes: it takes premultiplied
/// pixels, and a straight colour does not come back whole from one.
final Uint8List png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAAEUlEQVR42mP43+DQwCUi9x8AESADezeaFJsAAAAASUVORK5CYII=',
);

/// A frame of [bytes] in [layout], two pixels side by side.
FrameData frame(FrameLayout layout, List<int> bytes) => FrameData(
  width: 2,
  height: 1,
  bytes: Uint8List.fromList(bytes),
  layout: layout,
);

/// The engine whose straight pixels are [rgba] and whose PNG is [file].
FrameData Function(FrameLayout layout) answering({
  List<int> rgba = straight,
  List<int>? file,
}) =>
    (FrameLayout layout) =>
        frame(layout, layout == FrameLayout.rgba8Straight ? rgba : file ?? png);

/// A PNG of [levels], four to the pixel, every one opaque, which is what comes back whole from
/// the decoder the comparison reads with: opaque pixels are the same straight and premultiplied.
Future<Uint8List> opaquePng(int width, int height, List<int> levels) async {
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
    Uint8List.fromList(levels),
  );
  final ui.Codec codec = await ui.ImageDescriptor.raw(
    buffer,
    width: width,
    height: height,
    pixelFormat: ui.PixelFormat.rgba8888,
  ).instantiateCodec();
  final ui.Image image = (await codec.getNextFrame()).image;
  final Uint8List file = Uint8List.sublistView(
    (await image.toByteData(format: ui.ImageByteFormat.png))!,
  );
  image.dispose();
  codec.dispose();
  buffer.dispose();
  return file;
}

void main() {
  group('a step', () {
    test(
      'starts an engine afresh on the CPU in the folders of its scenario, '
      'whose working folders are hidden, and ends it with the step',
      () async {
        final Rig rig = Rig(
          answer: (String method, Map<String, Object?> params) =>
              <String, Object?>{'version': '0.24.1'},
        );
        final Outcome outcome = await rig.run(
          scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "info"
[[scenario.step]]
[scenario.step.host]
plugins = "plug-ins"
[[scenario.step.call]]
kind = "request"
method = "info"
$versionIs'''),
        );
        expect(outcome.failures, isEmpty);
        expect(outcome.steps, 2);
        expect(rig.starts, hasLength(2));
        final String container = Directory('${rig.root.path}/T1')
            .resolveSymbolicLinksSync();
        for (final (Folders folders, GpuChoice gpu) in rig.starts) {
          expect(gpu, GpuChoice.cpuOnly);
          expect(folders.container, container);
          expect(folders.bundle, container);
          expect(folders.config, '$container/.config');
          expect(folders.cache, '$container/.cache');
          expect(folders.models, '$container/.models');
          expect(folders.staged, '$container/.staged');
        }
        expect(rig.starts[0].$1.plugins, isNull);
        expect(rig.starts[1].$1.plugins, '$container/plug-ins');
        expect(
          rig.transports.map((RecordingTransport t) => t.life.hasEnded),
          <bool>[true, true],
        );
        expect(
          rig.transports.map(
            (RecordingTransport t) => t.requests.single.method,
          ),
          <String>['info', 'info'],
        );
      },
    );

    test(
      'that fails to start ends the scenario with the failure as its answer',
      () async {
        final Outcome outcome =
            await ScenarioRunner(
              root: Rig().root,
              start: (Folders folders, GpuChoice gpu) =>
                  throw const IoException(
                    'the folder',
                    message: 'cannot write the folder',
                  ),
              read: (String path) async => <int>[],
              failures: refusals,
            ).run(
              Corpus.parse(
                info('''
[[scenario.expect]]
step = 0
pointer = "/kind"
equals = "Io"
'''),
              ).scenarios.single,
            );
        expect(outcome.failures, isEmpty);
      },
    );
  });

  group('holds each answer to what the corpus says', () {
    test('a number is the same number written either way', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) =>
            <String, Object?>{'commands': 764.0, 'version': '0.24.1'},
      );
      final Outcome outcome = await rig.run(
        info('''
[[scenario.expect]]
step = 0
pointer = "/commands"
equals = 764
$versionIs'''),
      );
      expect(outcome.failures, isEmpty);
      expect(outcome.checks, 2);
    });

    test('a wrong answer of the door fails the scenario, naming the step and '
        'the value', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) =>
            <String, Object?>{'version': '0.0.0'},
      );
      final Outcome outcome = await rig.run(info(versionIs));
      expect(outcome.failures, <String>[
        'step 0 /version: found "0.0.0", expected "0.24.1"',
      ]);
    });

    test('a value that is not there, a count that is not the answer\'s, a '
        'value that holds no items, a document the step did not print: '
        'each fails in its own words', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) =>
            <String, Object?>{
              'items': <Object?>[1, 2],
              'name': 'x',
            },
      );
      final Outcome outcome = await rig.run(
        info('''
[[scenario.expect]]
step = 0
pointer = "/missing"
equals = 1
[[scenario.expect]]
step = 0
pointer = "/items"
length = 3
[[scenario.expect]]
step = 0
pointer = "/name"
length = 1
[[scenario.expect]]
step = 0
output = 2
pointer = ""
length = 1
[[scenario.expect]]
step = 0
pointer = "/items/1"
equals = 3
[[scenario.expect]]
step = 0
pointer = "/items"
length = 2
'''),
      );
      expect(outcome.failures, <String>[
        'step 0 /missing: the output has no such value',
        'step 0 /items: holds 2 items, expected 3',
        'step 0 /name: found "x", which holds no items',
        'step 0 : the step printed 1 documents, none at 2',
        'step 0 /items/1: found 2, expected 3',
      ]);
    });

    test('a text it must hold in part, and whatever else it says, and no value that is no text', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) =>
            <String, Object?>{'said': 'it "broke" here', 'count': 10},
      );
      String holds(String pointer, String text) =>
          '''
[[scenario.expect]]
step = 0
pointer = "$pointer"
contains = '$text'
''';
      final Outcome outcome = await rig.run(
        info(
          '${holds('/said', '"broke"')}${holds('/said', '"Broke"')}${holds('/count', '1')}',
        ),
      );
      expect(outcome.failures, <String>[
        r'step 0 /said: found "it \"broke\" here", which does not hold the text "\"Broke\""',
        'step 0 /count: found 10, which does not hold the text "1"',
      ]);
      expect(outcome.checks, 3);
    });

    test('a failure of the plug-in is an answer when the scenario states its '
        'kind or its words, which are the engine\'s', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) =>
            throw const NotFoundException(
              'no such comp',
              message: 'no such comp',
            ),
      );
      for (final (String pointer, String value) in <(String, String)>[
        ('/kind', 'NotFound'),
        ('/error', 'no such comp'),
      ]) {
        final Outcome outcome = await rig.run(
          info(
            '[[scenario.expect]]\nstep = 0\npointer = "$pointer"\nequals = "$value"\n',
          ),
        );
        expect(outcome.failures, isEmpty, reason: pointer);
      }
    });

    test('a failure of the plug-in that no expectation states fails the '
        'scenario', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) =>
            throw const CommandFailedException(
              'a.command',
              'it broke',
              message: 'a.command: it broke',
            ),
      );
      final Outcome outcome = await rig.run(info(''));
      expect(outcome.failures, <String>[
        unstated(<String, Object?>{
          'error': 'a.command: it broke',
          'kind': 'CommandFailed',
        }),
      ]);
    });

    test('an answer that reports a failure ends its step as a refusal does, '
        'and fails the scenario that states nothing of it', () async {
      const Map<String, Object?> failed = <String, Object?>{'ok': false};
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) => failed,
      );
      String replayThenInfo([String expects = '']) => scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "replay"
[[scenario.step.call]]
kind = "request"
method = "info"
$expects''');
      expect((await rig.run(replayThenInfo())).failures, <String>[
        unstated(failed),
      ]);
      expect(
        rig.transports.single.requests.map((Sent sent) => sent.method),
        <String>['replay'],
      );
      final Outcome stated = await rig.run(
        replayThenInfo(
          '[[scenario.expect]]\nstep = 0\npointer = "/ok"\nequals = false\n',
        ),
      );
      expect(stated.failures, isEmpty);
    });
  });

  group('stages what a scenario needs', () {
    test('a path of a step that says where the scenario\'s folder is leads '
        'into it', () async {
      final Rig rig = Rig(
        files: <String, List<int>>{'fixtures/a': utf8.encode('line one\n')},
        frameIn: answering(),
      );
      final Outcome outcome = await rig.run(
        scenario('''
[[scenario.fixture]]
from = "fixtures/a"
to = "in/a"
[[scenario.step]]
[scenario.step.host]
plugins = "<container>/plug-ins"
[[scenario.step.call]]
kind = "request"
method = "replay"
files = { script = "<container>/in/a" }
[[scenario.step.call]]
kind = "frame"
format = "png"
out = "<container>/in/frame.png"
[[scenario.folder]]
path = "in"
holds = ["a", "frame.png"]
'''),
      );
      expect(outcome.failures, isEmpty);
      expect(
        jsonDecode(rig.transports.single.requests.single.json),
        <String, Object?>{'script': 'line one\n'},
      );
      final Folders folders = rig.starts.single.$1;
      expect(folders.plugins, '${folders.container}/./plug-ins');
    });

    test('a fixture is placed, with the folder written into it when it names '
        'the container, and a file\'s text is a parameter', () async {
      final Rig rig = Rig(
        files: <String, List<int>>{
          'fixtures/values.json': utf8.encode('{"at":"<container>/a"}'),
          'fixtures/raw.bin': <int>[0, 255, 1],
          'fixtures/script.jsonl': utf8.encode('line one\n'),
        },
        answer: (String method, Map<String, Object?> params) =>
            <String, Object?>{'sent': params},
      );
      final Outcome outcome = await rig.run('''
[[scenario]]
id = "T1"
title = "a title"
sides = "plugin"
[[scenario.fixture]]
from = "fixtures/values.json"
to = "values.json"
names_container = true
[[scenario.fixture]]
from = "fixtures/raw.bin"
to = "sub/raw.bin"
[[scenario.fixture]]
from = "fixtures/script.jsonl"
to = "script.jsonl"
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "replay"
params = { keepGoing = true, where = "<container>/out" }
files = { script = "script.jsonl" }
[[scenario.expect]]
step = 0
pointer = "/sent/script"
equals = "line one\\n"
[[scenario.expect]]
step = 0
pointer = "/sent/keepGoing"
equals = true
''');
      expect(outcome.failures, isEmpty);
      final String container = Directory('${rig.root.path}/T1')
          .resolveSymbolicLinksSync();
      expect(
        File('$container/values.json').readAsStringSync(),
        '{"at":"$container/a"}',
      );
      expect(File('$container/sub/raw.bin').readAsBytesSync(), <int>[
        0,
        255,
        1,
      ]);
      expect(
        jsonDecode(rig.transports.single.requests.single.json),
        <String, Object?>{
          'keepGoing': true,
          'where': '$container/out',
          'script': 'line one\n',
        },
      );
    });

    test(
      'a file a parameter takes that does not read fails the call, as a refusal '
      'of the plug-in does: an answer where the scenario judges its kind',
      () async {
        const String replay = '''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "replay"
files = { script = "script.jsonl" }
''';
        final Rig rig = Rig();
        expect((await rig.run(scenario(replay))).failures, <String>[
          unstated(<String, Object?>{
            'error': 'cannot read script.jsonl: Cannot open file',
            'kind': 'Io',
          }),
        ]);
        expect(rig.transports.single.requests, isEmpty);
        final Outcome judged = await Rig().run(
          scenario('''
$replay
[[scenario.expect]]
step = 0
pointer = "/kind"
equals = "Io"
'''),
        );
        expect(judged.failures, isEmpty);
      },
    );
  });

  group('a step that cannot be judged', () {
    const String twoSteps = '''
[[scenario.step]]
stdin = ["hello"]
[[scenario.step.call]]
kind = "mcp"
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "info"
[[scenario.expect]]
step = 1
pointer = "/version"
equals = "0.24.1"
''';

    test('ends the scenario, since what it should have left is not there to check, '
        'and its engine with it', () async {
      final Rig rig = Rig(line: (String line) => 'no JSON');
      final Outcome outcome = await rig.run(scenario(twoSteps));
      expect(outcome.failures, <String>[
        'step 0: `mcp` answered a line that is no JSON: no JSON',
      ]);
      expect(outcome.steps, 0);
      expect(rig.transports.single.life.hasEnded, isTrue);
    });

    test('keeps its own failure when its engine\'s end does not answer in the step\'s time, and '
        'leaves that end to the tear-down', () async {
      final Outcome outcome = await ScenarioRunner(
        root: Rig().root,
        start: (Folders folders, GpuChoice gpu) async =>
            EffectsEngine(_EndGivenUp(answerLine: (String line) => 'no JSON')),
        read: (String path) async => <int>[],
        failures: refusals,
      ).run(Corpus.parse(scenario(twoSteps)).scenarios.single);
      expect(outcome.failures, <String>[
        'step 0: `mcp` answered a line that is no JSON: no JSON',
      ]);
    });

    test('counts the steps before it that ran', () async {
      final Rig rig = Rig(line: (String line) => '{}');
      final Outcome outcome = await rig.run(scenario(twoSteps));
      expect(outcome.failures, <String>[
        'step 1 /version: the output has no such value',
      ]);
      expect(outcome.steps, 2);
    });
  });

  test('an engine that does not end cleanly fails the scenario', () async {
    late final Rig rig;
    rig = Rig(
      answer: (String method, Map<String, Object?> params) {
        rig.transports.single.failure = const IoException(
          'the folder',
          message: 'the folder is gone',
        );
        return <String, Object?>{};
      },
    );
    expect((await rig.run(info(''))).failures, <String>[
      'step 0: the engine did not end cleanly: the folder is gone',
    ]);
  });

  group('mcp', () {
    test('sends each line of the step with the folder written in, and prints '
        'each reply that is one as a document', () async {
      final List<String> lines = <String>[];
      final Rig rig = Rig(
        line: (String line) {
          lines.add(line);
          return line.contains('notification')
              ? null
              : '{"id":${lines.length}}';
        },
      );
      final Outcome outcome = await rig.run('''
[[scenario]]
id = "T1"
title = "a title"
sides = "plugin"
[[scenario.step]]
stdin = ['{"root":"<container>"}', '{"notification":1}', '{"third":3}']
[[scenario.step.call]]
kind = "mcp"
[[scenario.expect]]
step = 0
output = 1
pointer = "/id"
equals = 3
''');
      final String container = Directory('${rig.root.path}/T1')
          .resolveSymbolicLinksSync();
      expect(lines, <String>[
        '{"root":"$container"}',
        '{"notification":1}',
        '{"third":3}',
      ]);
      expect(outcome.failures, isEmpty);
    });

    test('sends each line after one whose reply reports a failure, as the '
        'parent\'s runners do, and makes no later call of the step', () async {
      final List<String> lines = <String>[];
      final Rig rig = Rig(
        line: (String line) {
          lines.add(line);
          return lines.length == 1
              ? '{"jsonrpc":"2.0","id":1,"result":{"isError":true}}'
              : '{"jsonrpc":"2.0","id":2,"result":{}}';
        },
      );
      final Outcome outcome = await rig.run(
        scenario('''
[[scenario.step]]
stdin = ['{"id":1}', '{"id":2}']
[[scenario.step.call]]
kind = "mcp"
[[scenario.step.call]]
kind = "request"
method = "info"
[[scenario.expect]]
step = 0
output = 0
pointer = "/result/isError"
equals = true
[[scenario.expect]]
step = 0
output = 1
pointer = "/id"
equals = 2
'''),
      );
      expect(lines, <String>['{"id":1}', '{"id":2}']);
      expect(rig.transports.single.requests, isEmpty);
      expect(outcome.failures, isEmpty);
    });
  });

  group('what the steps leave', () {
    Answer writing(String name, String content) =>
        (String method, Map<String, Object?> params) {
          final String at = (params['at']! as String);
          File('$at/$name')
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(content);
          // The engine's own working files, which a rule about the folder never counts.
          File('$at/.hidden').writeAsStringSync('working');
          return <String, Object?>{};
        };

    String writes(String rules) => scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "write"
params = { at = "<container>" }
$rules''');

    test('a folder holds the names the rule says, apart from the engine\'s own '
        'working files, which start with a dot', () async {
      final Rig rig = Rig(answer: writing('out.mp4', 'movie'));
      final Outcome outcome = await rig.run(
        writes('''
[[scenario.folder]]
path = "."
holds = ["out.mp4"]
[[scenario.folder]]
path = "."
holds = ["out.mp4", "second.mp4"]
[[scenario.folder]]
path = "gone"
holds = []
'''),
      );
      expect(outcome.failures, <String>[
        '. holds ["out.mp4"], expected ["out.mp4","second.mp4"]',
        'gone: cannot read the folder',
      ]);
    });

    test('a folder holds the names the rule says in whatever order either has them', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) {
          for (final String name in <String>['c.mp4', 'a.mp4', 'b.mp4']) {
            File('${params['at']}/$name').writeAsStringSync(name);
          }
          return <String, Object?>{};
        },
      );
      final Outcome outcome = await rig.run(
        writes('''
[[scenario.folder]]
path = "."
holds = ["b.mp4", "c.mp4", "a.mp4"]
'''),
      );
      expect(outcome.failures, isEmpty);
    });

    test('a file a comparison names must be there and hold something, and a '
        'folder must hold a file', () async {
      final Rig rig = Rig(answer: writing('empty.bin', ''));
      final Outcome outcome = await rig.run(
        writes('''
[[scenario.compare]]
kind = "identical"
actual = "empty.bin"
reference = "empty.bin"
[[scenario.compare]]
kind = "json"
actual = "missing.json"
reference = "missing.json"
'''),
      );
      expect(outcome.failures, <String>[
        'empty.bin: is empty',
        'missing.json: the step wrote no such file',
      ]);
      expect(outcome.withheld, 2);
    });

    test(
      'every comparison with the oracle is counted as left to the desktop, of '
      'what the sides print and of what they write',
      () async {
        final Outcome outcome = await Rig(answer: writing('out.bin', 'out'))
            .run(
              scenario('''
[[scenario.step]]
args = ["write"]
[[scenario.step.call]]
kind = "request"
method = "write"
params = { at = "<container>" }
[[scenario.same]]
kind = "output"
step = 0
[[scenario.same]]
kind = "timings"
step = 0
[[scenario.compare]]
kind = "identical"
actual = "out.bin"
reference = "out.bin"
''', sides: 'both'),
            );
        expect(outcome.failures, isEmpty);
        expect(outcome.withheld, 3);
        expect(outcome.checks, 1);
      },
    );

    test('a file that holds something passes, and so does a folder with a file '
        'in it', () async {
      final Rig rig = Rig(answer: writing('seq/frame.png', 'png'));
      final Outcome outcome = await rig.run(
        writes('''
[[scenario.compare]]
kind = "identical"
actual = "seq"
reference = "seq"
[[scenario.compare]]
kind = "identical"
actual = "seq/frame.png"
reference = "seq/frame.png"
'''),
      );
      expect(outcome.failures, isEmpty);
    });
  });

  group('a frame call', () {
    String frameOf(String format, {String out = 'frame.png'}) =>
        '''
[[scenario.step]]
[[scenario.step.call]]
kind = "frame"
params = { time = 2, path = "<container>/in.ecproj" }
format = "$format"
out = "$out"
[[scenario.expect]]
step = 0
pointer = "/width"
equals = 2
''';

    test('asks the engine for the frame with the folder written into its '
        'parameters, in the layout of its format, and writes the engine\'s own '
        'PNG as it is', () async {
      final Rig rig = Rig(frameIn: answering());
      final Outcome outcome = await rig.run(scenario(frameOf('png')));
      expect(outcome.failures, isEmpty);
      final EngineLife life = rig.transports.single.life;
      final String container = Directory('${rig.root.path}/T1')
          .resolveSymbolicLinksSync();
      final Map<String, Object?> sent = <String, Object?>{
        'time': 2,
        'path': '$container/in.ecproj',
      };
      // The second is the other layout, which the frame is held to.
      expect(life.frames, <Map<String, Object?>>[sent, sent]);
      expect(life.frameLayouts, <FrameLayout>[
        FrameLayout.png,
        FrameLayout.rgba8Straight,
      ]);
      expect(File('$container/frame.png').readAsBytesSync(), png);
      expect(outcome.checks, 1);
    });

    test('asks for straight pixels for a format of straight RGBA, and writes a '
        'PNG of them that holds their colours and their alpha', () async {
      final Rig rig = Rig(frameIn: answering());
      final Outcome outcome = await rig.run(scenario(frameOf('rgba8')));
      expect(outcome.failures, isEmpty);
      final String container = Directory('${rig.root.path}/T1')
          .resolveSymbolicLinksSync();
      expect(rig.transports.single.life.frameLayouts, <FrameLayout>[
        FrameLayout.rgba8Straight,
        FrameLayout.png,
      ]);
      final ui.Codec codec = await ui.instantiateImageCodec(
        File('$container/frame.png').readAsBytesSync(),
      );
      addTearDown(codec.dispose);
      final ui.Image image = (await codec.getNextFrame()).image;
      addTearDown(image.dispose);
      final ByteData? written = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      expect(Uint8List.sublistView(written!), <Matcher>[
        for (final int byte in straight) closeTo(byte, 1),
      ]);
    });

    final Map<String, (FrameData Function(FrameLayout), String)> wrongAnswers =
        <String, (FrameData Function(FrameLayout), String)>{
          'premultiplied pixels for straight ones': (
            answering(rgba: <int>[128, 64, 32, 128, 10, 20, 30, 255]),
            'the pixel at 0, 0 is ',
          ),
          'straight pixels in the other order': (
            answering(rgba: <int>[64, 128, 255, 128, 30, 20, 10, 255]),
            'the pixel at 0, 0 is ',
          ),
          'a pixel two levels off': (
            answering(rgba: <int>[255, 128, 64, 128, 10, 22, 30, 255]),
            'the pixel at 1, 0 is ',
          ),
        };
    wrongAnswers.forEach((
      String name,
      (FrameData Function(FrameLayout), String) wrong,
    ) {
      for (final (String format, String asked, String other)
          in <(String, String, String)>[
            ('png', 'png', 'rgba8Straight'),
            ('rgba8', 'rgba8Straight', 'png'),
          ]) {
        test('answered with $name fails the step of a $format by name, and '
            'writes nothing', () async {
          final Rig rig = Rig(frameIn: wrong.$1);
          final Outcome outcome = await rig.run(scenario(frameOf(format)));
          expect(
            outcome.failures.single,
            startsWith(
              'step 0: the frame as $asked is not the frame as $other: ${wrong.$2}',
            ),
          );
          expect(File('${rig.root.path}/T1/frame.png').existsSync(), isFalse);
        });
      }
    });

    test('answered with a PNG that does not read, or one of another size than '
        'the frame says, fails the step by name', () async {
      expect(
        (await Rig(frameIn: answering(file: <int>[1, 2, 3]))
                .run(scenario(frameOf('png'))))
            .failures
            .single,
        startsWith('step 0: cannot read the png: '),
      );
      expect(
        (await Rig(
          frameIn: (FrameLayout layout) =>
              FrameData(width: 2, height: 2, bytes: png, layout: layout),
        ).run(scenario(frameOf('png')))).failures.single,
        'step 0: the png is 2 by 1, and the frame says 2 by 2',
      );
    });

    test('of a template asks the other layout with the frame parameters alone, which render '
        'the instance the first frame left active, and not with a request that would make a '
        'second one', () async {
      final Rig rig = Rig(frameIn: answering());
      final Outcome outcome = await rig.run(
        scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "frame"
params = { template = "<container>/card.ectemplate", values = { Name = "Sam" }, frame = { time = 1 } }
format = "png"
out = "frame.png"
[[scenario.expect]]
step = 0
pointer = "/width"
equals = 2
'''),
      );
      expect(outcome.failures, isEmpty);
      final EngineLife life = rig.transports.single.life;
      final String container = Directory('${rig.root.path}/T1')
          .resolveSymbolicLinksSync();
      expect(life.frames, <Map<String, Object?>>[
        <String, Object?>{
          'template': '$container/card.ectemplate',
          'values': <String, Object?>{'Name': 'Sam'},
          'frame': <String, Object?>{'time': 1},
        },
        // The frame parameters on their own: the request sent twice would import the template
        // twice, and the scenario would end holding a second instance the call made once.
        <String, Object?>{'time': 1},
      ]);
      expect(life.frameLayouts, <FrameLayout>[
        FrameLayout.png,
        FrameLayout.rgba8Straight,
      ]);
    });

    for (final (String format, String asked, String sizes)
        in <(String, String, String)>[
          ('png', 'png', 'is 2 by 1, and as rgba8Straight it is 1 by 2'),
          ('rgba8', 'rgba8Straight', 'is 1 by 2, and as png it is 2 by 1'),
        ]) {
      test('whose other answer is of another shape than the frame is, with the same bytes, '
          'fails the step of a $format by name and writes nothing', () async {
        // The same two pixels side by side and one above the other are the same bytes, so only
        // the shapes being told apart can fail this pair: each answer is of the size it says.
        final Rig rig = Rig(
          frameIn: (FrameLayout layout) => layout == FrameLayout.rgba8Straight
              ? FrameData(
                  width: 1,
                  height: 2,
                  bytes: Uint8List.fromList(straight),
                  layout: layout,
                )
              : frame(layout, layout == FrameLayout.png ? png : straight),
        );
        final Outcome outcome = await rig.run(scenario(frameOf(format)));
        expect(
          outcome.failures.single,
          startsWith('step 0: the frame as $asked $sizes'),
        );
        expect(File('${rig.root.path}/T1/frame.png').existsSync(), isFalse);
      });
    }

    test('whose file cannot be written is the plug-in\'s `Io` failure, in the '
        'words the parents\' runners use, a folder that is not there '
        'too', () async {
      for (final String out in <String>['frame.png', 'none/frame.png']) {
        final Rig rig = Rig(frameIn: answering());
        // A folder where the file goes.
        Directory('${rig.root.path}/T1/frame.png').createSync(recursive: true);
        final Outcome outcome = await rig.run(
          scenario(frameOf('png', out: out)),
        );
        expect(outcome.failures, hasLength(2));
        // What a step that failed printed is no frame's size.
        expect(
          outcome.failures.first,
          'step 0 /width: the output has no such value',
        );
        expect(
          outcome.failures.last,
          allOf(
            startsWith(
              'step 0: the answer reports a failure the scenario states nothing of: '
              '{"error":"cannot write $out: ',
            ),
            endsWith('"kind":"Io"}'),
          ),
        );
      }
    });
  });

  group('a call that reports progress', () {
    const String export = '''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "export"
params = { output = "<container>/out.mp4" }
''';

    Answer queue(List<String> statuses) =>
        (String method, Map<String, Object?> params) =>
            params['command'] == 'renderQueue.list'
            ? <String, Object?>{
                'items': <Object?>[
                  for (final String status in statuses)
                    <String, Object?>{'status': status},
                ],
              }
            : <String, Object?>{};

    test('is a job, and its answer is the step\'s', () async {
      final Rig rig = Rig(answer: queue(<String>[]));
      final Future<Outcome> outcome = rig.run(
        '${scenario('$export'
        'progress = {}\n')}'
        '[[scenario.expect]]\nstep = 0\npointer = "/rendered"\nlength = 1\n',
      );
      final StandInJob job = await jobHeard(rig.transports.single);
      job.finish(<String, Object?>{
        'rendered': <Object?>['a'],
      });
      expect((await outcome).failures, isEmpty);
      expect(job.method, 'export');
      expect(job.params, <String, Object?>{
        'output':
            '${Directory('${rig.root.path}/T1').resolveSymbolicLinksSync()}/out.mp4',
      });
      expect(job.cancels, 0);
    });

    String stopping(String more) => scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "export"
progress = { cancel_at = 0.5 }
$more''');

    test('whose stop could not be told is no answer of the call, and never '
        'passes', () async {
      final Rig rig = Rig(answer: queue(<String>['Done']));
      final Future<Outcome> outcome = rig.run(
        stopping(
          '[[scenario.expect]]\nstep = 0\npointer = "/kind"\nequals = "Io"',
        ),
      );
      final StandInJob job = await jobHeard(rig.transports.single)
        ..cancelFailure = const IoException('x', message: 'no bridge');
      job.report(5, 10);
      await pumpEventQueue();
      job.finish(<String, Object?>{});
      expect((await outcome).failures, <String>[
        'step 0: the job could not be told to stop: no bridge',
      ]);
    });

    test('that the listener stops at its fraction, and the render queue says '
        'the export met the stop, answers Cancelled', () async {
      final Rig rig = Rig(answer: queue(<String>['Done', 'UserStopped']));
      final Future<Outcome> outcome = rig.run(
        stopping(
          '[[scenario.expect]]\nstep = 0\npointer = "/kind"\nequals = "Cancelled"',
        ),
      );
      final StandInJob job = await jobHeard(rig.transports.single);
      job.report(4, 10);
      expect(
        job.cancels,
        0,
        reason: 'a report short of the fraction stops nothing',
      );
      job.report(5, 10);
      job.report(6, 10);
      expect((await outcome).failures, isEmpty);
      expect(
        job.cancels,
        1,
        reason: 'the first report at the fraction stops, once',
      );
    });

    test('whose export rendered every frame before the stop reached it is the '
        'race the SDK cannot hold, and never passes', () async {
      final Rig rig = Rig(answer: queue(<String>['Done']));
      final Future<Outcome> outcome = rig.run(stopping(''));
      final StandInJob job = await jobHeard(rig.transports.single);
      job.report(5, 10);
      expect((await outcome).failures, <String>[
        'step 0: the stop came at 5 of 10 frames, and the render queue says ["Done"], with no export '
            '"UserStopped": every frame was rendered before the stop reached the export, so the '
            'export won the race, which the SDK has no way to hold',
      ]);
    });

    test('that answers before it reached the fraction was never stopped, and '
        'never passes', () async {
      final Rig rig = Rig(answer: queue(<String>['Done']));
      final Future<Outcome> outcome = rig.run(stopping(''));
      final StandInJob job = await jobHeard(rig.transports.single);
      job.report(1, 10);
      job.finish(<String, Object?>{});
      expect((await outcome).failures, <String>[
        'step 0: the call answered before its export reached 0.5 of its frames, so no stop reached it: '
            'the export won the race, which the SDK has no way to hold',
      ]);
    });
  });

  group('a scenario the runner cannot make', () {
    test('a frame call whose parameters are no object fails by the scenario\'s id and '
        'sends nothing', () async {
      final Rig rig = Rig();
      final Outcome outcome = await rig.run(
        scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "frame"
params = [1]
format = "png"
out = "frame.png"'''),
      );
      expect(outcome.failures, <String>[
        'T1 sends frame parameters that are no object, which this runner cannot make: it is '
            'left out, with its reason, or it fails',
      ]);
      expect(rig.starts, isEmpty);
    });

    test('a request whose parameters are no object fails by the scenario\'s id and '
        'sends nothing', () async {
      final Rig rig = Rig();
      final Outcome outcome = await rig.run(
        scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "replay"
params = [1]'''),
      );
      expect(outcome.failures, <String>[
        'T1 sends `replay` parameters that are no object, which this runner cannot make: it is '
            'left out, with its reason, or it fails',
      ]);
      expect(rig.starts, isEmpty);
    });
  });

  group('a scenario held to the CPU\'s render', () {
    /// The engine's `info` where it renders on the GPU: its session names the adapter it holds,
    /// and `/gpu` names the same.
    Object? rendersOnTheGPU(String method, Map<String, Object?> params) =>
        method != EngineMethods.info
        ? <String, Object?>{}
        : <String, Object?>{
            'project': <String, Object?>{
              'renderer': <String, Object?>{'adapter': 'Apple M4'},
            },
            'gpu': 'Apple M4',
          };

    /// The engine's `info` where it renders on the CPU: no adapter is named, and `/gpu` says in
    /// words what there is none of.
    Object? rendersOnTheCPU(String method, Map<String, Object?> params) =>
        method != EngineMethods.info
        ? <String, Object?>{}
        : <String, Object?>{'gpu': 'no GPU on this machine'};

    /// A scenario the corpus asks of the GPU and holds one file's pixels to a tolerance: the
    /// runner makes it once as its step asks and once on the CPU. [before] holds whole steps
    /// written before the one that asks for the GPU.
    String renders({String tolerance = '', String before = ''}) => scenario('''
$before[[scenario.step]]
[scenario.step.host]
gpu = true
[[scenario.step.call]]
kind = "frame"
params = { time = 2 }
format = "png"
out = "frame.png"
[[scenario.compare]]
kind = "pixels"
actual = "frame.png"
reference = "frame.png"
$tolerance''');

    /// The corpus's own words for one tolerance of pixels, the cap left out when it is none.
    String toleranceOf(int levels, double allowed, [int? cap]) =>
        'tolerance = $levels\nallowed_fraction = $allowed'
        '${cap == null ? '' : '\ncap = $cap'}';

    /// A frame of [bytes] in [layout], [width] by [height].
    FrameData sized(
      int width,
      int height,
      FrameLayout layout,
      List<int> bytes,
    ) => FrameData(
      width: width,
      height: height,
      bytes: Uint8List.fromList(bytes),
      layout: layout,
    );

    /// The engine that answers a frame with the PNG of these opaque [levels], [width] by [height]:
    /// opaque pixels are the same straight and premultiplied, so both layouts are one picture.
    Future<FrameData Function(FrameLayout layout)> answeringPng(
      int width,
      int height,
      List<int> levels,
    ) async {
      final Uint8List file = await opaquePng(width, height, levels);
      return (FrameLayout layout) => sized(
        width,
        height,
        layout,
        layout == FrameLayout.png ? file : levels,
      );
    }

    test(
      'starts its engine on the GPU, asks it where it renders after the start '
      'that started it, and makes the CPU\'s run in a folder of its own',
      () async {
        final Rig rig = Rig(
          answer: rendersOnTheGPU,
          onTheCPU: rendersOnTheCPU,
          frameIn: answering(),
        );
        final Outcome outcome = await rig.run(renders());
        expect(outcome.failures, isEmpty);
        expect(
          <GpuChoice>[for (final (Folders _, GpuChoice gpu) in rig.starts) gpu],
          <GpuChoice>[GpuChoice.preferred, GpuChoice.cpuOnly],
        );
        final String container = Directory('${rig.root.path}/T1')
            .resolveSymbolicLinksSync();
        final String onTheCPU = Directory('${rig.root.path}/T1 on the CPU')
            .resolveSymbolicLinksSync();
        expect(rig.starts.last.$1.container, onTheCPU);
        expect(File('$container/frame.png').readAsBytesSync(), png);
        expect(File('$onTheCPU/frame.png').readAsBytesSync(), png);
        // The only request of either run is where it renders: a frame crosses no request.
        for (final RecordingTransport transport in rig.transports) {
          expect(transport.requests.map((Sent sent) => sent.method), <String>[
            EngineMethods.info,
          ]);
        }
        expect(outcome.rendersOn, <Object?>[
          'Apple M4',
          'no GPU on this machine',
        ]);
        expect(outcome.checks, 2);
        expect(outcome.withheld, 0);
      },
    );

    test('a step that does not ask for the GPU makes its own call and is told '
        'nowhere: only the step that asked gives the engine\'s words, once a pass', () async {
      final Rig rig = Rig(
        answer: rendersOnTheGPU,
        onTheCPU: rendersOnTheCPU,
        frameIn: answering(),
      );
      final Outcome outcome = await rig.run(
        renders(
          before: '''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "noop"
''',
        ),
      );
      expect(outcome.failures, isEmpty);
      // Where each step that asked for the GPU rendered, and then where each rendered on the
      // CPU's making: the step that never asked is in none of it, and its engine was never
      // asked where it renders.
      expect(outcome.rendersOn, <Object?>[
        'Apple M4',
        'no GPU on this machine',
      ]);
      expect(
        rig.transports.first.requests.map((Sent sent) => sent.method),
        <String>['noop'],
      );
      expect(outcome.steps, 2);
    });

    test(
      'a step that asks for the GPU on an engine that renders on the CPU fails '
      'by name, with the engine\'s words for why, and sends nothing else',
      () async {
        final Rig rig = Rig(answer: rendersOnTheCPU, frameIn: answering());
        final Outcome outcome = await rig.run(renders());
        expect(outcome.failures, <String>[
          'step 0: the step needs the GPU, and the engine renders on the CPU: '
              '"no GPU on this machine"',
        ]);
        expect(rig.starts.single.$2, GpuChoice.preferred);
        expect(rig.transports.single.life.frames, isEmpty);
        expect(outcome.steps, 0);
      },
    );

    /// What an engine answers with [answer] once its GPU has started, `info` being asked [asks] times
    /// while it starts.
    Answer startingFor(int asks, Answer answer) {
      int asked = 0;
      return (String method, Map<String, Object?> params) =>
          method == EngineMethods.info && asked++ < asks
          ? <String, Object?>{'gpu': gpuStarting}
          : answer(method, params);
    }

    test('a step that asks for the GPU is judged once the GPU has started, by '
        'where the engine renders then', () async {
      for (final (Answer settled, List<String> failures)
          in <(Answer, List<String>)>[
            (rendersOnTheGPU, <String>[]),
            (
              rendersOnTheCPU,
              <String>[
                'step 0: the step needs the GPU, and the engine renders on the '
                    'CPU: "no GPU on this machine"',
              ],
            ),
          ]) {
        final Rig rig = Rig(
          answer: startingFor(2, settled),
          onTheCPU: rendersOnTheCPU,
          frameIn: answering(),
        );
        expect((await rig.run(renders())).failures, failures);
        expect(
          rig.transports.first.requests.map((Sent sent) => sent.method),
          List<String>.filled(3, EngineMethods.info),
        );
      }
    });

    test('a GPU that never starts fails the wait for it, with the engine\'s '
        'words', () async {
      final EffectsEngine engine = EffectsEngine(
        RecordingTransport(
          answerRequest: startingFor(1 << 30, rendersOnTheGPU),
        ),
      );
      await expectLater(
        infoOnceTheGpuStarted(engine, within: const Duration(milliseconds: 50)),
        throwsA(
          isA<TestFailure>().having(
            (TestFailure failure) => failure.message,
            'message',
            allOf(
              contains('the start of the engine\'s GPU'),
              contains(gpuStarting),
            ),
          ),
        ),
      );
    });

    test('an engine that renders on the CPU and says nothing of why is told as '
        'saying nothing of why', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) =>
            <String, Object?>{},
        frameIn: answering(),
      );
      final Outcome outcome = await rig.run(renders());
      expect(outcome.failures, <String>[
        'step 0: the step needs the GPU, and the engine renders on the CPU: '
            'it says nothing of why',
      ]);
    });

    test("the CPU's render made on the GPU fails by name, with the adapter the "
        'engine names', () async {
      final Rig rig = Rig(
        answer: rendersOnTheGPU,
        onTheCPU: rendersOnTheGPU,
        frameIn: answering(),
      );
      final Outcome outcome = await rig.run(renders());
      expect(outcome.failures, <String>[
        'step 0: the step\'s render on the CPU is on the GPU, "Apple M4"',
      ]);
      expect(outcome.steps, 1);
    });

    test('a scenario that fails as the GPU made it is made on the CPU all the '
        'same, and each failure tells which made it', () async {
      Object? refusesOnTheGPU(String method, Map<String, Object?> params) {
        if (method == EngineMethods.info) {
          return rendersOnTheGPU(method, params);
        }
        throw const NotFoundException('nothing', message: 'no such thing');
      }

      Object? refusesOnTheCPU(String method, Map<String, Object?> params) {
        if (method == EngineMethods.info) {
          return rendersOnTheCPU(method, params);
        }
        throw const NotFoundException('nothing', message: 'no such thing');
      }

      final Rig rig = Rig(answer: refusesOnTheGPU, onTheCPU: refusesOnTheCPU);
      final Outcome outcome = await rig.run(
        scenario('''
[[scenario.step]]
[scenario.step.host]
gpu = true
[[scenario.step.call]]
kind = "request"
method = "open"
[[scenario.compare]]
kind = "pixels"
actual = "frame.png"
reference = "frame.png"'''),
      );
      final String failed = unstated(<String, Object?>{
        'error': 'no such thing',
        'kind': 'NotFound',
      });
      expect(outcome.failures, <String>[
        'on the CPU: $failed',
        failed,
        'frame.png: the step wrote no such file',
      ]);
      expect(outcome.steps, 1);
    });

    test(
      'pixels past the tolerance in more than the allowed fraction fail by the '
      'count and both percentages',
      () async {
        final List<int> ours = <int>[200, 20, 20, 255, 20, 200, 20, 255];
        final List<int> theirs = <int>[202, 20, 20, 255, 20, 200, 20, 255];
        final Rig rig = Rig(
          answer: rendersOnTheGPU,
          onTheCPU: rendersOnTheCPU,
          frameIn: answering(rgba: ours, file: await opaquePng(2, 1, ours)),
          frameInOnTheCPU: answering(
            rgba: theirs,
            file: await opaquePng(2, 1, theirs),
          ),
        );
        final Outcome outcome = await rig.run(
          renders(tolerance: toleranceOf(1, 0.003, 4)),
        );
        expect(outcome.failures, <String>[
          "frame.png against the CPU's: 1 of 2 pixels are more than 1 levels "
              "from the reference's: 50.000% where 0.300% is allowed",
        ]);
        expect(outcome.checks, 2);
        expect(outcome.withheld, 0);
      },
    );

    test(
      'a pixel past the cap fails by its level and the cap alone, the fraction '
      'holding within its allowance',
      () async {
        final List<int> ours = <int>[200, 20, 20, 255, 20, 200, 20, 255];
        final List<int> theirs = <int>[195, 20, 20, 255, 20, 200, 20, 255];
        final Rig rig = Rig(
          answer: rendersOnTheGPU,
          onTheCPU: rendersOnTheCPU,
          frameIn: answering(rgba: ours, file: await opaquePng(2, 1, ours)),
          frameInOnTheCPU: answering(
            rgba: theirs,
            file: await opaquePng(2, 1, theirs),
          ),
        );
        final Outcome outcome = await rig.run(
          renders(tolerance: toleranceOf(1, 1.0, 4)),
        );
        expect(outcome.failures, <String>[
          "frame.png against the CPU's: a pixel is 5 levels from the "
              "reference's, past the 4 allowed",
        ]);
      },
    );

    test('the cap is the tolerance when the corpus names none', () async {
      final List<int> ours = <int>[200, 20, 20, 255, 20, 200, 20, 255];
      final List<int> theirs = <int>[202, 20, 20, 255, 20, 200, 20, 255];
      final Rig rig = Rig(
        answer: rendersOnTheGPU,
        onTheCPU: rendersOnTheCPU,
        frameIn: answering(rgba: ours, file: await opaquePng(2, 1, ours)),
        frameInOnTheCPU: answering(
          rgba: theirs,
          file: await opaquePng(2, 1, theirs),
        ),
      );
      final Outcome outcome = await rig.run(
        renders(tolerance: toleranceOf(1, 1.0)),
      );
      expect(outcome.failures, <String>[
        "frame.png against the CPU's: a pixel is 2 levels from the "
            "reference's, past the 1 allowed",
      ]);
    });

    test(
      'frames of different sizes are refused before a pixel is read',
      () async {
        final List<int> levels = <int>[200, 20, 20, 255, 20, 200, 20, 255];
        final Rig rig = Rig(
          answer: rendersOnTheGPU,
          onTheCPU: rendersOnTheCPU,
          frameIn: await answeringPng(2, 1, levels),
          frameInOnTheCPU: await answeringPng(1, 2, levels),
        );
        final Outcome outcome = await rig.run(renders());
        expect(outcome.failures, <String>[
          "frame.png against the CPU's: size 2x1 is not the reference's 1x2",
        ]);
      },
    );
  });

  group('a request that takes from the answer of the request before it', () {
    /// The call of a step's second request, which takes [fromAnswer], an inline table, with
    /// [params], after a request of `info`.
    RequestCall taking(String fromAnswer, {String params = '{}'}) =>
        Corpus.parse(
              scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "info"
[[scenario.step.call]]
kind = "request"
method = "exec"
params = $params
from_answer = $fromAnswer
'''),
            ).scenarios.single.steps.single.calls.last
            as RequestCall;

    /// What [call] is sent with when the answer before it printed [printed], or the words the
    /// runner fails with.
    Object? sentAfter(RequestCall call, String printed) {
      final Map<String, Object?> sent = <String, Object?>{
        if (call.params case final Map<String, Object?> written) ...written,
      };
      try {
        takeFromAnswer(call, sent, (value: jsonDecode(printed)));
      } on RunnerFailure catch (failure) {
        return failure.message;
      }
      return sent;
    }

    const String noReference =
        'a reference is a whole number from 0 to 9007199254740991';

    test('sends the reference its pointer names, as an integer, in place of the parameter '
        'written under its name', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) =>
            method == 'template.open'
            ? <String, Object?>{'comp': 52, 'instance': 53.0}
            : <String, Object?>{'set': true},
      );
      final Outcome outcome = await rig.run(
        scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "template.open"
[[scenario.step.call]]
kind = "request"
method = "template.setMedia"
params = { comp = 1, control = "Photo", path = "<container>/sam.png" }
from_answer = { comp = "/comp", layer = "/instance" }
[[scenario.expect]]
step = 0
pointer = "/set"
equals = true
'''),
      );
      expect(outcome.failures, isEmpty);
      final String container = Directory('${rig.root.path}/T1')
          .resolveSymbolicLinksSync();
      final Sent setting = rig.transports.single.requests.last;
      expect(setting.method, 'template.setMedia');
      expect(
        setting.json,
        jsonEncode(<String, Object?>{
          'comp': 52,
          'control': 'Photo',
          'path': '$container/sam.png',
          'layer': 53,
        }),
      );
    });

    test('fails the scenario, naming the step, when the answer holds nothing there, and sends '
        'nothing', () async {
      final Rig rig = Rig(
        answer: (String method, Map<String, Object?> params) =>
            <String, Object?>{'x': 1},
      );
      final Outcome outcome = await rig.run(
        scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "info"
[[scenario.step.call]]
kind = "request"
method = "exec"
from_answer = { at = "/gone" }
'''),
      );
      expect(outcome.failures, <String>[
        'step 0: the answer before the call holds nothing at "/gone"',
      ]);
      expect(
        rig.transports.single.requests.map((Sent sent) => sent.method),
        <String>['info'],
      );
    });

    // The cases of the parent's own carry, each with what the call is sent or the runner's words.
    for (final (String what, String fromAnswer, String printed, Object? outcome)
        in <(String, String, String, Object?)>[
          (
            'the empty pointer names the whole answer',
            '{ at = "" }',
            '7',
            <String, Object?>{'at': 7},
          ),
          (
            'a key names a member of an object, and an index an item of an array',
            '{ at = "/a/b/1/c" }',
            '{"a": {"b": [1, {"c": 7}]}}',
            <String, Object?>{'at': 7},
          ),
          (
            '0 is an index',
            '{ at = "/list/0" }',
            '{"list": [10, 11]}',
            <String, Object?>{'at': 10},
          ),
          (
            'digits with no leading zero are an index',
            '{ at = "/list/10" }',
            '{"list": [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]}',
            <String, Object?>{'at': 10},
          ),
          for (final String token in <String>[
            '01',
            '00',
            '+1',
            '-0',
            '１',
            '-',
            '2',
          ])
            (
              '$token names no item of an array',
              '{ at = "/list/$token" }',
              '{"list": [10, 11]}',
              'the answer before the call holds nothing at "/list/$token"',
            ),
          (
            'digits with a leading zero are a key of an object',
            '{ at = "/00", other = "/0" }',
            '{"00": 100, "0": 0}',
            <String, Object?>{'at': 100, 'other': 0},
          ),
          (
            '~1 is a slash in a key, and ~0 a tilde',
            '{ slash = "/k~1l", tilde = "/m~0n" }',
            '{"k/l": 1, "m~n": 2}',
            <String, Object?>{'slash': 1, 'tilde': 2},
          ),
          (
            '~01 is the key ~1, since ~1 is read before ~0',
            '{ at = "/~01" }',
            '{"~1": 6, "/": 7}',
            <String, Object?>{'at': 6},
          ),
          (
            'an empty key is a key',
            '{ at = "/" }',
            '{"": 3}',
            <String, Object?>{'at': 3},
          ),
          (
            'RFC 6901\'s own examples (its §5), each naming what the RFC says it names',
            '{ empty = "/", slash = "/a~1b", percent = "/c%d", caret = "/e^f", bar = "/g|h", '
                'backslash = "/i\\\\j", quote = "/k\\"l", space = "/ ", tilde = "/m~0n" }',
            '{"foo": ["bar", "baz"], "": 0, "a/b": 1, "c%d": 2, "e^f": 3, "g|h": 4, '
                '"i\\\\j": 5, "k\\"l": 6, " ": 7, "m~n": 8}',
            <String, Object?>{
              'empty': 0,
              'slash': 1,
              'percent': 2,
              'caret': 3,
              'bar': 4,
              'backslash': 5,
              'quote': 6,
              'space': 7,
              'tilde': 8,
            },
          ),
          (
            'a key outside ASCII is named by a token of its own scalars',
            '{ at = "/\\u00E9" }',
            '{"\\u00E9": 1}',
            <String, Object?>{'at': 1},
          ),
          (
            'a decomposed accent names no key spelt with the composed one',
            '{ at = "/e\\u0301" }',
            '{"é": 1}',
            'the answer before the call holds nothing at "/é"',
          ),
          (
            'a slash before a combining mark starts the pointer and parts its keys',
            '{ at = "/\\u0301/\\u0301" }',
            '{"́": {"́": 4}}',
            <String, Object?>{'at': 4},
          ),
          (
            '~1 before a combining mark is a slash',
            '{ at = "/~1\\u0301" }',
            '{"/\\u0301": 5}',
            <String, Object?>{'at': 5},
          ),
          (
            'nothing is inside a value that is neither a table nor an array',
            '{ at = "/a/0" }',
            '{"a": 1}',
            'the answer before the call holds nothing at "/a/0"',
          ),
          for (final (String written, int reference) in <(String, int)>[
            ('7.0', 7),
            ('-0', 0),
            ('-0.0', 0),
            ('1e3', 1000),
            ('9007199254740991', 9007199254740991),
            ('4503599627370496.5', 4503599627370496),
          ])
            (
              '$written is the reference $reference',
              '{ at = "/at" }',
              '{"at": $written}',
              <String, Object?>{'at': reference},
            ),
          for (final String written in <String>[
            '9007199254740992',
            '9007199254740993',
            '1e300',
            '7.5',
            '-1',
            'null',
            '"7"',
            'true',
            '[7]',
            '{"at": 7}',
          ])
            (
              '$written is no reference',
              '{ at = "/at" }',
              '{"at": $written}',
              'the answer before the call holds no reference at "/at": $noReference',
            ),
          (
            'the names are taken in their order, and the first that finds nothing fails',
            '{ b = "/nope", a = "/gone" }',
            '{"x": 1}',
            'the answer before the call holds nothing at "/gone"',
          ),
          (
            'a failure writes the pointer as a JSON string literal',
            '{ at = "/a\\"b\\\\c\\nd\\te\\u0001f/é" }',
            '{"x": 1}',
            'the answer before the call holds nothing at "/a\\"b\\\\c\\nd\\te\\u0001f/é"',
          ),
        ]) {
      test(what, () {
        expect(sentAfter(taking(fromAnswer), printed), outcome);
      });
    }

    test('a value outside ASCII is no name, and is sent as written', () {
      expect(
        sentAfter(
          taking('{ at = "/x" }', params: '{ name = "\u00E9" }'),
          '{"x": 1}',
        ),
        <String, Object?>{'name': '\u00E9', 'at': 1},
      );
    });

    test('a value taken replaces the parameter written under its name, and the rest are sent as '
        'written', () {
      expect(
        sentAfter(
          taking(
            '{ layer = "/instance" }',
            params: '{ layer = 1, keep = true }',
          ),
          '{"instance": 53}',
        ),
        <String, Object?>{'layer': 53, 'keep': true},
      );
    });

    test(
      'parameters that are no object are refused before any pointer is read',
      () {
        expect(
          sentAfter(
            taking('{ params = "/missing" }', params: '[1]'),
            '{"x": 1}',
          ),
          '`exec`: parameters that take from an answer must be a table',
        );
      },
    );

    test('a call with no answer before it is refused, and one that takes nothing is sent as '
        'written', () {
      expect(
        () =>
            takeFromAnswer(taking('{ at = "/x" }'), <String, Object?>{}, null),
        throwsA(
          isA<RunnerFailure>().having(
            (RunnerFailure failure) => failure.message,
            'message',
            'there is no answer before the call to take "/x" from',
          ),
        ),
      );
      final Map<String, Object?> written = <String, Object?>{'a': 1};
      takeFromAnswer(taking('{}'), written, null);
      expect(written, <String, Object?>{'a': 1});
    });
  });

  group('the words of the corpus\'s own rules', () {
    test('a pointer reads RFC 6901: the whole document, escaped keys, and an '
        'index that is a number inside the array', () {
      const Object document = <String, Object?>{
        'a/b': 1,
        'c~d': 2,
        'list': <Object?>[10, 20],
        '': 3,
        'nothing': null,
      };
      expect(valueAt(document, ''), (found: true, value: document));
      expect(valueAt(document, '/a~1b').value, 1);
      expect(valueAt(document, '/c~0d').value, 2);
      expect(valueAt(document, '/list/1').value, 20);
      expect(valueAt(document, '/').value, 3);
      expect(valueAt(document, '/nothing'), (found: true, value: null));
      for (final String pointer in <String>[
        '/list/2',
        '/list/-1',
        '/list/x',
        '/list/01',
        '/list/+1',
        '/list/ 1',
        '/list/0x1',
        '/list/',
        '/missing',
        '/list/0/deeper',
        'no-slash',
      ]) {
        expect(valueAt(document, pointer).found, isFalse, reason: pointer);
      }
    });

    test(
      'two JSON values are the same by value, numbers included, at any depth',
      () {
        expect(sameJson(90, 90.0), isTrue);
        expect(
          sameJson(
            <Object?>[
              1,
              <String, Object?>{'a': 2},
            ],
            <Object?>[
              1.0,
              <String, Object?>{'a': 2.0},
            ],
          ),
          isTrue,
        );
        expect(sameJson(<Object?>[1], <Object?>[1, 2]), isFalse);
        expect(
          sameJson(<String, Object?>{'a': 1}, <String, Object?>{'b': 1}),
          isFalse,
        );
        expect(sameJson('1', 1), isFalse);
        expect(sameJson(null, null), isTrue);
      },
    );

    test('every kind of failure has its kind\'s name', () {
      expect(
        <CraftException>[
          const InvalidParamsException('d', message: 'm'),
          const CommandFailedException('c', 'd', message: 'm'),
          const NotFoundException('d', message: 'm'),
          const UnsupportedException('d', message: 'm'),
          const CancelledException(message: 'm'),
          const IoException('d', message: 'm'),
          const GpuException('d', message: 'm'),
          const ReplyTooLargeException(size: 2, limit: 1, message: 'm'),
          const InternalErrorException('d', message: 'm'),
        ].map(refusalKind),
        <String>[
          'InvalidParams',
          'CommandFailed',
          'NotFound',
          'Unsupported',
          'Cancelled',
          'Io',
          'Gpu',
          'ReplyTooLarge',
          'Internal',
        ],
      );
      expect(
        documentOf(const NotFoundException('d', message: 'the sentence')),
        <String, Object?>{'error': 'the sentence', 'kind': 'NotFound'},
      );
    });
  });
}

/// A stand-in whose end fails as a wait that gave up on it fails: the failure a step meets when
/// its engine's end does not answer in what is left of the step's time, met here without the
/// patience the real wait would spend first.
final class _EndGivenUp extends RecordingTransport {
  _EndGivenUp({super.answerLine});

  @override
  Future<void> shutDown() async {
    await super.shutDown();
    throw TestFailure('the shut down did not answer within 0:00:30.000000');
  }
}
