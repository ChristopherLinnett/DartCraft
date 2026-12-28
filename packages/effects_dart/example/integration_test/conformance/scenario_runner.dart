// Runs the plug-in's side of a corpus scenario through Dart: each step's calls made on an engine
// `EffectsEngine.start` makes over the scenario's own folder, and what the corpus says of the
// result checked, as the parent's Swift and Kotlin runners do on a phone. The oracle, the
// EffectCraft command line, is a program of the desktop, so what the corpus holds the two sides to
// each other for (`same`, and the comparisons of files) is the desktop runner's; here a
// comparison's file must be there and hold something, and where the corpus holds a file's pixels
// to a tolerance the runner makes the CPU's render itself and holds the GPU's to it: a scenario
// whose steps ask for the GPU runs once as they ask and once on the CPU, in a folder of its own.
// A frame is held to one thing more, which needs no oracle: it is one picture, whichever layout it
// is asked for in. A failure an answer reports, which the parent's `runner-rules.toml` tells from any
// other answer, is one the corpus states or the scenario fails. Nothing here asks which platform it
// runs on.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:flutter_test/flutter_test.dart' show TestFailure;
import 'package:integration_waits/waits.dart';

import '../pixels.dart';
import '../refusal_kind.dart';
import '../support.dart' show namesIn;
import 'corpus.dart';
import 'corpus_files.dart' show containerMarker;

/// A failure of the runner, not of the plug-in: the scenario cannot be judged.
final class RunnerFailure implements Exception {
  /// A failure that says [message].
  const RunnerFailure(this.message);

  /// Why the scenario cannot be judged.
  final String message;

  @override
  String toString() => message;
}

/// What one scenario came to: the failures it found, every one, and how much it ran and checked.
final class Outcome {
  /// What the scenario found wrong, each in a sentence that names the step and the value.
  final List<String> failures = <String>[];

  /// The steps that ran.
  int steps = 0;

  /// The expectations and folder rules made, the files a comparison names that were there, and the
  /// files held to the CPU's render.
  int checks = 0;

  /// The comparisons with the oracle's output or files, which the desktop runner makes.
  int withheld = 0;

  /// Where each step that asked for the GPU rendered, as the engine's `info` says, and then where
  /// each rendered when the scenario was made on the CPU.
  final List<Object?> rendersOn = <Object?>[];
}

/// How the engine of a step starts. The runner's one wait owns that start: this only says
/// which engine comes; a test hands a stand-in and the runner waits it the same single way.
typedef StartEngine = Future<EffectsEngine> Function(
  Folders folders,
  GpuChoice gpu,
);

/// The bytes of a file of the corpus, by its path from the corpus file's folder.
typedef ReadCorpusFile = Future<List<int>> Function(String path);

/// Why this runner makes no part of [scenario], or null when it can make every call: its requests
/// and its frames take an object and nothing else. A step that asks for the GPU is runnable: the
/// runner makes the CPU's render the scenario is held to itself.
String? unrunnableBy(Scenario scenario) {
  for (final Step step in scenario.steps) {
    for (final Call call in step.calls) {
      switch (call) {
        case FrameCall(:final Object? params)
            when params is! Map<Object?, Object?>:
          return 'sends frame parameters that are no object';
        case RequestCall(:final String method, :final Object? params)
            when params is! Map<Object?, Object?>:
          return 'sends `$method` parameters that are no object';
        case RequestCall() || FrameCall() || McpCall():
          break;
      }
    }
  }
  return null;
}

/// Whether the runner holds a scenario's files to the CPU's render: its steps ask for the GPU, and
/// a comparison holds a file to the compositor's tolerance for a render on the GPU against the
/// CPU's, which is how the oracle renders. Such a scenario is made a second time, on the CPU, in a
/// folder of its own.
bool heldToTheCPU(Scenario scenario) =>
    scenario.steps.any((Step step) => step.host?.gpu ?? false) &&
    scenario.compares.any((Compare compare) => compare.pixels != null);

/// Why a step cannot be judged, given the engine's `info`, when it does not render where [onTheGPU]
/// says: a step that asked for the GPU on a machine with none would run on the CPU and pass, and a
/// CPU's render made on the GPU would hold the GPU's render to itself. The engine renders on the
/// GPU when its session names the adapter it holds (`/project/renderer/adapter`, EffectCraft's own
/// record); `/gpu` names the adapter or says in words why there is none, a start that found no
/// adapter included, so it alone cannot tell the two apart.
String? rendererFailure(Object? info, {required bool onTheGPU}) {
  final Object? adapter = valueAt(info, '/project/renderer/adapter').value;
  if (onTheGPU) {
    if (adapter is String) return null;
    final (:bool found, :Object? value) = valueAt(info, '/gpu');
    return 'the step needs the GPU, and the engine renders on the CPU: '
        '${found ? shown(value) : 'it says nothing of why'}';
  }
  if (adapter == null) return null;
  return "the step's render on the CPU is on the GPU, ${shown(adapter)}";
}

