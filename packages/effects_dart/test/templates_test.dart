// Templates over a stand-in engine that answers the way the engine's `template.open` and its
// commands do: what each call sends, what it answers, and the words of each refusal. The engine's
// own answers are held by the integration test of the example, which opens the parent's template.

import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/document_harness.dart';
import 'support/engine_life.dart';
import 'support/expectations.dart';
import 'support/recording_transport.dart';

/// What `template.open` answers: the wrapper composition, the identity the engine gave the
/// instance, and the warnings of a font the device lacks.
const Map<String, Object?> openAnswer = <String, Object?>{
  'comp': 3,
  'instance': 7,
  'warnings': <Object?>[
    <String, Object?>{'font': 'Zippy'},
  ],
};

/// What `template.setMedia` answers: the item the import made, as `essential.set` answers it.
const Map<String, Object?> setMediaAnswer = <String, Object?>{'item': 163.0};

/// What `essential.instance` answers: three controls, one of each kind.
const Map<String, Object?> instanceAnswer = <String, Object?>{
  'comp': 3,
  'controls': <Object?>[
    <String, Object?>{
      'control': 160,
      'kind': 'property',
      'name': 'Headline',
      'overridden': true,
      'path': 'essential/eg160',
      'type': 'text',
      'uid': 215,
      'value': 'Sam',
    },
    <String, Object?>{
      'control': 162,
      'kind': 'property',
      'name': 'Accent Color',
      'overridden': false,
      'path': 'essential/eg162',
      'type': 'color',
      'uid': 217,
      'value': <Object?>[1.0, 0.5, 0.25, 1.0],
    },
    <String, Object?>{
      'control': 188,
      'kind': 'media',
      'name': 'Photo',
      'overridden': false,
      'path': 'essential/eg188',
      'type': 'media',
      'uid': 219,
      'value': 163.0,
    },
  ],
};

/// The path of the template and of the picture a test names.
const String templatePath = '/container/Birthday Card.ectemplate';
const String photoPath = '/container/photo.png';

/// A transport that answers like the engine: each command by its id, from [commands], and the
/// engine's own methods from [methods]. A call it has no answer for is a failure of the test.
RecordingTransport standIn({
  Map<String, Object?> methods = const <String, Object?>{
    'template.open': openAnswer,
    'template.setMedia': setMediaAnswer,
  },
  Map<String, Object?> commands = const <String, Object?>{},
}) {
  final Map<String, Object?> byCommand = <String, Object?>{
    'essential.set': 'ok',
    'essential.instance': instanceAnswer,
    ...commands,
  };
  return RecordingTransport(
    answerRequest: (String method, Map<String, Object?> params) {
      if (method == 'exec') {
        final String command = params['command']! as String;
        return byCommand.containsKey(command)
            ? byCommand[command]
            : throw TestFailure('no answer for the command $command');
      }
      return methods.containsKey(method)
          ? methods[method]
          : throw TestFailure('no answer for the method $method');
    },
  );
}

/// The `exec` requests of [transport], each as the map `exec` carries: its `command` and its
/// `params`, in order.
List<Map<String, Object?>> commandsSent(RecordingTransport transport) =>
    <Map<String, Object?>>[
      for (final Sent request in transport.requests)
        if (request.method == 'exec')
          jsonDecode(request.json) as Map<String, Object?>,
    ];

/// The ids of the commands [transport] was sent, in order.
List<Object?> commandIds(RecordingTransport transport) => <Object?>[
  for (final Map<String, Object?> sent in commandsSent(transport))
    sent['command'],
];

/// Matches the `exec` request of [command] with exactly [params], whatever order its keys are in.
Matcher step(String command, Map<String, Object?> params) =>
    equals(<String, Object?>{'command': command, 'params': params});

/// Matches the `exec` requests of exactly these steps, in order.
Matcher steps(List<Matcher> expected) => orderedEquals(expected);

Future<TemplateInstance> opened(RecordingTransport transport) =>
    EffectsEngine(transport).templates.open(templatePath);

