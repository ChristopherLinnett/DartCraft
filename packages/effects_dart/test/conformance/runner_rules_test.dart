// What the parent's runners of the corpus hold alike, made through this runner's own code: each case of
// `runner-rules.toml`, as the built parent of the pin holds it, comes out in the words the file gives.

import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/conformance/corpus.dart';
import '../../example/integration_test/conformance/corpus_files.dart';
import '../../example/integration_test/conformance/scenario_runner.dart';
import '../../tool/conformance_corpus.dart';
import '../support/corpus_text.dart';
import '../support/workbench.dart';

/// A corpus of one scenario the plug-in runs in [steps] steps, with [body], as `corpus.toml` writes it.
Scenario read(
  Map<String, Object?> body, {
  int steps = 1,
  Map<String, Object?> figures = const <String, Object?>{},
}) => Corpus.read(<String, Object?>{
  'scenario': <Object?>[
    <String, Object?>{
      'id': 'X',
      'title': 'x',
      'sides': 'plugin',
      'step': <Object?>[
        for (int step = 0; step < steps; step++)
          <String, Object?>{
            'call': <Object?>[
              <String, Object?>{'kind': 'request', 'method': 'info'},
            ],
          },
      ],
      ...body,
    },
  ],
}, figures: figures).scenarios.single;

/// The texts [value], a list of them, holds.
List<String> texts(Object? value) =>
    ((value ?? const <Object?>[]) as List<Object?>).cast<String>();

void main() {
  group('a case of the parent\'s rules, at the pin', () {
    late String rules;
    setUp(() {
      rules = utf8.decode(
        PinnedCorpus.read(
          pin: Parent.read(workspaceRoot),
          environment: Platform.environment,
        ).rules,
      );
    });

    test('of how a failure writes a value', () {
      for (final Map<String, Object?> row in ruleRows(
        rules,
        'value',
        keys: const <String>{'json', 'text'},
      )) {
        final String json = row['json']! as String;
        expect(shown(jsonDecode(json)), row['text'], reason: json);
      }
    }, skip: runWithoutParent());

    test('of what a folder rule holds', () {
      for (final Map<String, Object?> row in ruleRows(
        rules,
        'folder',
        keys: const <String>{'names', 'rule'},
        optional: const <String>{'fails'},
      )) {
        final Folder rule = read(<String, Object?>{
          'folder': <Object?>[row['rule']],
        }).folders.single;
        expect(
          ScenarioRunner.folderFailure(rule, texts(row['names'])),
          row['fails'],
          reason: '$row',
        );
      }
    }, skip: runWithoutParent());

    test('of the figure an expectation names', () {
      for (final Map<String, Object?> row in ruleRows(
        rules,
        'figure',
        keys: const <String>{'figures', 'expect'},
        optional: const <String>{'equals', 'length', 'fails'},
      )) {
        Expect held() => read(<String, Object?>{
          'expect': <Object?>[row['expect']],
        }, figures: row['figures']! as Map<String, Object?>).expects.single;
        if (row['fails'] case final String fails) {
          expect(
            corpusRefusalOf(held),
            'X: the expectation of step 0: $fails',
            reason: '$row',
          );
        } else {
          final Expect expected = held();
          expect(expected.equals, row['equals'], reason: '$row');
          expect(expected.length, row['length'], reason: '$row');
        }
      }
    }, skip: runWithoutParent());

    test('of the pointers of a comparison, and of what is refused first', () {
      for (final Map<String, Object?> table in ruleRows(
        rules,
        'same',
        keys: const <String>{'corpus', 'cases'},
      )) {
        final String corpus = table['corpus']! as String;
        expect(Corpus.parse(corpus).scenarios, hasLength(1));
        final List<Object?> cases = table['cases']! as List<Object?>;
        expect(cases, isNotEmpty);
        for (final Object? each in cases) {
          final Map<String, Object?> row = each! as Map<String, Object?>;
          expect(row.keys, unorderedEquals(<String>['rule', 'refused']));
          expect(
            corpusRefusalOf(() => Corpus.parse('$corpus${row['rule']}'))
                .split('\n')
                .first,
            row['refused'],
            reason: '${row['rule']}',
          );
        }
      }
    }, skip: runWithoutParent());

    test('of a failure inside an answer, and of where it is stated', () {
      final List<ReportedFailure> failures = ReportedFailure.listIn(rules);
      for (final Map<String, Object?> row in ruleRows(
        rules,
        'answer',
        keys: const <String>{'prints'},
        optional: const <String>{'says', 'step', 'output', 'own', 'beside'},
      )) {
        final List<List<Object?>> outputs = <List<Object?>>[
          for (final Object? step in row['prints']! as List<Object?>)
            texts(step).map(jsonDecode).toList(),
        ];
        final List<Object?> says = <Object?>[?row['says']];
        List<String> statedAt(String pointer) => unstatedFailures(
          read(<String, Object?>{
            'expect': <Object?>[
              <String, Object?>{
                'step': row['step'] ?? 0,
                'output': row['output'] ?? 0,
                'pointer': pointer,
                'equals': true,
              },
            ],
          }, steps: outputs.length).expects,
          outputs,
          failures,
        );
        expect(
          unstatedFailures(const <Expect>[], outputs, failures),
          says,
          reason: '$row',
        );
        for (final String pointer in texts(row['own'])) {
          expect(statedAt(pointer), isEmpty, reason: '$says at `$pointer`');
        }
        for (final String pointer in texts(row['beside'])) {
          expect(statedAt(pointer), says, reason: '$says beside `$pointer`');
        }
      }
    }, skip: runWithoutParent());
  });

  group('refuses rules this runner cannot hold', () {
    String refusal(String rules) =>
        corpusRefusalOf(() => ReportedFailure.listIn(rules));

    test('text that is no TOML, and a table that holds nothing', () {
      expect(refusal('failure = ['), startsWith('$rulesFile is no TOML: '));
      for (final String none in <String>['', 'failure = []', 'failure = 1']) {
        expect(
          refusal(none),
          '$rulesFile: the table `failure` holds nothing',
          reason: none,
        );
      }
    });

    test('a row that lacks a key, holds one this runner does not know, or is '
        'none', () {
      for (final String row in <String>[
        '{ reports = { "/ok" = "false" } }',
        '{ reports = { "/ok" = "false" }, fields = ["/ok"], since = 5 }',
        '5',
      ]) {
        expect(
          refusal('failure = [$row]'),
          startsWith('$rulesFile/failure[0] is no row this runner reads: '),
          reason: row,
        );
      }
    });

    test('a pointer that names no place, among what a failure reports or its '
        'fields', () {
      for (final String row in <String>[
        '{ reports = { "ok" = "false" }, fields = ["/ok"] }',
        '{ reports = { "/ok" = "false" }, fields = ["ok"] }',
      ]) {
        expect(
          refusal('failure = [$row]'),
          '$rulesFile/failure[0]: "ok" is no RFC 6901 pointer: it neither is empty nor starts '
          'with a slash',
          reason: row,
        );
      }
    });
  });
}
