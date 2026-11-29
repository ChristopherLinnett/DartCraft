// The scenarios of the parent's corpus that this runner does not run through Dart, each with the
// reason, in the one place the runner reads. A scenario the corpus gains is run unless it is named
// here, so it can neither be skipped without a word nor named without a reason: the plan refuses
// one the runner cannot run, and a name the corpus no longer holds.

import 'corpus.dart';
import 'scenario_runner.dart';

/// The scenarios left out, by id, each with why the Dart door cannot make what it asks.
///
/// Every one asks for a frame as a file. `EffectsEngine.frameBytes` answers premultiplied BGRA
/// pixels and `frameImage` an image, so Dart has neither the engine's PNG nor a straight-alpha
/// form, and a call it cannot make is no call to hold to the native SDKs' answers.
const Map<String, String> scenariosLeftOut = <String, String>{
  'T6':
      'its frame is written as the engine\'s PNG, which no frame call of EffectsEngine answers '
      '(frameBytes is premultiplied BGRA, frameImage an image)',
  'T7':
      'its frame is straight RGBA, which no frame call of EffectsEngine answers (frameBytes is '
      'premultiplied BGRA)',
  'T8':
      'its frame is written as the engine\'s PNG, as T6\'s, and its step asks for the GPU, which '
      'this runner never holds to the CPU\'s render',
  'T17':
      'its frame is a template\'s (`template`, `values` and `frame` keys), which the six '
      'arguments of frameBytes cannot name, written as the engine\'s PNG',
  'T26': 'its frames are written as the engine\'s PNG, which no frame call of EffectsEngine answers',
};

/// What the runner makes of a corpus: the scenarios the plug-in runs, in the corpus's order, and the
/// ones of them it leaves out, each with its reason.
final class Plan {
  const Plan._(this.scenarios, this.leftOut);

  /// The plan of [corpus] against the scenarios [named] left out.
  ///
  /// Throws a [CorpusRefusal] naming every scenario that is named but not in the corpus for the
  /// plug-in, or named though the runner could run it, or not named though it holds a call the
  /// runner cannot make: each of them is the reader's to settle before anything runs.
  factory Plan.of(
    Corpus corpus, [
    Map<String, String> named = scenariosLeftOut,
  ]) {
    final List<Scenario> scenarios = <Scenario>[
      for (final Scenario scenario in corpus.scenarios)
        if (scenario.sides.runsPlugin) scenario,
    ];
    final Set<String> ids = <String>{
      for (final Scenario scenario in scenarios) scenario.id,
    };
    final List<String> problems = <String>[
      for (final String id in named.keys)
        if (!ids.contains(id))
          '$id is left out, and the corpus holds no scenario of that id for the plug-in',
      for (final Scenario scenario in scenarios)
        ..._problemsOf(scenario, named.containsKey(scenario.id)),
    ];
    if (problems.isNotEmpty) throw CorpusRefusal(problems.join('\n'));
    return Plan._(scenarios, <Scenario, String>{
      for (final Scenario scenario in scenarios)
        if (named[scenario.id] case final String reason) scenario: reason,
    });
  }

  static List<String> _problemsOf(Scenario scenario, bool isNamed) {
    final String? why = unrunnableBy(scenario);
    if (isNamed && why == null) {
      return <String>[
        '${scenario.id} is left out, and the runner can run it: take it out of the list',
      ];
    }
    if (!isNamed && why != null) {
      return <String>[
        '${scenario.id} $why, which this runner cannot make: run it or name it, with its reason, '
            'among the scenarios left out',
      ];
    }
    return const <String>[];
  }

  /// Every scenario the plug-in runs, in the corpus's order: the ones the runner runs and the ones it
  /// leaves out.
  final List<Scenario> scenarios;

  /// The scenarios the runner runs, in the corpus's order.
  List<Scenario> get run => <Scenario>[
    for (final Scenario scenario in scenarios)
      if (!leftOut.containsKey(scenario)) scenario,
  ];

  /// The scenarios left out, with the reason each is.
  final Map<Scenario, String> leftOut;
}