/// Where [path], one a step names inside the scenario's folder [container], is: `<container>`, which the
/// corpus's reader takes only as the path's whole first part, is that folder too.
String _pathIn(String container, String path) =>
    '$container/${path.replaceAll(containerMarker, '.')}';

/// The folders of an engine whose container is [container]: the working folders sit inside it, each
/// hidden from a listing of it by a leading dot, and the plug-in folder is [plugins], a path in it,
/// when the step names one. The bundle is the container too, since iOS loads plug-ins only from
/// the bundle.
Folders engineFolders(String container, {String? plugins}) {
  String hidden(String name) => '$container/.$name';
  return Folders(
    container: container,
    bundle: container,
    config: hidden('config'),
    cache: hidden('cache'),
    models: hidden('models'),
    staged: hidden('staged'),
    plugins: plugins == null ? null : _pathIn(container, plugins),
    fonts: const <String>[],
  );
}

/// A call that failed, as the document its step prints: a failure is an answer a scenario can
/// check, as the desktop's is.
Map<String, Object?> documentOf(CraftException error) => <String, Object?>{
  'error': error.message,
  'kind': refusalKind(error),
};

/// An index into an array as RFC 6901 writes one: ASCII digits with no leading zero, where Dart's
/// own reading of a number also takes a sign, spaces and a `0x`.
final RegExp _index = RegExp(r'^(0|[1-9][0-9]*)$');

/// The value at [pointer] (RFC 6901) in [document], with [found] false when it holds none: the one
/// resolver of a pointer here, over the tokens [pointerTokens] reads. A pointer RFC 6901 refuses
/// holds nothing; the corpus's reader has refused every such pointer of the corpus before it runs.
({bool found, Object? value}) valueAt(Object? document, String pointer) {
  final List<String> tokens;
  try {
    tokens = pointerTokens(pointer);
  } on CorpusRefusal {
    return (found: false, value: null);
  }
  Object? value = document;
  for (final String key in tokens) {
    switch (value) {
      case final Map<Object?, Object?> fields when fields.containsKey(key):
        value = fields[key];
      case final List<Object?> items when _index.hasMatch(key):
        final int? at = int.tryParse(key);
        if (at == null || at >= items.length) {
          return (found: false, value: null);
        }
        value = items[at];
      default:
        return (found: false, value: null);
    }
  }
  return (found: true, value: value);
}

/// The largest reference a call takes from an answer, 2^53 - 1, as the parent's runners hold it: its
/// Swift and Kotlin read every number of JSON as a double, and this is the last whole number whose
/// double no other whole number is read as.
const int largestReference = 9007199254740991;

/// [value] as a reference: a whole number from 0 to [largestReference], however the answer wrote it
/// (`7`, `7.0`, `-0`, `1e3`), or null for any other value. A number written with a fraction is read
/// as its nearest double, which is whole past 2^52, as the parent's runners read it.
int? referenceOf(Object? value) => switch (value) {
  final int whole when whole >= 0 && whole <= largestReference => whole,
  final double real
      when real.isFinite &&
          real == real.truncateToDouble() &&
          real >= 0 &&
          real <= largestReference =>
    real.toInt(),
  _ => null,
};

/// Writes into [sent], the parameters of the request [call], the reference at each pointer of its
/// `from_answer` in [before], the answer of the request just before it in its step, under that
/// pointer's name: a whole number, sent as an integer, in place of a parameter written under that
/// name, so a call names an item that request answered with no number copied into the corpus. The
/// call's parameters must be an object before any pointer is read, and the names are taken in the
/// order of their scalars, as the parent's corpus says (`from_answer`, its header and the file of its
/// cases beside it).
///
/// Throws a [RunnerFailure], in the parent's runners' words, for parameters that are no object, for
/// no answer before the call, and for an answer that holds nothing at a pointer, or no reference: the
/// corpus then names a value the plug-in did not answer, which is no failure of the plug-in's.
void takeFromAnswer(
  RequestCall call,
  Map<String, Object?> sent,
  ({Object? value})? before,
) {
  if (call.fromAnswer.isEmpty) return;
  if (call.params is! Map<Object?, Object?>) {
    throw RunnerFailure(
      '`${call.method}`: parameters that take from an answer must be a table',
    );
  }
  for (final MapEntry<String, String> taken
      in call.fromAnswer.entries.toList()..sort(
        (MapEntry<String, String> one, MapEntry<String, String> other) =>
            compareScalars(one.key, other.key),
      )) {
    final String written = literal(taken.value);
    if (before == null) {
      throw RunnerFailure(
        'there is no answer before the call to take $written from',
      );
    }
    final (:bool found, :Object? value) = valueAt(before.value, taken.value);
    if (!found) {
      throw RunnerFailure(
        'the answer before the call holds nothing at $written',
      );
    }
    sent[taken.key] =
        referenceOf(value) ??
        (throw RunnerFailure(
          'the answer before the call holds no reference at $written: '
          'a reference is a whole number from 0 to $largestReference',
        ));
  }
}

