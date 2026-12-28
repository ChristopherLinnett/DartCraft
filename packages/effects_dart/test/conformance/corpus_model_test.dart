// The model of the parent's conformance corpus: it reads what the parent's three runners read, and
// refuses, by name, a key or a kind they refuse. A check the corpus gains must be read here in the
// same change, or the model fails it.

import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/conformance/corpus.dart';
import '../../example/integration_test/conformance/corpus_files.dart';
import '../../example/integration_test/conformance/left_out.dart';
import '../../tool/conformance_corpus.dart';
import '../support/corpus_text.dart';
import '../support/workbench.dart';

/// The words the corpus [text] is refused with.
String refusalOf(String text) => corpusRefusalOf(() => Corpus.parse(text));

/// A scenario both sides run that reads whole, with [more] after it.
String good([String more = '']) => scenario('''
[[scenario.step]]
args = ["info"]
[[scenario.step.call]]
kind = "request"
method = "info"
$more''', sides: 'both');

void main() {
  group('reads the scenario the parent\'s runners read', () {
    test('every table, with the keys only the oracle uses set aside', () {
      final Corpus corpus = Corpus.parse(
        '''
[[scenario]]
id = "T1"
title = "everything"
sides = "both"
[[scenario.fixture]]
from = "fixtures/a.json"
to = "a.json"
names_container = true
[[scenario.step]]
args = ["info"]
fails = true
stdin = ["one", "two"]
under_way = 1
[scenario.step.host]
plugins = "plug-ins"
gpu = true
[[scenario.step.call]]
kind = "request"
method = "run"
params = { steps = [] }
files = { script = "a.jsonl" }
progress = { cancel_at = 0.5 }
[[scenario.step.call]]
kind = "frame"
params = { time = 2 }
format = "rgba8"
out = "frame.png"
[[scenario.step.call]]
kind = "mcp"
[[scenario.expect]]
step = 0
output = 1
pointer = "/a"
equals = false
[[scenario.expect]]
step = 0
pointer = ""
length = 3
[[scenario.expect]]
step = 0
pointer = "/said"
contains = "part"
[[scenario.expect]]
step = 0
pointer = "/version"
equals_figure = "version"
[[scenario.expect]]
step = 0
pointer = "/tools"
length_figure = "tools"
[[scenario.same]]
kind = "output"
step = 0
omit = ["/mode"]
entries = [{ pointer = "", key = "id", prefix = "effect.", omit = ["/why"] }]
within = [{ pointer = "/text", omit = ["/why"] }]
[[scenario.same]]
kind = "timings"
step = 0
[[scenario.folder]]
path = "."
holds = ["a", "b"]
[[scenario.compare]]
kind = "frames"
actual = "a.mp4"
reference = "a.mp4"
actual_frame = 1
reference_frame = 2
exact = true
[[scenario.compare]]
kind = "pixels"
actual = "a.png"
reference = "a.png"
tolerance = 1
allowed_fraction = 0.003
cap = 4
[[scenario.compare]]
kind = "identical"
actual = "seq"
reference = "seq"
[[scenario.compare]]
kind = "json"
actual = "a.ecproj"
reference = "a.ecproj"
''',
        figures: <String, Object?>{'version': '9.9.9', 'tools': 3},
      );
      final Scenario read = corpus.scenarios.single;
      expect(read.toString(), 'T1: everything');
      expect(read.sides, Sides.both);
      expect(read.fixtures.single.namesContainer, isTrue);
      final Step step = read.steps.single;
      expect(step.stdin, <String>['one', 'two']);
      expect(step.underWay, 1);
      expect(step.host!.plugins, 'plug-ins');
      expect(step.host!.gpu, isTrue);
      final RequestCall request = step.calls[0] as RequestCall;
      expect(request.method, 'run');
      expect(request.params, <String, Object?>{'steps': <Object?>[]});
      expect(request.files, <String, String>{'script': 'a.jsonl'});
      expect(request.progress!.cancelAt, 0.5);
      final FrameCall frame = step.calls[1] as FrameCall;
      expect(frame.format, FrameFormat.rgba8);
      expect(frame.out, 'frame.png');
      expect(step.calls[2], isA<McpCall>());
      expect(read.expects[0].output, 1);
      expect(read.expects[0].equals, false);
      expect(read.expects[1].length, 3);
      expect(read.expects[2].contains, 'part');
      expect(read.expects[3].equals, '9.9.9');
      expect(read.expects[4].length, 3);
      expect(read.folders.single.holds, <String>['a', 'b']);
      expect(step.args, <String>['info']);
      expect(step.fails, isTrue);
      expect(read.sames.map((Same same) => same.step), <int>[0, 0]);
      expect(read.compares.map((Compare c) => c.kind), <CompareKind>[
        CompareKind.frames,
        CompareKind.pixels,
        CompareKind.identical,
        CompareKind.json,
      ]);
      expect(
        read.compares[1].pixels,
        const Tolerance(levels: 1, allowedFraction: 0.003, cap: 4),
      );
      expect(read.compares.first.pixels, isNull);
    });

    test('a pixels comparison takes the defaults of no tolerance when it names '
        'none, and a cap of its tolerance when it names no cap', () {
      final Scenario read = Corpus.parse(
        scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "info"
[[scenario.compare]]
kind = "pixels"
actual = "a"
reference = "a"
[[scenario.compare]]
kind = "pixels"
actual = "b"
reference = "b"
tolerance = 2'''),
      ).scenarios.single;
      expect(
        read.compares[0].pixels,
        const Tolerance(levels: 0, allowedFraction: 0.0, cap: 0),
      );
      expect(
        read.compares[1].pixels,
        const Tolerance(levels: 2, allowedFraction: 0.0, cap: 2),
      );
    });

    test('a call with no params has an empty object, and a scenario with no '
        'sides runs on both', () {
      final Scenario read = Corpus.parse(
        '[[scenario]]\nid = "T1"\ntitle = "a"\n[[scenario.step]]\nargs = ["info"]\n'
        '[[scenario.step.call]]\nkind = "request"\nmethod = "info"\n',
      ).scenarios.single;
      expect(
        (read.steps.single.calls.single as RequestCall).params,
        <String, Object?>{},
      );
      expect(read.sides, Sides.both);
      expect(read.sides.runsPlugin, isTrue);
      expect(Sides.oracle.runsPlugin, isFalse);
    });

    test('a cancel_at written as a whole number is a fraction too', () {
      final Scenario read = Corpus.parse(
        scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "export"
progress = { cancel_at = 1 }
'''),
      ).scenarios.single;
      expect(
        (read.steps.single.calls.single as RequestCall).progress!.cancelAt,
        1.0,
      );
    });

    test('a stop is met at the first report past its fraction, and never by a '
        'call that has not said how many frames it has', () {
      final Stop stop =
          (Corpus.parse(
                    scenario('''
[[scenario.step]]
[[scenario.step.call]]
kind = "request"
method = "export"
progress = { cancel_at = 0.5 }
'''),
                  ).scenarios.single.steps.single.calls.single
                  as RequestCall)
              .progress!;
      expect(stop.stops(done: 4, total: 10), isFalse);
      expect(stop.stops(done: 5, total: 10), isTrue);
      expect(stop.stops(done: 6, total: 10), isTrue);
      expect(stop.stops(done: 0, total: 0), isFalse);
    });
  });

  group('refuses what the parent\'s runners refuse', () {
    // What is refused: the table's name, its text, the place the refusal names, and the key.
    final List<(String, String, String, String)>
    unreadKeys = <(String, String, String, String)>[
      ('the corpus', 'bogus = 1\n', 'the corpus', 'bogus'),
      (
        'a scenario',
        scenario('bogus = 1'),
        'the corpus/scenario[0] (T1)',
        'bogus',
      ),
      (
        'a fixture',
        scenario('[[scenario.fixture]]\nfrom = "a"\nto = "b"\nbogus = 1'),
        'the corpus/scenario[0] (T1)/fixture[0]',
        'bogus',
      ),
      (
        'a step',
        scenario('[[scenario.step]]\nbogus = 1'),
        'the corpus/scenario[0] (T1)/step[0]',
        'bogus',
      ),
      (
        'a host',
        scenario('[[scenario.step]]\n[scenario.step.host]\nbogus = 1'),
        'the corpus/scenario[0] (T1)/step[0]/host',
        'bogus',
      ),
      (
        'a request',
        scenario(
          '[[scenario.step]]\n[[scenario.step.call]]\nkind = "request"\n'
          'method = "info"\nbogus = 1',
        ),
        'the corpus/scenario[0] (T1)/step[0]/call[0]',
        'bogus',
      ),
      (
        'a frame, which holds no method',
        scenario(
          '[[scenario.step]]\n[[scenario.step.call]]\nkind = "frame"\n'
          'format = "png"\nout = "a"\nmethod = "info"',
        ),
        'the corpus/scenario[0] (T1)/step[0]/call[0]',
        'method',
      ),
      (
        'an mcp, which holds no params',
        scenario(
          '[[scenario.step]]\n[[scenario.step.call]]\nkind = "mcp"\nparams = {}',
        ),
        'the corpus/scenario[0] (T1)/step[0]/call[0]',
        'params',
      ),
      (
        'a progress',
        scenario(
          '[[scenario.step]]\n[[scenario.step.call]]\nkind = "request"\n'
          'method = "export"\nprogress = { bogus = 1 }',
        ),
        'the corpus/scenario[0] (T1)/step[0]/call[0]/progress',
        'bogus',
      ),
      (
        'an expectation',
        scenario(
          '[[scenario.expect]]\nstep = 0\npointer = ""\nequals = 1\nbogus = 1',
        ),
        'the corpus/scenario[0] (T1)/expect[0]',
        'bogus',
      ),
      (
        'a rule of timings, which compares nothing to omit',
        scenario('[[scenario.same]]\nkind = "timings"\nstep = 0\nomit = []'),
        'the corpus/scenario[0] (T1)/same[0]',
        'omit',
      ),
      (
        'a folder',
        scenario('[[scenario.folder]]\npath = "."\nholds = []\nbogus = 1'),
        'the corpus/scenario[0] (T1)/folder[0]',
        'bogus',
      ),
      (
        'an identical comparison, which holds no tolerance',
        scenario(
          '[[scenario.compare]]\nkind = "identical"\nactual = "a"\n'
          'reference = "a"\ntolerance = 1',
        ),
        'the corpus/scenario[0] (T1)/compare[0]',
        'tolerance',
      ),
      (
        'a frames comparison, which holds no cap',
        scenario(
          '[[scenario.compare]]\nkind = "frames"\nactual = "a"\nreference = "a"\ncap = 1',
        ),
        'the corpus/scenario[0] (T1)/compare[0]',
        'cap',
      ),
      (
        'a pixels comparison, which holds no exact',
        scenario(
          '[[scenario.compare]]\nkind = "pixels"\nactual = "a"\n'
          'reference = "a"\nexact = true',
        ),
        'the corpus/scenario[0] (T1)/compare[0]',
        'exact',
      ),
    ];
    for (final (String, String, String, String) unread in unreadKeys) {
      test('a key of ${unread.$1} the runner does not read', () {
        expect(
          refusalOf(unread.$2),
          '${unread.$3}: the runner does not read the key `${unread.$4}`',
        );
      });
    }

    final Map<String, (String, String)> unreadKinds =
        <String, (String, String)>{
          'a call': (
            '[[scenario.step]]\n[[scenario.step.call]]\nkind = "bogus"',
            'the corpus/scenario[0] (T1)/step[0]/call[0]: the runner does not read the kind `bogus`',
          ),
          'a comparison': (
            '[[scenario.compare]]\nkind = "bogus"\nactual = "a"',
            'the corpus/scenario[0] (T1)/compare[0]: the runner does not read the kind `bogus`',
          ),
          'a rule of sameness': (
            '[[scenario.same]]\nkind = "bogus"\nstep = 0',
            'the corpus/scenario[0] (T1)/same[0]: the runner does not read the kind `bogus`',
          ),
          'a frame format': (
            '[[scenario.step]]\n[[scenario.step.call]]\nkind = "frame"\nformat = "bogus"\nout = "a"',
            'the corpus/scenario[0] (T1)/step[0]/call[0]: the runner does not read the format `bogus`',
          ),
        };
    for (final MapEntry<String, (String, String)> entry
        in unreadKinds.entries) {
      test('a kind of ${entry.key} the runner does not read', () {
        expect(refusalOf(scenario(entry.value.$1)), entry.value.$2);
      });
    }

    test('a kind of a side the runner does not read', () {
      expect(
        refusalOf(scenario('', sides: 'bogus')),
        'the corpus/scenario[0] (T1): the runner does not read the sides `bogus`',
      );
    });

    test('a scenario with no id, a value of the wrong type, and a key that is '
        'missing', () {
      expect(
        refusalOf('[[scenario]]\ntitle = "a"'),
        'the corpus/scenario[0]: `id` is missing',
      );
      expect(
        refusalOf('[[scenario]]\nid = 1\ntitle = "a"'),
        'the corpus/scenario[0]: `id` is not a text',
      );
      expect(
        refusalOf(
          scenario('[[scenario.expect]]\nstep = "0"\npointer = ""\nlength = 1'),
        ),
        'the corpus/scenario[0] (T1)/expect[0]: `step` is not a whole number',
      );
      for (final (String rule, String place, String key)
          in <(String, String, String)>[
            ('[[scenario.folder]]\npath = "."', 'folder[0]', 'holds'),
            ('[[scenario.same]]\nkind = "timings"', 'same[0]', 'step'),
            (
              '[[scenario.compare]]\nkind = "json"\nactual = "a"',
              'compare[0]',
              'reference',
            ),
            ('[[scenario.fixture]]\nfrom = "a"', 'fixture[0]', 'to'),
          ]) {
        expect(
          refusalOf(scenario(rule)),
          'the corpus/scenario[0] (T1)/$place: `$key` is missing',
        );
      }
      expect(
        refusalOf(scenario('[[scenario.folder]]\npath = "."\nholds = [1]')),
        'the corpus/scenario[0] (T1)/folder[0]/holds[0] is not text',
      );
      expect(
        refusalOf(
          scenario(
            '[[scenario.step]]\n[[scenario.step.call]]\nkind = "request"\nmethod = "run"\n'
            'files = { script = 1 }',
          ),
        ),
        'the corpus/scenario[0] (T1)/step[0]/call[0]/files/script is not text',
      );
    });

    // What only the oracle's side of the corpus uses is read all the same: a phone that dropped it
    // unread would take a corpus the desktop's runner refuses.
    for (final (String what, String body, String words)
        in <(String, String, String)>[
          (
            'an argument that is not text',
            '[[scenario.step]]\nargs = ["info", 1]',
            '/step[0]/args[1] is not text',
          ),
          (
            'an argument that is a date',
            '[[scenario.step]]\nargs = [1979-05-27]',
            '/step[0]/args[0] is not text',
          ),
          (
            'a `fails` that is not a bool',
            '[[scenario.step]]\nfails = 1',
            '/step[0]: `fails` is not a bool',
          ),
          (
            'a pointer left out that is not text',
            '[[scenario.same]]\nkind = "output"\nstep = 0\nomit = [1]',
            '/same[0]/omit[0] is not text',
          ),
          (
            'a key of entries',
            '[[scenario.same]]\nkind = "output"\nstep = 0\n'
                'entries = [{ pointer = "", key = "id", prefix = "a", omit = [], bogus = 1 }]',
            '/same[0]/entries[0]: the runner does not read the key `bogus`',
          ),
          (
            'entries that leave nothing out',
            '[[scenario.same]]\nkind = "output"\nstep = 0\n'
                'entries = [{ pointer = "", key = "id", prefix = "a" }]',
            '/same[0]/entries[0]: `omit` is missing',
          ),
          (
            'a key of a document within',
            '[[scenario.same]]\nkind = "output"\nstep = 0\n'
                'within = [{ pointer = "", omit = [], bogus = 1 }]',
            '/same[0]/within[0]: the runner does not read the key `bogus`',
          ),
          (
            'a frame that is not a whole number',
            '[[scenario.compare]]\nkind = "frames"\nactual = "a"\nreference = "a"\n'
                'actual_frame = 1.5',
            '/compare[0]: `actual_frame` is not a whole number',
          ),
          (
            'an `exact` that is not a bool',
            '[[scenario.compare]]\nkind = "frames"\nactual = "a"\nreference = "a"\nexact = 1',
            '/compare[0]: `exact` is not a bool',
          ),
          (
            'a tolerance past the last level',
            '[[scenario.compare]]\nkind = "pixels"\nactual = "a"\nreference = "a"\n'
                'tolerance = 256',
            '/compare[0]: `tolerance` is 256, and a level is 255 at most',
          ),
          (
            'a cap past the last level',
            '[[scenario.compare]]\nkind = "pixels"\nactual = "a"\nreference = "a"\ncap = 256',
            '/compare[0]: `cap` is 256, and a level is 255 at most',
          ),
          (
            'an output of an expectation below the first',
            '[[scenario.expect]]\nstep = 0\noutput = -1\npointer = ""\nlength = 1',
            '/expect[0]: `output` is -1, and counts from 0',
          ),
          (
            'a step of a comparison below the first',
            '[[scenario.same]]\nkind = "timings"\nstep = -1',
            '/same[0]: `step` is -1, and counts from 0',
          ),
          (
            'a cap below the first level',
            '[[scenario.compare]]\nkind = "pixels"\nactual = "a"\nreference = "a"\ncap = -1',
            '/compare[0]: `cap` is -1, and counts from 0',
          ),
          (
            'a fraction that is not a number',
            '[[scenario.compare]]\nkind = "pixels"\nactual = "a"\nreference = "a"\n'
                'allowed_fraction = "all"',
            '/compare[0]: `allowed_fraction` is not a number',
          ),
        ]) {
      test('$what, which only the desktop compares by', () {
        expect(refusalOf(scenario(body)), 'the corpus/scenario[0] (T1)$words');
      });
    }

    test('a corpus that holds no scenario', () {
      expect(refusalOf(''), 'the corpus holds no scenario');
      expect(refusalOf('scenario = []'), 'the corpus holds no scenario');
    });

    test('a scenario no failure could name', () {
      String repeated(String id) =>
          'scenario id "$id" is empty or repeated: every failure names its scenario by id';
      expect(refusalOf(good() + good()), repeated('T1'));
      expect(
        refusalOf(good().replaceFirst('id = "T1"', 'id = " "')),
        repeated(' '),
      );
    });

    // Each would be read, run as nothing or held as nothing, and pass.
    for (final (String what, String corpus, String words)
        in <(String, String, String)>[
          ('a scenario with no step', scenario(''), 'no step'),
          (
            'a step that makes no call',
            scenario('[[scenario.step]]'),
            'step 0 has no `call` for the plug-in',
          ),
          (
            'a step the oracle has nothing to run of',
            good().replaceFirst('args = ["info"]', ''),
            'step 0 has no `args` for the oracle',
          ),
          (
            'a step of a scenario the oracle runs alone that has nothing to run',
            scenario('[[scenario.step]]', sides: 'oracle'),
            'step 0 has no `args` for the oracle',
          ),
          (
            'a call of a scenario the oracle runs alone',
            good().replaceFirst('"both"', '"oracle"'),
            'step 0 has a `call`, but the scenario runs on the oracle alone',
          ),
          (
            'a host of a scenario the oracle runs alone',
            scenario(
              '[[scenario.step]]\nargs = ["info"]\n[scenario.step.host]\ngpu = true',
              sides: 'oracle',
            ),
            'step 0 has a `host`, but the scenario runs on the oracle alone',
          ),
          (
            'arguments of a scenario the plug-in runs alone',
            good().replaceFirst('"both"', '"plugin"'),
            'step 0 has `args`, but the scenario runs on the plug-in alone',
          ),
          (
            'a failure of the command line in a scenario the plug-in runs alone',
            good()
                .replaceFirst('"both"', '"plugin"')
                .replaceFirst('args = ["info"]', 'fails = true'),
            'step 0 says the command line fails, but the scenario does not run on it',
          ),
          (
            'tasks left under way in a scenario the oracle runs alone',
            good()
                .replaceFirst('"both"', '"oracle"')
                .replaceFirst(
                  'args = ["info"]',
                  'args = ["info"]\nunder_way = 1',
                )
                .replaceFirst(
                  '[[scenario.step.call]]\nkind = "request"\nmethod = "info"',
                  '',
                ),
            'step 0 leaves tasks under way, but the scenario runs on the oracle alone',
          ),
          (
            'an expectation of a step that is not there',
            good('[[scenario.expect]]\nstep = 1\npointer = ""\nlength = 1'),
            'an expectation reads step 1, but the scenario has 1 steps',
          ),
          (
            'an expectation that names nothing to hold',
            good('[[scenario.expect]]\nstep = 0\npointer = "/a"'),
            'the expectation of step 0: it needs exactly one of `equals`, `equals_figure`, '
                '`length`, `length_figure` and `contains`',
          ),
          (
            'an expectation that names two things to hold',
            good(
              '[[scenario.expect]]\nstep = 0\npointer = "/a"\nequals = 1\nlength = 1',
            ),
            'the expectation of step 0: it needs exactly one of `equals`, `equals_figure`, '
                '`length`, `length_figure` and `contains`',
          ),
          (
            'an expectation of a figure the pin has none of',
            good(
              '[[scenario.expect]]\nstep = 0\npointer = "/a"\nequals_figure = "effects"',
            ),
            'the expectation of step 0: no figure of the pin is named "effects"',
          ),
          (
            'an expectation of a text that any text holds',
            good(
              '[[scenario.expect]]\nstep = 0\npointer = "/a"\ncontains = ""',
            ),
            'the expectation of step 0: `contains` is empty, which every string holds',
          ),
          (
            'a comparison of the output of a step that is not there',
            good('[[scenario.same]]\nkind = "timings"\nstep = 4'),
            'a comparison reads step 4, but the scenario has 1 steps',
          ),
          (
            'a comparison of output only one side prints',
            good('[[scenario.same]]\nkind = "timings"\nstep = 0')
                .replaceFirst('"both"', '"plugin"')
                .replaceFirst('args = ["info"]', ''),
            "a comparison of the two sides' output needs a scenario that runs on both",
          ),
        ]) {
      test(what, () => expect(refusalOf(corpus), 'T1: $words'));
    }

    for (final String at in <String>['0', '-0.5', '1.5', 'nan', 'inf']) {
      test('a stop at $at of the frames, which is no place to stop at', () {
        expect(
          refusalOf(good('progress = { cancel_at = $at }')),
          matches(
            r'^T1: step 0 cancels at [^ ]+, which must be a fraction of the frames above 0 and up '
            r'to 1$',
          ),
        );
      });
    }

    for (final String path in <String>[
      '/etc/passwd',
      '../x.png',
      'a/../../x',
      '',
      '.',
    ]) {
      test('a path that leaves the scenario\'s folder: "$path"', () {
        final String words =
            'T1: "$path" must be a relative path that stays in the scenario\'s folder';
        for (final String body in <String>[
          'files = { script = "$path" }',
          '[[scenario.step.call]]\nkind = "frame"\nformat = "png"\nout = "$path"',
          '[[scenario.fixture]]\nfrom = "$path"\nto = "x"',
          '[[scenario.fixture]]\nfrom = "x"\nto = "$path"',
          '[[scenario.compare]]\nkind = "json"\nactual = "$path"\nreference = "x"',
          '[[scenario.compare]]\nkind = "json"\nactual = "x"\nreference = "$path"',
        ]) {
          expect(refusalOf(good(body)), words, reason: body);
        }
        expect(
          refusalOf(
            good().replaceFirst(
              '[[scenario.step.call]]',
              '[scenario.step.host]\nplugins = "$path"\n[[scenario.step.call]]',
            ),
          ),
          words,
        );
      });

      test('a folder rule of "$path", unless it is the folder itself', () {
        final String rule = good(
          '[[scenario.folder]]\npath = "$path"\nholds = ["a"]',
        );
        if (path == '.') {
          expect(Corpus.parse(rule).scenarios.single.folders, hasLength(1));
        } else {
          expect(
            refusalOf(rule),
            'T1: "$path" must be `.` or a relative path that stays in the scenario\'s folder',
          );
        }
      });
    }

    // The kinds of path a step names, each with [path] in it.
    Iterable<String> stepsNaming(String path) => <String>[
      good('files = { script = "$path" }'),
      good(
        '[[scenario.step.call]]\nkind = "frame"\nformat = "png"\nout = "$path"',
      ),
      good().replaceFirst(
        '[[scenario.step.call]]',
        '[scenario.step.host]\nplugins = "$path"\n[[scenario.step.call]]',
      ),
    ];

    for (final String path in <String>[
      '<container><container>/x',
      '.<container>/x',
      '<container>x/a',
      'in/<container>/x',
      '<container>/<container>/x',
    ]) {
      test('a path of a step that says where the folder is elsewhere than as '
          'its whole first part: "$path"', () {
        for (final String corpus in stepsNaming(path)) {
          expect(
            refusalOf(corpus),
            'T1: "$path" may say `<container>` only as its whole first part',
            reason: corpus,
          );
        }
      });
    }

    test('no path of a step that starts at the folder it says', () {
      for (final String path in <String>[
        '<container>',
        '<container>/x',
        'in/x',
      ]) {
        for (final String corpus in stepsNaming(path)) {
          expect(Corpus.parse(corpus).scenarios, hasLength(1), reason: corpus);
        }
      }
    });

    test('everything wrong at once, each named', () {
      expect(
        refusalOf(
          scenario('', id: 'T1') + scenario('[[scenario.step]]', id: 'T2'),
        ),
        'T1: no step\nT2: step 0 has no `call` for the plug-in',
      );
    });

    for (final String number in <String>['nan', 'inf', '-inf']) {
      test('a parameter of $number, which JSON has no number for', () {
        expect(
          refusalOf(
            scenario(
              '[[scenario.step]]\n[[scenario.step.call]]\nkind = "request"\nmethod = "run"\n'
              'params = { at = $number }',
            ),
          ),
          startsWith(
            'the corpus/scenario[0] (T1)/step[0]/call[0]/params/at holds a TOML value JSON has '
            'none for: ',
          ),
        );
      });
    }

    test('text that is no TOML, and a value JSON has none for', () {
      expect(refusalOf('[[scenario'), startsWith('the corpus is no TOML: '));
      expect(
        refusalOf(
          scenario(
            '[[scenario.step]]\n[[scenario.step.call]]\nkind = "request"\nmethod = "run"\n'
            'params = { at = 1979-05-27T07:32:00Z }',
          ),
        ),
        startsWith(
          'the corpus/scenario[0] (T1)/step[0]/call[0]/params/at holds a TOML value JSON has none for: ',
        ),
      );
    });
  });

  group('what a request takes from the answer of the request before it', () {
    /// A step of [calls], each an inline table of a call, in order.
    String step(List<String> calls) => scenario(
      <String>[
        '[[scenario.step]]',
        for (final String call in calls) '[[scenario.step.call]]\n$call',
      ].join('\n'),
    );
    const String info = 'kind = "request"\nmethod = "info"';

    test(
      'is read: each parameter, by its name, and the pointer of its value',
      () {
        final Call taking = Corpus.parse(
          step(<String>[
            info,
            'kind = "request"\nmethod = "template.setMedia"\n'
                'params = { control = "Photo" }\n'
                'from_answer = { comp = "/comp", layer = "/instance" }',
          ]),
        ).scenarios.single.steps.single.calls.last;
        expect(
          taking,
          isA<RequestCall>()
              .having(
                (RequestCall c) => c.fromAnswer,
                'fromAnswer',
                <String, String>{'comp': '/comp', 'layer': '/instance'},
              )
              .having((RequestCall c) => c.params, 'params', <String, Object?>{
                'control': 'Photo',
              }),
        );
        expect(
          (Corpus.parse(step(<String>[info]))
                      .scenarios
                      .single
                      .steps
                      .single
                      .calls
                      .single
                  as RequestCall)
              .fromAnswer,
          isEmpty,
        );
      },
    );

    test('a pointer that is no text is refused where it stands', () {
      expect(
        refusalOf(step(<String>[info, '$info\nfrom_answer = { at = 1 }'])),
        'the corpus/scenario[0] (T1)/step[0]/call[1]/from_answer/at is not text',
      );
    });

    // Each refusal is the parent's, word for word, after the scenario, the step and the call it
    // stands at.
    for (final (String what, List<String> calls, String words)
        in <(String, List<String>, String)>[
          (
            'a call that takes from an answer first in its step',
            <String>[
              'kind = "request"\nmethod = "exec"\nfrom_answer = { at = "" }',
            ],
            'call 0: `exec`: a call takes from an answer only straight after a request',
          ),
          (
            'a call that takes from an answer after a frame, which printed its size',
            <String>[
              'kind = "frame"\nformat = "png"\nout = "a.png"',
              'kind = "request"\nmethod = "exec"\nfrom_answer = { at = "" }',
            ],
            'call 1: `exec`: a call takes from an answer only straight after a request',
          ),
          (
            'a call that takes from an answer after a line of MCP',
            <String>[
              'kind = "mcp"',
              'kind = "request"\nmethod = "info"\nfrom_answer = { at = "/result" }',
            ],
            'call 1: `info`: a call takes from an answer only straight after a request',
          ),
          (
            'a call first in its step, before a name outside ASCII is looked at',
            <String>[
              'kind = "request"\nmethod = "exec"\nparams = { "\\u00E9" = 1 }\n'
                  'from_answer = { at = "x" }',
            ],
            'call 0: `exec`: a call takes from an answer only straight after a request',
          ),
          (
            'a name of params outside ASCII, in a call that takes nothing from an answer',
            <String>[
              'kind = "request"\nmethod = "exec"\n'
                  'params = { K = {}, "\\u212A" = { "\\u00E9" = 1 } }',
            ],
            'call 0: `exec`: the parameter name "K" is not ASCII',
          ),
          (
            'a name a file gives outside ASCII',
            <String>[
              'kind = "request"\nmethod = "replay"\nfiles = { "\\u00E9" = "a.jsonl" }',
            ],
            'call 0: `replay`: the parameter name "é" is not ASCII',
          ),
          (
            "a name of a frame's parameters outside ASCII",
            <String>[
              'kind = "frame"\nformat = "png"\nout = "a.png"\n'
                  'params = { "\\u00E9" = 1 }',
            ],
            'call 0: `frame`: the parameter name "é" is not ASCII',
          ),
          (
            'the first name outside ASCII by its scalars: U+E000, which UTF-16 writes after U+10000',
            <String>[
              info,
              'kind = "request"\nmethod = "exec"\n'
                  'from_answer = { "\\uE000" = "/bmp", "\\U00010000" = "/astral" }',
            ],
            'call 1: `exec`: the parameter name "" is not ASCII',
          ),
          (
            'names outside ASCII are taken in the order of their scalars: U+00C0 before the '
                'Kelvin sign, which canonical order reads as K',
            <String>[
              info,
              'kind = "request"\nmethod = "exec"\n'
                  'from_answer = { "\u212A" = "/kelvin", "\u00C0" = "/a" }',
            ],
            'call 1: `exec`: the parameter name "\u00C0" is not ASCII',
          ),
          (
            'a written name and a taken one, the decomposed first in scalar order',
            <String>[
              info,
              'kind = "request"\nmethod = "exec"\nparams = { "\\u00E9" = 0 }\n'
                  'from_answer = { "e\\u0301" = "" }',
            ],
            'call 1: `exec`: the parameter name "é" is not ASCII',
          ),
          (
            'a name outside ASCII before a malformed pointer',
            <String>[
              info,
              'kind = "request"\nmethod = "exec"\n'
                  'from_answer = { "\\u00E9" = "/ok", a = "x" }',
            ],
            'call 1: `exec`: the parameter name "é" is not ASCII',
          ),
          (
            'a pointer that neither is empty nor starts with a slash',
            <String>[
              info,
              'kind = "request"\nmethod = "exec"\nfrom_answer = { at = "a/b" }',
            ],
            'call 1: `exec`: the parameter "at": "a/b" is no RFC 6901 pointer: it neither is '
                'empty nor starts with a slash',
          ),
          (
            'a pointer with a ~ that neither 0 nor 1 follows',
            <String>[
              info,
              'kind = "request"\nmethod = "exec"\nfrom_answer = { at = "/a~2" }',
            ],
            'call 1: `exec`: the parameter "at": "/a~2" is no RFC 6901 pointer: a ~ in it is '
                'followed by neither 0 nor 1',
          ),
          (
            'a pointer that a ~ ends',
            <String>[
              info,
              'kind = "request"\nmethod = "exec"\nfrom_answer = { at = "/a~" }',
            ],
            'call 1: `exec`: the parameter "at": "/a~" is no RFC 6901 pointer: a ~ in it is '
                'followed by neither 0 nor 1',
          ),
          (
            'the first malformed pointer in the order of the names',
            <String>[
              info,
              'kind = "request"\nmethod = "exec"\n'
                  'from_answer = { b = "/~", a = "x", c = "/ok" }',
            ],
            'call 1: `exec`: the parameter "a": "x" is no RFC 6901 pointer: it neither is '
                'empty nor starts with a slash',
          ),
        ]) {
      test('refuses $what', () {
        expect(refusalOf(step(calls)), 'T1: step 0, $words');
      });
    }

    test('takes what an answer names by pointers RFC 6901 allows, and a value outside ASCII '
        'as data', () {
      expect(
        Corpus.parse(
          step(<String>[
            info,
            'kind = "request"\nmethod = "template.open"\n'
                'params = { template = "card.ectemplate", values = { "Caf\\u00E9" = "x" }, '
                'name = "\\u00E9" }\n'
                'from_answer = { whole = "", empty = "/", key = "/k~1l/m~0n/~01/0" }',
          ]),
        ).scenarios.single.steps.single.calls,
        hasLength(2),
      );
    });

    // Every pointer a comparison names is held to RFC 6901, as the desktop's runner holds it
    // (`corpus.rs`, `Same::pointers`): what it leaves out, where it looks for entries and what it
    // leaves out of each, and where it finds a document a string holds and what it leaves out of it.
    for (final (String rule, String named) in <(String, String)>[
      ('omit = ["/engine", "engine"]', '"engine"'),
      (
        'entries = [{ pointer = "list", key = "id", prefix = "x", omit = [] }]',
        '"list"',
      ),
      (
        'entries = [{ pointer = "", key = "id", prefix = "x", omit = ["on"] }]',
        '"on"',
      ),
      ('within = [{ pointer = "text", omit = [] }]', '"text"'),
      ('within = [{ pointer = "/text", omit = ["why"] }]', '"why"'),
    ]) {
      test('refuses the malformed pointer $named of a comparison: $rule', () {
        expect(
          refusalOf(
            scenario(
              '[[scenario.step]]\nargs = ["info"]\n[[scenario.step.call]]\n$info\n'
              '[[scenario.same]]\nkind = "output"\nstep = 0\n$rule',
              sides: 'both',
            ),
          ),
          'T1: the comparison of step 0: $named is no RFC 6901 pointer: it neither is empty '
          'nor starts with a slash',
        );
      });
    }

    test('names every malformed pointer of a comparison, in the order the rule names them', () {
      expect(
        refusalOf(
          scenario(
            '[[scenario.step]]\nargs = ["info"]\n[[scenario.step.call]]\n$info\n'
            '[[scenario.same]]\nkind = "output"\nstep = 0\nomit = ["a"]\n'
            'entries = [{ pointer = "b", key = "id", prefix = "x", omit = ["c"] }]\n'
            'within = [{ pointer = "d", omit = ["/ok", "e"] }]',
            sides: 'both',
          ),
        ),
        <String>[
          for (final String named in <String>['a', 'b', 'c', 'd', 'e'])
            'T1: the comparison of step 0: "$named" is no RFC 6901 pointer: it neither is empty '
                'nor starts with a slash',
        ].join('\n'),
      );
      expect(
        Corpus.parse(
          scenario(
            '[[scenario.step]]\nargs = ["info"]\n[[scenario.step.call]]\n$info\n'
            '[[scenario.same]]\nkind = "output"\nstep = 0\nomit = ["/a"]\n'
            'entries = [{ pointer = "", key = "id", prefix = "x", omit = ["/c~1d"] }]\n'
            'within = [{ pointer = "/d", omit = ["/e~0"] }]',
            sides: 'both',
          ),
        ).scenarios.single.sames.single.pointers,
        <String>['/a', '', '/c~1d', '/d', '/e~0'],
      );
    });

    test('refuses a malformed pointer of an expectation and of what a comparison leaves out', () {
      expect(
        refusalOf(
          scenario(
            '[[scenario.step]]\n[[scenario.step.call]]\n$info\n'
            '[[scenario.expect]]\nstep = 0\npointer = "version"\nequals = 1\n'
            '[[scenario.same]]\nkind = "output"\nstep = 0\nomit = ["/ok", "/a~"]',
            sides: 'both',
          ).replaceFirst(
            '[[scenario.step]]',
            '[[scenario.step]]\nargs = ["info"]',
          ),
        ),
        'T1: the expectation of step 0: "version" is no RFC 6901 pointer: it neither is empty '
        'nor starts with a slash\n'
        'T1: the comparison of step 0: "/a~" is no RFC 6901 pointer: a ~ in it is followed by '
        'neither 0 nor 1',
      );
    });
  });

  test(
    'the scenarios the plug-in runs are counted from the document itself',
    () {
      expect(
        pluginScenarioIds(
          <String>[
            scenario('', id: 'T1', sides: 'oracle'),
            scenario('', id: 'T2'),
            scenario('', id: 'T3', sides: 'both'),
            '[[scenario]]\nid = "T4"\n',
          ].join(),
        ),
        <String>['T2', 'T3', 'T4'],
      );
      expect(pluginScenarioIds(''), isEmpty);
    },
  );

  group('the parent\'s own corpus, at the pin', () {
    late PinnedCorpus held;
    late Corpus corpus;
    setUp(() {
      held = PinnedCorpus.read(
        pin: Parent.read(workspaceRoot),
        environment: Platform.environment,
      );
      corpus = Corpus.parse(
        utf8.decode(held.corpus),
        figures: jsonDecode(utf8.decode(held.figures)) as Map<String, Object?>,
      );
    });

    test(
      'is run or left out, scenario by scenario, with nothing lost and nothing '
      'named that the corpus does not hold',
      () {
        final Plan plan = Plan.of(corpus);
        final List<String> ids = pluginScenarioIds(utf8.decode(held.corpus));
        expect(ids, isNotEmpty);
        expect(plan.scenarios.map((Scenario s) => s.id), ids);
        expect(
          plan.leftOut.keys.map((Scenario s) => s.id),
          unorderedEquals(scenariosLeftOut.keys),
        );
        expect(plan.run.map((Scenario s) => s.id), <String>[
          for (final String id in ids)
            if (!scenariosLeftOut.containsKey(id)) id,
        ]);
      },
      skip: runWithoutParent(),
    );

    test('holds every fixture it names among the files put beside it', () {
      for (final Scenario scenario in corpus.scenarios) {
        for (final Fixture fixture in scenario.fixtures) {
          expect(
            <String>[
              for (final String name in held.fixtures.keys)
                '$fixturesFolder/$name',
            ],
            contains(fixture.from),
            reason: '${scenario.id} starts with it',
          );
        }
      }
    }, skip: runWithoutParent());
  });
}