void main() {
  group('open', () {
    test('sends the template alone, and no values when there are none, and '
        'asks nothing else: the instance is the identity the engine '
        'answered', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      expect(transport.requests.map((Sent request) => request.method), <String>[
        'template.open',
      ], reason: 'no command is sent to find the instance');
      expect(jsonDecode(transport.requests.first.json), <String, Object?>{
        'template': templatePath,
      });
      expect(card.comp, const ItemReference.number(3));
      expect(card.instance, 7);
      expect(card.warnings, openAnswer['warnings']);
    });

    test('sends the values it is given', () async {
      final RecordingTransport transport = standIn();
      await EffectsEngine(transport).templates.open(
        templatePath,
        values: <String, Object?>{'Name': 'Sam', 'Opacity': 40},
      );
      expect(jsonDecode(transport.requests.first.json), <String, Object?>{
        'template': templatePath,
        'values': <String, Object?>{'Name': 'Sam', 'Opacity': 40},
      });
    });

    test('reads the composition and the identity as numbers, whether the '
        'engine wrote them `3` or `3.0`', () async {
      final RecordingTransport transport = standIn(
        methods: <String, Object?>{
          'template.open': <String, Object?>{'comp': 3.0, 'instance': 7.0},
        },
      );
      final TemplateInstance card = await opened(transport);
      await card.set('Name', 'Sam');
      expect(card.comp, const ItemReference.number(3));
      expect(card.instance, 7);
      expect(card.warnings, isEmpty);
      expect(
        commandsSent(transport).last,
        step('essential.set', <String, Object?>{
          'instance': 7,
          'control': 'Name',
          'value': 'Sam',
        }),
      );
    });

    test('opens a template the engine gave no identity, every use of which is '
        'refused as a control the instance lacks, with nothing sent, and '
        'whose controls are none', () async {
      final RecordingTransport transport = standIn(
        methods: <String, Object?>{
          'template.open': <String, Object?>{'comp': 3, 'instance': null},
        },
      );
      final TemplateInstance card = await opened(transport);
      expect(card.instance, isNull);
      Matcher lacks(String control) => isA<NotFoundException>()
          .having(
            (NotFoundException e) => e.detail,
            'detail',
            'essential.set: no control named `$control` (controls: )',
          )
          .having(
            (NotFoundException e) => e.message,
            'message',
            'essential.set: no control named `$control` (controls: )',
          );
      await expectLater(card.set('Name', 'Sam'), throwsA(lacks('Name')));
      await expectLater(
        card.setMedia('Photo', photoPath),
        throwsA(lacks('Photo')),
      );
      expect(await card.controls(), isEmpty);
      expect(transport.requests.map((Sent request) => request.method), <String>[
        'template.open',
      ]);
    });

    for (final (String why, Object? reply, String words)
        in <(String, Object?, String)>[
          (
            'an answer that is no object',
            <Object?>[1],
            '`template.open`: the engine replied with a list where an object was '
                'expected',
          ),
          (
            'an answer that names no composition',
            <String, Object?>{'instance': 7},
            '`template.open`: the engine replied with nothing for `comp` where a '
                'whole number was expected',
          ),
          (
            'a composition that is no whole number',
            <String, Object?>{'comp': 3.5, 'instance': 7},
            '`template.open`: the engine replied with a number for `comp` where a '
                'whole number was expected',
          ),
          (
            'an answer that names no instance',
            <String, Object?>{'comp': 3},
            '`template.open`: the engine replied with nothing for `instance` where a '
                'whole number was expected',
          ),
          (
            'an instance that is no whole number',
            <String, Object?>{'comp': 3, 'instance': 'seven'},
            '`template.open`: the engine replied with text for `instance` where a '
                'whole number was expected',
          ),
          (
            'warnings that are no list',
            <String, Object?>{'comp': 3, 'instance': 7, 'warnings': 'Zippy'},
            '`template.open`: the engine replied with text for `warnings` where a '
                'list was expected',
          ),
        ]) {
      test('refuses $why in its own words', () async {
        final RecordingTransport transport = standIn(
          methods: <String, Object?>{'template.open': reply},
        );
        await expectLater(opened(transport), throwsA(internalError(words)));
      });
    }

    test('refuses a value that is not JSON by where it sits, and sends '
        'nothing', () async {
      final RecordingTransport transport = standIn();
      await expectLater(
        EffectsEngine(transport).templates
            .open(templatePath, values: <String, Object?>{'Name': Object()}),
        throwsA(
          isA<InvalidParamsException>().having(
            (InvalidParamsException e) => e.message,
            'message',
            contains('params.values.Name'),
          ),
        ),
      );
      expect(transport.requests, isEmpty);
    });

    for (final CraftException failure in <CraftException>[
      const NotFoundException(
        'no control named `Nope` (controls: Name, Photo)',
        message: 'not found',
      ),
      const IoException('outside the folders', message: 'io'),
      const InvalidParamsException('`values` must be an object', message: 'x'),
      const CommandFailedException(
        'essential.importTemplate',
        'd',
        message: 'failed',
      ),
    ]) {
      test('lets the engine\'s refusal reach the caller as it is: '
          '${failure.runtimeType}', () async {
        final RecordingTransport transport = RecordingTransport(
          failure: failure,
        );
        await expectLater(opened(transport), throwsA(same(failure)));
        expect(
          transport.requests.map((Sent request) => request.method),
          <String>['template.open'],
          reason: 'nothing is asked of an instance that was not made',
        );
      });
    }
  });

  group('set', () {
    test('sets the control on the instance, named by its identity alone, as '
        'one essential.set', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      expect(await card.set('Name', 'Sam'), 'ok');
      await card.set('Opacity', 40);
      await card.set('Accent Color', const HexColor('#ff8800'));
      expect(
        commandsSent(transport),
        steps(<Matcher>[
          step('essential.set', <String, Object?>{
            'instance': 7,
            'control': 'Name',
            'value': 'Sam',
          }),
          step('essential.set', <String, Object?>{
            'instance': 7,
            'control': 'Opacity',
            'value': 40,
          }),
          step('essential.set', <String, Object?>{
            'instance': 7,
            'control': 'Accent Color',
            'value': '#ff8800',
          }),
        ]),
      );
    });

    test('names the instance the open answered, and asks the engine nothing '
        'else', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      await card.set('Name', 'Sam');
      await card.set('Name', 'Wilma');
      expect(commandIds(transport), <String>['essential.set', 'essential.set']);
    });

    test('leaves a null value out, and sends one that is `jsonNull`', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      await card.set('Name', null);
      await card.set('Name', jsonNull);
      expect(
        <Object?>[
          for (final Map<String, Object?> sent in commandsSent(transport))
            sent['params'],
        ],
        <Object?>[
          <String, Object?>{'instance': 7, 'control': 'Name'},
          <String, Object?>{'instance': 7, 'control': 'Name', 'value': null},
        ],
      );
    });

    test('lets the engine\'s refusal of a control it has not reach the caller '
        'as it is', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      const NotFoundException refusal = NotFoundException(
        'no control named `Nope` (controls: Name, Photo)',
        message: 'not found',
      );
      transport.failure = refusal;
      await expectLater(card.set('Nope', 'x'), throwsA(same(refusal)));
    });
  });

  group('setMedia', () {
    test('sends the one template.setMedia, naming the instance, the control '
        'and the file, and answers what the engine answered', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      expect(await card.setMedia('Photo', photoPath), setMediaAnswer);
      expect(transport.requests.map((Sent request) => request.method), <String>[
        'template.open',
        'template.setMedia',
      ], reason: 'the engine imports the file itself: no import is sent');
      expect(jsonDecode(transport.requests.last.json), <String, Object?>{
        'instance': 7,
        'control': 'Photo',
        'path': photoPath,
      });
    });

    for (final CraftException refusal in <CraftException>[
      const CommandFailedException(
        'template.setMedia',
        'the engine\'s own words for a file that did not import',
        message: 'the engine\'s own words for a file that did not import',
      ),
      const NotFoundException(
        'no control named `Nope` (controls: Name, Photo)',
        message: 'not found',
      ),
      const IoException('outside the folders', message: 'io'),
    ]) {
      test('lets the engine\'s refusal reach the caller as it is, and tries '
          'nothing else: ${refusal.runtimeType}', () async {
        final RecordingTransport transport = standIn();
        final TemplateInstance card = await opened(transport);
        transport.failure = refusal;
        await expectLater(
          card.setMedia('Photo', photoPath),
          throwsA(same(refusal)),
        );
        expect(
          transport.requests.map((Sent request) => request.method),
          <String>['template.open', 'template.setMedia'],
        );
      });
    }
  });

  group('controls', () {
    test('lists each control with its value, a number as the engine wrote '
        'it', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      final List<TemplateControl> controls = await card.controls();
      expect(
        commandsSent(transport).last,
        step('essential.instance', <String, Object?>{'instance': 7}),
      );
      expect(controls.map((TemplateControl c) => c.name), <String>[
        'Headline',
        'Accent Color',
        'Photo',
      ]);
      expect(controls.map((TemplateControl c) => c.kind), <String>[
        'property',
        'property',
        'media',
      ]);
      expect(controls.map((TemplateControl c) => c.type), <String>[
        'text',
        'color',
        'media',
      ]);
      expect(controls.map((TemplateControl c) => c.overridden), <bool>[
        true,
        false,
        false,
      ]);
      expect(controls.map((TemplateControl c) => c.path), <String>[
        'essential/eg160',
        'essential/eg162',
        'essential/eg188',
      ]);
      expect(controls[0].value, 'Sam');
      expect(controls[1].value, <Object?>[1.0, 0.5, 0.25, 1.0]);
      expect(controls[2].value, isA<num>());
      expect(controls[2].value, 163);
    });

    test('lists a group and a comment, which hold no value, type or path, as '
        'the engine answers them', () async {
      final RecordingTransport transport = standIn(
        commands: <String, Object?>{
          'essential.instance': <String, Object?>{
            'controls': <Object?>[
              for (final String kind in <String>['group', 'comment'])
                <String, Object?>{
                  'control': 1,
                  'kind': kind,
                  'name': 'A $kind',
                  'overridden': false,
                  'path': null,
                  'type': null,
                  'uid': null,
                  'value': null,
                },
            ],
          },
        },
      );
      final TemplateInstance card = await opened(transport);
      final List<TemplateControl> controls = await card.controls();
      expect(controls.map((TemplateControl c) => c.kind), <String>[
        'group',
        'comment',
      ]);
      for (final TemplateControl control in controls) {
        expect(control.type, isNull);
        expect(control.path, isNull);
        expect(control.value, isNull);
      }
    });

    test('holds a value that cannot change under it, and compares by what '
        'it holds', () async {
      // The engine's reply is decoded JSON, whose lists can be changed.
      final RecordingTransport transport = standIn(
        commands: <String, Object?>{
          'essential.instance': jsonDecode(jsonEncode(instanceAnswer)),
        },
      );
      final TemplateInstance card = await opened(transport);
      final List<TemplateControl> first = await card.controls();
      final List<TemplateControl> second = await card.controls();
      expect(first, second);
      expect(
        () => (first[1].value! as List<Object?>).add(1),
        throwsUnsupportedError,
      );
      expect(first[0], isNot(second[1]));
    });

    for (final (String why, Object? reply, String words)
        in <(String, Object?, String)>[
          (
            'no controls',
            <String, Object?>{},
            '`essential.instance`: the engine replied with nothing for `controls` '
                'where a list was expected',
          ),
          (
            'a control without a name',
            <String, Object?>{
              'controls': <Object?>[<String, Object?>{}],
            },
            '`essential.instance`: the engine replied with nothing for '
                '`controls[0].name` where text was expected',
          ),
          (
            'a control whose overridden is no bool',
            <String, Object?>{
              'controls': <Object?>[
                <String, Object?>{
                  'name': 'a',
                  'kind': 'property',
                  'type': 'text',
                  'path': 'essential/eg1',
                  'overridden': 1,
                },
              ],
            },
            '`essential.instance`: the engine replied with a number for '
                '`controls[0].overridden` where a bool was expected',
          ),
        ]) {
      test('refuses $why in its own words', () async {
        final RecordingTransport transport = standIn(
          commands: <String, Object?>{'essential.instance': reply},
        );
        final TemplateInstance card = await opened(transport);
        await expectLater(card.controls(), throwsA(internalError(words)));
      });
    }
  });

  group('render', () {
    test('starts the engine\'s template.render as a job, with the template, '
        'the values it is given and the request under `output`, and no '
        'values when there are none', () async {
      final RecordingTransport transport = standIn();
      final EngineJob job = await EffectsEngine(transport).templates.render(
        templatePath,
        output: <String, Object?>{'output': '/container/out/card.mp4'},
      );
      final StandInJob started = transport.life.jobs.single;
      expect(job, same(started));
      expect(job.method, 'template.render');
      expect(started.params, <String, Object?>{
        'template': templatePath,
        'output': <String, Object?>{'output': '/container/out/card.mp4'},
      });
      await EffectsEngine(transport).templates.render(
        templatePath,
        values: <String, Object?>{'Name': 'Sam'},
        output: <String, Object?>{'output': '/container/out/card.mp4'},
      );
      expect(transport.life.jobs.last.params, <String, Object?>{
        'template': templatePath,
        'values': <String, Object?>{'Name': 'Sam'},
        'output': <String, Object?>{'output': '/container/out/card.mp4'},
      });
      expect(
        transport.requests,
        isEmpty,
        reason: 'a render is a job, and no request of the method table',
      );
    });

    test('reports progress, ends with the engine\'s answer and can be '
        'cancelled, which fails its result', () async {
      final RecordingTransport transport = standIn();
      final EngineJob job = await EffectsEngine(transport).templates.render(
        templatePath,
        output: <String, Object?>{'output': '/container/out/card.mp4'},
      );
      final StandInJob started = transport.life.jobs.single;
      final List<Progress> heard = <Progress>[];
      job.progress.listen(heard.add);
      started.report(3, 30);
      started.report(12, 30);
      expect(heard, const <Progress>[
        Progress(done: 3, total: 30),
        Progress(done: 12, total: 30),
      ]);
      await job.cancel();
      expect(started.cancels, 1);
      await expectLater(job.result, throwsA(isA<CancelledException>()));

      final EngineJob second = await EffectsEngine(transport).templates.render(
        templatePath,
        output: <String, Object?>{'output': '/container/out/second.mp4'},
      );
      const Map<String, Object?> answer = <String, Object?>{
        'warnings': <Object?>[],
      };
      transport.life.jobs.last.finish(answer);
      expect(await second.result, answer);
    });

    test('refuses a value that is not JSON by where it sits, before anything '
        'is started', () async {
      final RecordingTransport transport = standIn();
      for (final (String where, Future<EngineJob> Function() start)
          in <(String, Future<EngineJob> Function())>[
            (
              'params.output.format',
              () => EffectsEngine(transport).templates.render(
                templatePath,
                output: <String, Object?>{'format': Object()},
              ),
            ),
            (
              'params.values.Name',
              () => EffectsEngine(transport).templates.render(
                templatePath,
                values: <String, Object?>{'Name': Object()},
                output: <String, Object?>{},
              ),
            ),
          ]) {
        await expectLater(
          start(),
          throwsA(
            isA<InvalidParamsException>().having(
              (InvalidParamsException e) => e.message,
              'message',
              contains(where),
            ),
          ),
        );
      }
      expect(transport.life.jobs, isEmpty);
    });

    for (final CraftException failure in <CraftException>[
      const InvalidParamsException(
        '`template.render`: `output` cannot name `comp`, `queue`: a template '
        'renders a new instance',
        message: 'invalid',
      ),
      const IoException('outside the folders', message: 'io'),
    ]) {
      test('fails the result of the job with the engine\'s refusal as it is: '
          '${failure.runtimeType}', () async {
        final RecordingTransport transport = RecordingTransport(
          failure: failure,
        );
        final EngineJob job = await EffectsEngine(transport).templates
            .render(templatePath, output: <String, Object?>{});
        await expectLater(job.result, throwsA(same(failure)));
      });
    }
  });

  group('through a document', () {
    late Harness h;

    setUp(() async {
      h = Harness();
      h.transport.answerRequest = standIn().answerRequest;
      await settle();
    });

    test('an open is followed by a round, as every call that can change the '
        'document is, and so is each control set', () async {
      final int start = h.transport.lines.length;
      await h.document.engine.request('template.open', <String, Object?>{
        'template': templatePath,
      });
      await settle();
      expect(
        h.transport.lines.length,
        start + 1,
        reason: 'the open is no read: the document may have changed',
      );
      final TemplateInstance card = await h.document.engine.templates.open(
        templatePath,
      );
      await settle();
      final int afterOpen = h.transport.lines.length;
      await card.set('Name', 'Sam');
      await settle();
      expect(h.transport.lines.length, afterOpen + 1);
    });

    test('a render is an export of the document\'s jobs slice, from its '
        'start through its progress to its end', () async {
      final Calls told = Calls(h.document.jobs);
      await settle();
      expect(h.document.jobs.value!.exports, isEmpty);
      final EngineJob job = await h.document.engine.templates.render(
        templatePath,
        output: <String, Object?>{'output': '/container/out/card.mp4'},
      );
      await settle();
      expect(job.method, 'template.render');
      expect(h.document.jobs.value!.exports, <ExportState>[
        ExportState(id: job.id, phase: ExportPhase.running),
      ]);
      h.transport.life.jobs.single.report(12, 30);
      expect(
        h.document.jobs.value!.exports.single.progress,
        const Progress(done: 12, total: 30),
      );
      h.transport.life.jobs.single.finish(<String, Object?>{});
      await settle();
      expect(
        h.document.jobs.value!.exports.single.phase,
        ExportPhase.succeeded,
      );
      expect(told.count, greaterThan(0));
    });
  });

  group('the generic doors of the engine', () {
    test('request sends the method with its parameters, and answers the reply '
        'as it came', () async {
      final RecordingTransport transport = standIn();
      final Object? reply = await EffectsEngine(
        transport,
      ).request('template.open', <String, Object?>{'template': templatePath});
      expect(reply, openAnswer);
      expectSent(transport, (
        'template.open',
        <String, Object?>{'template': templatePath},
      ));
      await EffectsEngine(transport).request('template.open');
      expect(transport.requests.last.json, '{}');
    });

    test('request refuses a value that is not JSON by where it sits, before '
        'anything is sent', () async {
      final RecordingTransport transport = standIn();
      await expectLater(
        EffectsEngine(transport).request('m', <String, Object?>{'a': Object()}),
        throwsA(
          isA<InvalidParamsException>().having(
            (InvalidParamsException e) => e.message,
            'message',
            contains('params.a'),
          ),
        ),
      );
      expect(transport.requests, isEmpty);
    });

    test('job starts the method as a job with its parameters', () async {
      final RecordingTransport transport = standIn();
      final EngineJob job = await EffectsEngine(transport)
          .job('a.method', <String, Object?>{'a': 1});
      expect(job.method, 'a.method');
      expect(transport.life.jobs.single.params, <String, Object?>{'a': 1});
    });

    test('every call that starts a job starts it held by a task of the system '
        'where it is told so, and not held otherwise', () async {
      final RecordingTransport transport = standIn();
      final EffectsEngine engine = EffectsEngine(transport);
      for (final bool held in <bool>[true, false]) {
        await engine.job('m', <String, Object?>{}, systemHeld: held);
        await engine.export(output: '/a.mp4', systemHeld: held);
        await engine.templates.render(
          templatePath,
          output: <String, Object?>{'output': '/b.mp4'},
          systemHeld: held,
        );
      }
      await engine.job('m', <String, Object?>{});
      await engine.export(output: '/a.mp4');
      await engine.templates.render(
        templatePath,
        output: <String, Object?>{'output': '/b.mp4'},
      );
      expect(
        <bool>[
          for (final StandInJob job in transport.life.jobs) job.startedHeld,
        ],
        <bool>[...List<bool>.filled(3, true), ...List<bool>.filled(6, false)],
      );
    });

    test('job refuses a value that is not JSON by where it sits, before '
        'anything is started', () async {
      final RecordingTransport transport = standIn();
      await expectLater(
        EffectsEngine(transport).job('m', <String, Object?>{'a': Object()}),
        throwsA(
          isA<InvalidParamsException>().having(
            (InvalidParamsException e) => e.message,
            'message',
            contains('params.a'),
          ),
        ),
      );
      expect(transport.life.jobs, isEmpty);
    });
  });
}