/// Whether two JSON values are the same: numbers by value, so `90` is `90.0`.
bool sameJson(Object? left, Object? right) => switch ((left, right)) {
  (final num a, final num b) => a == b,
  (final List<Object?> a, final List<Object?> b) =>
    a.length == b.length &&
        Iterable<int>.generate(a.length)
            .every((int index) => sameJson(a[index], b[index])),
  (final Map<Object?, Object?> a, final Map<Object?, Object?> b) =>
    a.length == b.length &&
        a.keys.every(
          (Object? key) => b.containsKey(key) && sameJson(a[key], b[key]),
        ),
  _ => left == right,
};

/// [value] with [replacement] written wherever a string of it holds [target].
Object? replacing(Object? value, String target, String replacement) =>
    switch (value) {
      final String text => text.replaceAll(target, replacement),
      final List<Object?> items => <Object?>[
        for (final Object? item in items) replacing(item, target, replacement),
      ],
      final Map<Object?, Object?> fields => <Object?, Object?>{
        for (final MapEntry<Object?, Object?> entry in fields.entries)
          entry.key: replacing(entry.value, target, replacement),
      },
      _ => value,
    };

/// [value] as every runner of the corpus writes one in a failure, its canonical text: no space, the
/// keys of an object in the order of their scalars, and a number as the double nearest it, in the
/// fewest digits that read back as that double, all of them written out.
String shown(Object? value) => switch (value) {
  final num number when number.isFinite => _digitsOf(number.toDouble()),
  final List<Object?> items => '[${items.map(shown).join(',')}]',
  final Map<Object?, Object?> fields =>
    '{${_ordered(fields.keys.cast<String>()).map((String key) => '${literal(key)}:${shown(fields[key])}').join(',')}}',
  _ => jsonEncode(value),
};

/// [names] in the order of their scalars, which every runner writes and compares names in.
List<String> _ordered(Iterable<String> names) =>
    names.toList()..sort(compareScalars);

/// The parts of the text Dart gives a double: its sign, its digits before and after the point, and the
/// power of ten they are times.
final RegExp _double = RegExp(r'^(-?)(\d+)(?:\.(\d+))?(?:e([+-]\d+))?$');

/// The digits of [number], which Dart answers as few as [shown] asks for, with no power of ten.
String _digitsOf(double number) {
  if (number == 0) return '0';
  final RegExpMatch parts = _double.firstMatch('$number')!;
  final int moved = int.parse(parts[4] ?? '0');
  // A text times a number below one is empty, so the zeros go on the one side the power moves to.
  final String whole = '${'0' * -moved}${parts[2]!}';
  final String fraction = '${parts[3] ?? ''}${'0' * moved}';
  final String digits = '$whole$fraction';
  final int point = whole.length + moved;
  final String before = digits
      .substring(0, point)
      .replaceFirst(RegExp(r'^0+(?=\d)'), '');
  final String after = digits.substring(point).replaceFirst(RegExp(r'0+$'), '');
  return '${parts[1]}$before${after.isEmpty ? '' : '.$after'}';
}

/// The failures of [known] that [document], which a step printed, reports: each as its own fields, with
/// the index of its answer in front where the document is a list of answers.
List<List<String>> failuresReportedBy(
  Object? document,
  List<ReportedFailure> known,
) {
  bool holds(Object? answer, String pointer, String what) {
    final (:bool found, :Object? value) = valueAt(answer, pointer);
    return found &&
        switch (what) {
          'any' => true,
          'string' => value is String,
          _ => shown(value) == what,
        };
  }

  return <List<String>>[
    for (final (String at, Object? answer) in <(String, Object?)>[
      if (document is List<Object?>)
        for (final (int index, Object? member) in document.indexed)
          ('/$index', member)
      else
        ('', document),
    ])
      for (final ReportedFailure failure in known)
        if (failure.reports.entries.every(
          (MapEntry<String, String> each) =>
              holds(answer, each.key, each.value),
        ))
          <String>[for (final String field in failure.fields) '$at$field'],
  ];
}

/// The failures of [known] that [outputs], the documents each step printed, report and none of [expects]
/// states, each naming its step. An expectation states a failure of the document it reads, at one of the
/// failure's own fields or below it: a field above it or beside it is one a success would hold as well.
List<String> unstatedFailures(
  List<Expect> expects,
  List<List<Object?>> outputs,
  List<ReportedFailure> known,
) {
  bool states(Expect expect, String field) {
    final List<String> tokens = pointerTokens(expect.pointer);
    final List<String> own = pointerTokens(field);
    return tokens.length >= own.length &&
        own.indexed.every(
          ((int, String) each) => each.$2 == '*' || each.$2 == tokens[each.$1],
        );
  }

  return <String>[
    for (final (int step, List<Object?> documents) in outputs.indexed)
      for (final (int output, Object? document) in documents.indexed)
        if (failuresReportedBy(document, known).any(
          (List<String> fields) => !expects.any(
            (Expect expect) =>
                expect.step == step &&
                expect.output == output &&
                fields.any((String field) => states(expect, field)),
          ),
        ))
          'step $step: the answer reports a failure the scenario states nothing of: ${shown(document)}',
  ];
}

