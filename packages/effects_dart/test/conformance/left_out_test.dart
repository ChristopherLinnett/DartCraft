// What the runner does with a corpus: it runs every scenario the plug-in runs unless one is named as
// left out with its reason, so a scenario the corpus gains is run, or fails by name until it is.

import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/conformance/corpus.dart';
import '../../example/integration_test/conformance/left_out.dart';
import '../support/corpus_text.dart';

const String request = '''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "info"
''';

const String frame = '''
[[scenario.step]]
[[scenario.step.call]]
kind = "frame"
params = { time = 1 }
format = "png"
out = "frame.png"
''';

const String frameNoObject = '''
[[scenario.step]]
[[scenario.step.call]]
kind = "frame"
params = [1]
format = "png"
out = "frame.png"
''';

const String oracleAlone = '''
[[scenario.step]]
args = ["info"]
''';

const String noObject = '''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "info"
params = [1]
''';

const String gpu = '''
[[scenario.step]]
[scenario.step.host]
gpu = true
[[scenario.step.call]]
kind = "request"
method = "info"
''';

/// The words the plan of [corpus] against the scenarios [named] left out is refused with.
String refusalOf(String corpus, Map<String, String> named) =>
    corpusRefusalOf(() => Plan.of(Corpus.parse(corpus), named));

void main() {
  test('a scenario the corpus gains is run, and one named is left out with its '
      'reason, in the corpus\'s order', () {
    final Plan plan = Plan.of(
      Corpus.parse(
        scenario(request, id: 'T1') +
            scenario(frameNoObject, id: 'T2') +
            scenario(oracleAlone, id: 'T3', sides: 'oracle') +
            scenario(request, id: 'T4'),
      ),
      <String, String>{'T2': 'a frame'},
    );
    expect(plan.run.map((Scenario s) => s.id), <String>['T1', 'T4']);
    expect(plan.scenarios.map((Scenario s) => s.id), <String>[
      'T1',
      'T2',
      'T4',
    ]);
    expect(
      <String, String>{
        for (final MapEntry<Scenario, String> left in plan.leftOut.entries)
          left.key.id: left.value,
      },
      <String, String>{'T2': 'a frame'},
    );
  });

  test(
    'a scenario with a frame call is run, whatever the format it writes',
    () {
      final Plan plan = Plan.of(
        Corpus.parse(
          scenario(frame, id: 'T1') +
              scenario(frame.replaceFirst('png', 'rgba8'), id: 'T2'),
        ),
        <String, String>{},
      );
      expect(plan.run.map((Scenario s) => s.id), <String>['T1', 'T2']);
      expect(plan.leftOut, isEmpty);
    },
  );

  test(
    'a scenario with a frame call whose parameters are no object and that is '
    'not named fails the plan by its id',
    () {
      expect(
        refusalOf(scenario(frameNoObject, id: 'T27'), <String, String>{}),
        'T27 sends frame parameters that are no object, which this runner cannot make: run it or '
        'name it, with its reason, among the scenarios left out',
      );
    },
  );

  test(
    'a scenario that asks for the GPU is run, and may not be left out for it',
    () {
      final Plan plan = Plan.of(
        Corpus.parse(scenario(gpu, id: 'T28')),
        <String, String>{},
      );
      expect(plan.run.map((Scenario s) => s.id), <String>['T28']);
      expect(plan.leftOut, isEmpty);
      expect(
        refusalOf(scenario(gpu, id: 'T28'), <String, String>{'T28': 'the GPU'}),
        'T28 is left out, and the runner can run it: take it out of the list',
      );
    },
  );

  test('a scenario that sends a request parameters that are no object and is '
      'not named fails the plan by its id, and may be named', () {
    expect(
      refusalOf(scenario(noObject, id: 'T29'), <String, String>{}),
      'T29 sends `info` parameters that are no object, which this runner cannot make: run it or '
      'name it, with its reason, among the scenarios left out',
    );
    expect(
      Plan.of(Corpus.parse(scenario(noObject, id: 'T29')), <String, String>{
        'T29': 'a list',
      }).run,
      isEmpty,
    );
  });

  test('a scenario the corpus gains under the id of one left out is refused, '
      'and is never left out with it', () {
    expect(
      refusalOf(
        scenario(frame, id: 'T1') + scenario(frame, id: 'T1'),
        <String, String>{'T1': 'a frame'},
      ),
      'scenario id "T1" is empty or repeated: every failure names its scenario by id',
    );
  });

  test('a scenario named as left out that the runner can run fails the plan, '
      'so a reason cannot hide one', () {
    expect(
      refusalOf(scenario(request, id: 'T1'), <String, String>{
        'T1': 'no reason',
      }),
      'T1 is left out, and the runner can run it: take it out of the list',
    );
  });

  test('a name the corpus holds no scenario for, or only for the oracle, '
      'fails the plan', () {
    expect(
      refusalOf(
        scenario(frameNoObject, id: 'T1') +
            scenario(oracleAlone, id: 'T2', sides: 'oracle'),
        <String, String>{'T1': 'a frame', 'T2': 'a frame', 'T99': 'gone'},
      ),
      'T2 is left out, and the corpus holds no scenario of that id for the plug-in\n'
      'T99 is left out, and the corpus holds no scenario of that id for the plug-in',
    );
  });

  test('every problem is named at once', () {
    expect(
      refusalOf(
        scenario(frameNoObject, id: 'T1') + scenario(request, id: 'T2'),
        <String, String>{'T2': 'no reason'},
      ).split('\n'),
      hasLength(2),
    );
  });

  test('every scenario the runner leaves out says why in its name', () {
    for (final MapEntry<String, String> left in scenariosLeftOut.entries) {
      expect(left.value, isNotEmpty, reason: '${left.key} says why');
    }
  });
}
