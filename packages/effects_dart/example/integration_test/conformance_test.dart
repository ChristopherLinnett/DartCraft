// The parent's conformance corpus on a device, through Dart: every scenario of
// `conformance/effects/corpus.toml` the plug-in runs and that the Dart door can make, run on the
// engine the plugin starts, and held to what the corpus says of it, as the parent's own Swift and
// Kotlin runners hold their SDKs on the same corpus. Each scenario left out is named with its
// reason (`conformance/left_out.dart`). Nothing in this file asks which platform it runs on.
//
// The corpus is the parent's, put in `assets/conformance/` by `tool/conformance_corpus.dart`, which
// the repository never commits and the package never publishes.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:integration_waits/waits.dart';

import 'conformance/corpus.dart';
import 'conformance/corpus_files.dart';
import 'conformance/left_out.dart';
import 'conformance/scenario_runner.dart';
import 'parent_assets.dart';

/// The path of a file of the corpus among the app's assets.
String assetOf(String path) => '$corpusFolder/$path';

/// How long a scenario may take: its exports render on a phone's own pace.
const Timeout scenarioTimeout = Timeout(Duration(minutes: 10));

Future<void> main() async {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<String> textOf(String file) async => utf8.decode(
    await parentAsset(
      assetOf(file),
      stamp: assetOf(corpusStamp),
      command: corpusCommand,
    ),
  );

  final String text;
  final Plan plan;
  final List<ReportedFailure> failures;
  final List<Scenario> underContainer;
  try {
    text = await textOf(corpusFile);
    plan = Plan.of(
      Corpus.parse(
        text,
        figures: jsonDecode(await textOf(figuresFile)) as Map<String, Object?>,
      ),
    );
    final String rules = await textOf(rulesFile);
    failures = ReportedFailure.listIn(rules);
    underContainer = <Scenario>[
      for (final Map<String, Object?> row in ruleRows(
        rules,
        'container',
        keys: const <String>{'corpus'},
      ))
        ...Corpus.parse(row['corpus']! as String).scenarios,
    ];
  } on ParentAssetRefusal catch (refusal) {
    refuse(refusal.message);
    return;
  } on CorpusRefusal catch (refusal) {
    refuse(refusal.message);
    return;
  }

  // Every scenario a test is declared for below, run or left out, in order, and the ones whose test
  // has begun to run, so a scenario that is counted and then never run is told too.
  final List<String> declared = <String>[];
  final List<String> began = <String>[];

  for (final Scenario scenario in plan.scenarios) {
    declared.add(scenario.id);
    final String? reason = plan.leftOut[scenario];
    boundedTest(
      '$scenario',
      () {
        began.add(scenario.id);
        return holdScenario(scenario, failures);
      },
      skip: reason == null ? null : 'left out: $reason',
      timeout: scenarioTimeout,
    );
  }

  for (final Scenario scenario in underContainer) {
    boundedTest(
      'a path of a step that says where the scenario\'s folder is leads into it',
      () => holdScenario(scenario, failures),
      timeout: scenarioTimeout,
    );
  }

  // Declared last, so it runs after every scenario has.
  boundedTest('every scenario the plug-in runs is run or left out, by name', () {
    final List<String> held = pluginScenarioIds(text);
    // ignore: avoid_print
    print(
      'the Dart run takes ${plan.run.length} scenarios and leaves out ${plan.leftOut.length}, of '
      "the corpus's ${held.length} that the plug-in runs",
    );
    expect(plan.run, isNotEmpty);
    expect(declared, held);
    expect(began, <String>[
      for (final Scenario scenario in plan.run) scenario.id,
    ]);
  }, timeout: testLimit);
}

/// Declares the one test of a run that has no corpus to take, which fails saying [why]: there are then
/// no scenarios to name.
void refuse(String why) => boundedTest(
  'the corpus is one this runner takes',
  () => fail(why),
  timeout: testLimit,
);

/// Runs [scenario] on engines of its own, and fails with everything it found wrong, a failure of
/// [failures] that an answer reports and the scenario states nothing of among it.
Future<void> holdScenario(
  Scenario scenario,
  List<ReportedFailure> failures,
) async {
  final Directory root = Directory.systemTemp.createTempSync('conformance-');
  addTearDown(() => root.deleteSync(recursive: true));
  final ScenarioRunner runner = ScenarioRunner(
    root: root,
    // The runner's one wait owns each step's start and end; nothing here wraps it again.
    read: (String path) async => bytesOf(
      await answered(rootBundle.load(assetOf(path)), 'the corpus asset'),
    ),
    failures: failures,
  );
  final Outcome outcome = await runner.run(scenario);
  // ignore: avoid_print
  print(
    '${scenario.id}: ${outcome.steps} steps, ${outcome.checks} checks made here, '
    '${outcome.withheld} comparisons with the oracle left to the desktop runner'
    '${outcome.rendersOn.isEmpty ? '' : ', on the two passes the engine was asked and rendered on '
              '${outcome.rendersOn.map(jsonEncode).join(' and then ')}'}',
  );
  expect(outcome.failures, isEmpty, reason: '${scenario.id} failed');
  expect(
    outcome.steps,
    scenario.steps.length,
    reason: '${scenario.id} ran every one of its steps',
  );
}