/// The plug-in side of the corpus, run over scenario folders made in [root], through engines
/// it starts itself and the corpus's files [read] reads, an answer that reports one of [failures]
/// judged by what the corpus states of it.
final class ScenarioRunner {
  /// A runner whose scenarios' folders are made in [root], which the caller removes when it is done
  /// with them: the engine of a scenario ends on its own thread a moment after the scenario does.
  /// An engine starts for real unless [start] hands a stand-in.
  ScenarioRunner({
    required this.root,
    this.start,
    required this.read,
    required this.failures,
  });

  /// The folder each scenario's own folder is made in.
  final Directory root;

  /// How the engine of a step starts, or null to start it for real.
  final StartEngine? start;

  /// How a file of the corpus is read.
  final ReadCorpusFile read;

  /// The failures an answer can report, as the parent's `runner-rules.toml` names them.
  final List<ReportedFailure> failures;

  /// Runs every step of [scenario] in a folder of its own in [root], and checks what the corpus
  /// says of the outputs and the folder. A scenario held to the CPU's render is made a second time,
  /// on the CPU, in a folder of its own named for it, and its pixels comparisons are made there
  /// against the CPU's files. Every failure is found, not only the first: a step that cannot run
  /// ends the scenario, since what it should have written is not there to check.
  Future<Outcome> run(Scenario scenario) async {
    final Outcome outcome = Outcome();
    final String? unrunnable = unrunnableBy(scenario);
    if (unrunnable != null) {
      outcome.failures.add(
        '${scenario.id} $unrunnable, which this runner cannot make: it is left out, with its '
        'reason, or it fails',
      );
      return outcome;
    }
    final Directory folder = Directory('${root.path}/${scenario.id}')
      ..createSync(recursive: true);
    // The engine refuses a folder it reaches through a link, and an Android app's data folder has one.
    final String container = folder.resolveSymbolicLinksSync();
    Directory? onTheCPU;
    if (heldToTheCPU(scenario)) {
      onTheCPU = Directory('${root.path}/${scenario.id} on the CPU')
        ..createSync(recursive: true);
    }
    try {
      final made = await _steps(scenario, container, outcome.failures);
      outcome.steps = made.outputs.length;
      outcome.rendersOn.addAll(made.rendersOn);
      if (onTheCPU case final Directory cpu) {
        final List<String> found = <String>[];
        final again = await _steps(
          scenario,
          cpu.resolveSymbolicLinksSync(),
          found,
          gpu: false,
        );
        outcome.failures.addAll(
          <String>[
            ...found,
            ...unstatedFailures(scenario.expects, again.outputs, failures),
          ].map((String failure) => 'on the CPU: $failure'),
        );
        outcome.rendersOn.addAll(again.rendersOn);
      }
      for (final Expect expect in scenario.expects) {
        final String? failure = failureOf(expect, made.outputs);
        if (failure != null) outcome.failures.add(failure);
      }
      outcome.failures.addAll(
        unstatedFailures(scenario.expects, made.outputs, failures),
      );
      for (final Folder rule in scenario.folders) {
        final Directory at = Directory('$container/${rule.path}');
        final String? failure = at.existsSync()
            ? folderFailure(rule, namesIn(at))
            : '${rule.path}: cannot read the folder';
        if (failure != null) outcome.failures.add(failure);
      }
      for (final Compare compare in scenario.compares) {
        outcome.failures.addAll(
          await compareFailures(compare, container, onTheCPU: onTheCPU?.path),
        );
      }
      final int madeHere = onTheCPU == null
          ? 0
          : scenario.compares
                .where((Compare compare) => compare.pixels != null)
                .length;
      outcome.checks =
          scenario.expects.length +
          scenario.folders.length +
          scenario.compares.length +
          madeHere;
      outcome.withheld =
          scenario.sames.length + scenario.compares.length - madeHere;
    } on RunnerFailure catch (failure) {
      outcome.failures.add(failure.message);
    }
    return outcome;
  }

  /// Every step of [scenario] made in [container], which starts with the scenario's fixtures, each
  /// step on the GPU its host asks for unless [gpu] is false: what each step printed, where each
  /// that asked for the GPU rendered, and each engine that did not end cleanly told to [unclean]. A
  /// step that cannot be judged throws.
  Future<({List<List<Object?>> outputs, List<Object?> rendersOn})> _steps(
    Scenario scenario,
    String container,
    List<String> unclean, {
    bool gpu = true,
  }) async {
    for (final Fixture fixture in scenario.fixtures) {
      await _place(fixture, container);
    }
    final List<List<Object?>> outputs = <List<Object?>>[];
    final List<Object?> rendersOn = <Object?>[];
    for (final (int index, Step step) in scenario.steps.indexed) {
      final _Printed printed = await _step(
        step,
        index,
        container,
        unclean,
        gpu: gpu && (step.host?.gpu ?? false),
      );
      outputs.add(printed.documents);
      if (step.host?.gpu ?? false) rendersOn.add(printed.rendersOn);
    }
    return (outputs: outputs, rendersOn: rendersOn);
  }

  /// One step: an engine started afresh over the scenario's folder, on the GPU when [gpu] says, the
  /// step's calls made on it in order, and the documents of the last call's answer, or of the first
  /// call that is refused or reports a failure, which ends the step. The lines of an MCP call are one
  /// call: each is sent whatever an earlier one's reply reports, as the parent's runners send them.
  /// A step whose host asks for the GPU first asks the engine, after the start that started it, where
  /// it renders, and the step is not judged from there when it renders elsewhere: what it would print
  /// on the wrong side would be judged for the right one.
  /// The engine ends with the step, and one that does not end cleanly is a failure [unclean] is
  /// told of. Throws a [RunnerFailure] that names the step when it cannot be judged. A wait of the
  /// step that fails ends the test by its own words, and leaves the engine to the tear-down [made]
  /// registered, which ends it through the same guard under a wait of its own: an end asked with
  /// what is left of the step's time would fail at once and take the place of those words.
  Future<_Printed> _step(
    Step step,
    int index,
    String container,
    List<String> unclean, {
    required bool gpu,
  }) async {
    // One wait owns the start: the one [made] runs, in the words that name the step. Bound twice,
    // the two bounds fall due at different moments and neither hand knows it holds the engine;
    // bound once, by the wait that never lets an answer it gave up on go without ending it, the
    // start that comes late is ended as it comes, and the start that comes in time is ended by
    // the step itself below — through the same guard the tear-down holds, so the one engine is
    // ended once, by whichever hand reaches it first, and a step whose own end gave up waiting
    // hands its running ending to the tear-down, which waits it through and hears its failure.
    final Future<void> Function(EffectsEngine) ended = endsOnce(
      (EffectsEngine engine) => engine.shutDown(),
    );
    final EffectsEngine engine;
    try {
      final Folders folders = engineFolders(
        container,
        plugins: step.host?.plugins,
      );
      final GpuChoice choice = gpu ? GpuChoice.preferred : GpuChoice.cpuOnly;
      engine = await made(
        start?.call(folders, choice) ??
            EffectsEngine.start(folders: folders, gpu: choice),
        'the engine started for step $index',
        end: ended,
      );
    } on CraftException catch (error) {
      return (documents: <Object?>[documentOf(error)], rendersOn: null);
    }
    _Printed printed;
    try {
      Object? rendersOn;
      if (step.host?.gpu ?? false) {
        final Object? info = await answered(
          engine.request(EngineMethods.info, const <String, Object?>{}),
          'the engine info',
        );
        if (rendererFailure(info, onTheGPU: gpu) case final String elsewhere) {
          throw RunnerFailure(elsewhere);
        }
        rendersOn = valueAt(info, '/gpu').value;
      }
      List<Object?> documents = const <Object?>[];
      // The answer of the call just before, when it was a request: what the next call may take from.
      ({Object? value})? before;
      for (final Call call in step.calls) {
        documents = await _make(call, engine, container, step.stdin, before);
        if (documents.any(
          (Object? document) =>
              failuresReportedBy(document, failures).isNotEmpty,
        )) {
          break;
        }
        before = call is RequestCall ? (value: documents.single) : null;
      }
      printed = (documents: documents, rendersOn: rendersOn);
    } on CraftException catch (error) {
      printed = (documents: <Object?>[documentOf(error)], rendersOn: null);
    } on RunnerFailure catch (failure) {
      try {
        await _end(index, ended, engine, unclean);
      } on TestFailure {
        // An end that did not answer in the step's time is the tear-down's to wait through,
        // under a bound of its own, through the same guard: the step's own failure is what the
        // scenario is judged by.
      }
      throw RunnerFailure('step $index: ${failure.message}');
    }
    await _end(index, ended, engine, unclean);
    return printed;
  }

  /// Ends the engine of step [index] through [ended], and tells [unclean] of an end that is not
  /// clean.
  static Future<void> _end(
    int index,
    Future<void> Function(EffectsEngine) ended,
    EffectsEngine engine,
    List<String> unclean,
  ) async {
    try {
      await answered(ended(engine), 'the shut down');
    } on CraftException catch (error) {
      unclean.add(
        'step $index: the engine did not end cleanly: ${error.message}',
      );
    }
  }

  /// Copies [fixture] from the corpus's folder into [container], with the folder's path written
  /// wherever the file's text says `<container>` when the fixture says it names one.
  Future<void> _place(Fixture fixture, String container) async {
    final List<int> bytes = await answered(
      read(fixture.from),
      'the corpus file ${fixture.from}, read',
    );
    final File placed = File('$container/${fixture.to}')
      ..parent.createSync(recursive: true);
    if (fixture.namesContainer) {
      placed.writeAsStringSync(
        utf8.decode(bytes).replaceAll(containerMarker, container),
      );
    } else {
      placed.writeAsBytesSync(bytes);
    }
  }

  /// One call's answer as the documents its step prints, made after the request that answered
  /// [before], when the call just before it was one.
  Future<List<Object?>> _make(
    Call call,
    EffectsEngine engine,
    String container,
    List<String> input,
    ({Object? value})? before,
  ) async {
    switch (call) {
      case RequestCall(:final String method, :final Stop? progress):
        final Map<String, Object?> sent = _parameters(call, container, before);
        if (progress == null) {
          return <Object?>[
            await answered(engine.request(method, sent), 'the request reply'),
          ];
        }
        return <Object?>[await _listened(engine, method, sent, progress)];
      case McpCall():
        return <Object?>[
          for (final String line in input)
            if (await answered(
                  engine.mcp(line.replaceAll(containerMarker, container)),
                  'the mcp line reply',
                )
                case final String reply)
              _replyOf(reply),
        ];
      case FrameCall(
        :final Object? params,
        :final FrameFormat format,
        :final String out,
      ):
        final Map<String, Object?> sent = _fields(params, container);
        final FrameData frame = await answered(
          engine.frame(sent, _layoutOf(format)),
          'the rendered frame',
        );
        final ui.Image picture = await _pictureOf(frame);
        try {
          await _holdToOtherLayout(engine, sent, frame, picture);
          await _write(container, out, switch (format) {
            FrameFormat.png => frame.bytes,
            FrameFormat.rgba8 => await pixelsOf(
              picture,
              format: ui.ImageByteFormat.png,
            ),
          });
        } finally {
          picture.dispose();
        }
        return <Object?>[
          <String, Object?>{'width': frame.width, 'height': frame.height},
        ];
    }
  }

  /// The layout the engine is asked for a frame of [format] in: exhaustive, so a format the corpus
  /// gains is named here before this builds.
  static FrameLayout _layoutOf(FrameFormat format) => switch (format) {
    FrameFormat.png => FrameLayout.png,
    FrameFormat.rgba8 => FrameLayout.rgba8Straight,
  };

  /// Holds [frame], asked for with [sent] and shown as [picture], to the same frame asked for in the
  /// other layout a corpus's frame is written from. A file that is there and holds something says
  /// nothing of its pixels, and only the desktop has the oracle's, but the engine's PNG and its straight
  /// pixels cross to Dart each in its own way, so an answer that is wrong in one of them is another
  /// picture than the other's. The two answers are held to one picture only when they answer one
  /// shape: the same pixels side by side and one above the other are the same bytes.
  static Future<void> _holdToOtherLayout(
    EffectsEngine engine,
    Map<String, Object?> sent,
    FrameData frame,
    ui.Image picture,
  ) async {
    final FrameData other = await answered(
      engine.frame(
        _otherLayoutRequest(sent),
        frame.layout == FrameLayout.png
            ? FrameLayout.rgba8Straight
            : FrameLayout.png,
      ),
      'the rendered frame',
    );
    final ui.Image otherPicture = await _pictureOf(other);
    try {
      if ((other.width, other.height) != (frame.width, frame.height)) {
        throw RunnerFailure(
          'the frame as ${frame.layout.name} is ${frame.width} by ${frame.height}, '
          'and as ${other.layout.name} it is ${other.width} by ${other.height}',
        );
      }
      final String? difference = pictureDifference(
        await pixelsOf(picture),
        await pixelsOf(otherPicture),
        width: frame.width,
      );
      if (difference != null) {
        throw RunnerFailure(
          'the frame as ${frame.layout.name} is not the frame as ${other.layout.name}: $difference',
        );
      }
    } finally {
      otherPicture.dispose();
    }
  }

  /// The request to ask the other layout with. A frame of a composition is a read and its request
  /// is asked again whole. A template's frame is a change: it makes an instance in the document and
  /// leaves it there, so asking the other layout with the same request would import the template
  /// once more, leave the scenario holding a second instance, and move the active composition onto
  /// it. The instance the first frame left is the active composition, so the other layout is asked
  /// with the frame parameters alone — the request the frame carries under `frame` — which render
  /// the same picture from the first instance.
  static Map<String, Object?> _otherLayoutRequest(Map<String, Object?> sent) {
    if (sent['template'] != null) {
      if (sent['frame'] case final Map<Object?, Object?> parameters) {
        return <String, Object?>{
          for (final MapEntry<Object?, Object?> entry in parameters.entries)
            '${entry.key}': entry.value,
        };
      }
    }
    return sent;
  }

  /// The picture [frame] holds, as the platform's renderer reads it, which must be of the size the
  /// frame says it is.
  static Future<ui.Image> _pictureOf(FrameData frame) async {
    final ui.Image picture;
    try {
      picture = await decoded(frame);
    } on TestFailure {
      rethrow;
    } on Exception catch (error) {
      throw RunnerFailure('cannot read the ${frame.layout.name}: $error');
    }
    if ((picture.width, picture.height) != (frame.width, frame.height)) {
      final String found = '${picture.width} by ${picture.height}';
      picture.dispose();
      throw RunnerFailure(
        'the ${frame.layout.name} is $found, and the frame says ${frame.width} by ${frame.height}',
      );
    }
    return picture;
  }

  /// Writes [bytes] to [out] in [container], as the plug-in's own `Io` failure when it cannot.
  static Future<void> _write(
    String container,
    String out,
    List<int> bytes,
  ) async {
    try {
      await answered(
        File(_pathIn(container, out)).writeAsBytes(bytes),
        'the file $out written in the engine\'s container',
      );
    } on FileSystemException catch (error) {
      final String detail = 'cannot write $out: ${error.message}';
      throw IoException(detail, message: detail);
    }
  }

  /// The document [reply], a line `mcp` answered, holds.
  static Object? _replyOf(String reply) {
    try {
      return jsonDecode(reply);
    } on FormatException {
      throw RunnerFailure('`mcp` answered a line that is no JSON: $reply');
    }
  }

  /// The object [params] holds with the scenario's folder [container] written wherever it says
  /// `<container>`; the scenario's reading has refused any other.
  static Map<String, Object?> _fields(Object? params, String container) =>
      <String, Object?>{
        if (replacing(params, containerMarker, container)
            case final Map<Object?, Object?> fields)
          for (final MapEntry<Object?, Object?> entry in fields.entries)
            '${entry.key}': entry.value,
      };

  /// The parameters [call] is sent with from the scenario's folder [container]: its `params` with
  /// the folder's path written wherever they say `<container>`, under each key of its `files` the
  /// text of the file that key names, and under each name of its `from_answer` the reference
  /// [takeFromAnswer] takes from [before]. A file that does not read fails the call as the plug-in's
  /// own refusal of one would, as it does in the parent's runners.
  Map<String, Object?> _parameters(
    RequestCall call,
    String container,
    ({Object? value})? before,
  ) {
    final Map<String, Object?> sent = _fields(call.params, container);
    for (final MapEntry<String, String> file in call.files.entries) {
      try {
        sent[file.key] = File(_pathIn(container, file.value))
            .readAsStringSync();
      } on FileSystemException catch (error) {
        final String detail = 'cannot read ${file.value}: ${error.message}';
        throw IoException(detail, message: detail);
      }
    }
    takeFromAnswer(call, sent, before);
    return sent;
  }

  /// The answer of [method] sent as a job with [params], the listener asking the job to stop once
  /// the fraction of its frames [stop] names is done. A call that stops at a fraction is answered
  /// only when its export met the stop, which the render queue's record judges: its answer and its
  /// folder cannot tell a stop the export met from one that came after its last frame.
  Future<Object?> _listened(
    EffectsEngine engine,
    String method,
    Map<String, Object?> params,
    Stop stop,
  ) async {
    final EngineJob job = await answered(
      engine.job(method, params),
      'the started job',
    );
    Progress? stoppedAt;
    Future<void>? stopped;
    // The hearing is closed once the job has answered; a job whose end did not come leaves it to
    // the tear-down, which closes it through the same guard under a wait of its own.
    final Future<void> Function(StreamSubscription<Progress>) closed = endsOnce(
      (StreamSubscription<Progress> hearing) => hearing.cancel(),
    );
    final StreamSubscription<Progress> hearing = await made(
      Future<StreamSubscription<Progress>>.value(
        job.progress.listen((Progress report) {
          if (stoppedAt == null &&
              stop.stops(done: report.done, total: report.total)) {
            stoppedAt = report;
            // Awaited once the call has answered, so a failure of it is nobody's until then.
            stopped = job.cancel()..ignore();
          }
        }),
      ),
      'the progress hearing',
      end: closed,
    );
    Object? answer;
    CraftException? failure;
    try {
      answer = await answered(job.result, 'the job\'s end');
    } on CraftException catch (error) {
      failure = error;
    }
    await answered(closed(hearing), 'the progress hearing closed');
    final Future<void>? telling = stopped;
    if (telling != null) {
      try {
        await answered(telling, 'the stop told to the job');
      } on CraftException catch (error) {
        throw RunnerFailure(
          'the job could not be told to stop: ${error.message}',
        );
      }
    }
    final Progress? at = stoppedAt;
    final List<Object?> statuses = at == null
        ? const <Object?>[]
        : await _statuses(engine);
    if (at != null) {
      // ignore: avoid_print
      print(
        'stopped at ${at.done} of ${at.total} frames: the render queue says ${shown(statuses)}',
      );
    }
    final String? why = _judged(stop, at, statuses);
    if (why != null) throw RunnerFailure(why);
    if (failure != null) throw failure;
    return answer;
  }

  /// The status of each item of the engine's render queue, as `renderQueue.list` gives it.
  Future<List<Object?>> _statuses(EffectsEngine engine) async {
    final Object? list = await answered(
      engine.renderQueue.list(),
      'the render queue list',
    );
    final (:bool found, :Object? value) = valueAt(list, '/items');
    if (!found || value is! List<Object?>) {
      throw RunnerFailure('the render queue lists no items: ${shown(list)}');
    }
    return <Object?>[
      for (final Object? item in value) valueAt(item, '/status').value,
    ];
  }

  /// Why a call the scenario stops at a fraction proves nothing about the stop, or null when it
  /// does, given the report the listener stopped it at and the statuses of the render queue's items
  /// once it answered: the call must have been stopped there, and an export of it must have met the
  /// stop, which the queue records as `UserStopped`.
  static String? _judged(
    Stop stop,
    Progress? stoppedAt,
    List<Object?> statuses,
  ) {
    final double? cancelAt = stop.cancelAt;
    if (cancelAt == null) return null;
    const String race =
        'the export won the race, which the SDK has no way to hold';
    if (stoppedAt == null) {
      return 'the call answered before its export reached ${shown(cancelAt)} of its frames, so no '
          'stop reached it: $race';
    }
    if (!statuses.contains('UserStopped')) {
      return 'the stop came at ${stoppedAt.done} of ${stoppedAt.total} frames, and the render '
          'queue says ${shown(statuses)}, with no export "UserStopped": every frame was rendered '
          'before the stop reached the export, so $race';
    }
    return null;
  }

  /// The failure of one expectation, if it does not hold.
  static String? failureOf(Expect expect, List<List<Object?>> outputs) {
    final String at = 'step ${expect.step} ${expect.pointer}';
    if (expect.step < 0 || expect.step >= outputs.length) {
      return '$at: the step did not run';
    }
    final List<Object?> documents = outputs[expect.step];
    if (expect.output < 0 || expect.output >= documents.length) {
      return '$at: the step printed ${documents.length} documents, none at ${expect.output}';
    }
    final (:bool found, :Object? value) = valueAt(
      documents[expect.output],
      expect.pointer,
    );
    if (!found) return '$at: the output has no such value';
    final int? length = expect.length;
    if (length != null) {
      final int? held = switch (value) {
        final List<Object?> items => items.length,
        final Map<Object?, Object?> fields => fields.length,
        _ => null,
      };
      if (held == null) {
        return '$at: found ${shown(value)}, which holds no items';
      }
      return held == length ? null : '$at: holds $held items, expected $length';
    }
    if (expect.contains case final String text) {
      return value is String && value.contains(text)
          ? null
          : '$at: found ${shown(value)}, which does not hold the text ${shown(text)}';
    }
    return sameJson(value, expect.equals)
        ? null
        : '$at: found ${shown(value)}, expected ${shown(expect.equals)}';
  }

  /// The failure of one folder rule, given all the [names] its folder holds, if they are not exactly
  /// the names it says: a name that starts with a dot is one of the engine's own working files, and is
  /// not counted.
  static String? folderFailure(Folder rule, List<String> names) {
    final String held = shown(
      _ordered(names.where((String name) => !name.startsWith('.'))),
    );
    final String expected = shown(_ordered(rule.holds));
    return held == expected
        ? null
        : '${rule.path} holds $held, expected $expected';
  }

  /// The failures of one comparison of files, as far as a phone makes it: the plug-in's file is
  /// there and holds something, and, when [onTheCPU] holds the folder of the scenario made on the
  /// CPU, a file the corpus holds to a pixels tolerance is within it of the CPU's own. What else it
  /// is held against is the oracle's, which only the desktop has.
  static Future<List<String>> compareFailures(
    Compare compare,
    String container, {
    String? onTheCPU,
  }) async {
    final String path = '$container/${compare.actual}';
    final int? held = switch (FileSystemEntity.typeSync(path)) {
      FileSystemEntityType.directory => Directory(path).listSync().length,
      FileSystemEntityType.file => File(path).lengthSync(),
      _ => null,
    };
    if (held == null) {
      return <String>['${compare.actual}: the step wrote no such file'];
    }
    if (held == 0) return <String>['${compare.actual}: is empty'];
    final Tolerance? tolerance = compare.pixels;
    if (tolerance == null || onTheCPU == null) return const <String>[];
    return <String>[
      for (final String failure in await pixelFailures(
        File(path),
        File('$onTheCPU/${compare.actual}'),
        tolerance,
      ))
        "${compare.actual} against the CPU's: $failure",
    ];
  }
}

/// What one step printed: its documents, and where the engine rendered when the step asked for the GPU.
typedef _Printed = ({List<Object?> documents, Object? rendersOn});
