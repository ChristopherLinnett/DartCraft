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

/// What `template.open` answers: the wrapper composition and the warnings of a font the device
/// lacks.
const Map<String, Object?> openAnswer = <String, Object?>{
  'comp': 3,
  'warnings': <Object?>[
    <String, Object?>{'font': 'Zippy'},
  ],
};

/// What `comp.info` answers of the wrapper: its one layer, the instance.
const Map<String, Object?> wrapperAnswer = <String, Object?>{
  'layers': <Object?>[
    <String, Object?>{'id': 7},
  ],
};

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
  },
  Map<String, Object?> commands = const <String, Object?>{},
}) {
  final Map<String, Object?> byCommand = <String, Object?>{
    'comp.info': wrapperAnswer,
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

/// Matches the failure of a media control's file that did not import: the `file.import` command
/// refused, with exactly [words] as both its detail and its message.
Matcher notImported(String words) => isA<CommandFailedException>()
    .having((CommandFailedException e) => e.command, 'command', 'file.import')
    .having((CommandFailedException e) => e.detail, 'detail', words)
    .having((CommandFailedException e) => e.message, 'message', words)
    .having((CommandFailedException e) => e.step, 'step', isNull);

Future<TemplateInstance> opened(RecordingTransport transport) =>
    EffectsEngine(transport).templates.open(templatePath);

void main() {
  group('open', () {
    test('sends the template alone, and no values when there are none, then '
        'finds the instance layer of the wrapper it answered', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      expect(transport.requests.first.method, 'template.open');
      expect(jsonDecode(transport.requests.first.json), <String, Object?>{
        'template': templatePath,
      });
      expect(
        commandsSent(transport),
        steps(<Matcher>[
          step('comp.info', <String, Object?>{'comp': 3}),
        ]),
      );
      expect(card.comp, const ItemReference.id(3));
      expect(card.layer, const ItemReference.id(7));
      expect(card.warnings, openAnswer['warnings']);
    });

    test('takes the first layer of the wrapper as the instance, as the '
        'parent\'s SDKs do', () async {
      final TemplateInstance card = await opened(
        standIn(
          commands: <String, Object?>{
            'comp.info': <String, Object?>{
              'layers': <Object?>[
                <String, Object?>{'id': 7},
                <String, Object?>{'id': 8},
              ],
            },
          },
        ),
      );
      expect(card.layer, const ItemReference.id(7));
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

    test('reads the composition and the layer as numbers, whether the engine '
        'wrote them `3` or `3.0`', () async {
      final RecordingTransport transport = standIn(
        methods: <String, Object?>{
          'template.open': <String, Object?>{'comp': 3.0},
        },
        commands: <String, Object?>{
          'comp.info': <String, Object?>{
            'layers': <Object?>[
              <String, Object?>{'id': 7.0},
            ],
          },
        },
      );
      final TemplateInstance card = await opened(transport);
      await card.set('Name', 'Sam');
      expect(card.comp, const ItemReference.id(3));
      expect(card.warnings, isEmpty);
      expect(
        commandsSent(transport).last,
        step('essential.set', <String, Object?>{
          'layer': 7,
          'control': 'Name',
          'value': 'Sam',
          'comp': 3,
        }),
      );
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
            <String, Object?>{},
            '`template.open`: the engine replied with nothing for `comp` where a '
                'whole number was expected',
          ),
          (
            'a composition that is no whole number',
            <String, Object?>{'comp': 3.5},
            '`template.open`: the engine replied with a number for `comp` where a '
                'whole number was expected',
          ),
          (
            'warnings that are no list',
            <String, Object?>{'comp': 3, 'warnings': 'Zippy'},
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

    // What the failure of the lookup says besides its own reason, once the open has answered
    // composition 3 as every stand-in here answers it.
    const String openStands =
        '; the open stands in the project as composition 3, a step of the history of its own, '
        'which an undo takes back while it is still the newest';

    for (final (String why, Object? reply, String reason)
        in <(String, Object?, String)>[
          (
            'a wrapper that holds no layer',
            <String, Object?>{'layers': <Object?>[]},
            '`comp.info`: the engine replied with a list for `layers` where a list '
                'that holds the instance layer was expected',
          ),
          (
            'a wrapper that lists no layers',
            <String, Object?>{},
            '`comp.info`: the engine replied with nothing for `layers` where a '
                'list was expected',
          ),
          (
            'a layer that names no id',
            <String, Object?>{
              'layers': <Object?>[<String, Object?>{}],
            },
            '`comp.info`: the engine replied with nothing for `layers[0].id` '
                'where a whole number was expected',
          ),
        ]) {
      test('tells the caller the open stands when $why', () async {
        final RecordingTransport transport = standIn(
          commands: <String, Object?>{'comp.info': reply},
        );
        await expectLater(
          opened(transport),
          throwsA(internalError('$reason$openStands')),
        );
      });
    }

    test('tells the caller the open stands when the lookup of the layer is '
        'refused', () async {
      const CraftException refused = NotFoundException(
        'no composition 3',
        message: 'no composition 3',
      );
      final RecordingTransport transport = RecordingTransport(
        answerRequest: (String method, Map<String, Object?> params) {
          if (method == 'template.open') {
            return openAnswer;
          }
          throw refused;
        },
      );
      await expectLater(
        opened(transport),
        throwsA(internalError('no composition 3$openStands')),
      );
      expect(transport.requests.map((Sent request) => request.method), <String>[
        'template.open',
        'exec',
      ], reason: 'the open was answered, and it was the lookup that failed');
    });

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
      const CommandFailedException('file.import', 'd', message: 'failed'),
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
    test('sets the control in the wrapper, on the instance layer, as one '
        'essential.set', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      expect(await card.set('Name', 'Sam'), 'ok');
      await card.set('Opacity', 40);
      await card.set('Accent Color', const HexColor('#ff8800'));
      expect(
        commandsSent(transport).skip(1).toList(),
        steps(<Matcher>[
          step('essential.set', <String, Object?>{
            'layer': 7,
            'control': 'Name',
            'value': 'Sam',
            'comp': 3,
          }),
          step('essential.set', <String, Object?>{
            'layer': 7,
            'control': 'Opacity',
            'value': 40,
            'comp': 3,
          }),
          step('essential.set', <String, Object?>{
            'layer': 7,
            'control': 'Accent Color',
            'value': '#ff8800',
            'comp': 3,
          }),
        ]),
      );
    });

    test(
      'finds the instance layer once, when the template is opened',
      () async {
        final RecordingTransport transport = standIn();
        final TemplateInstance card = await opened(transport);
        await card.set('Name', 'Sam');
        await card.set('Name', 'Wilma');
        expect(commandIds(transport), <String>[
          'comp.info',
          'essential.set',
          'essential.set',
        ]);
      },
    );

    test('leaves a null value out, and sends one that is `jsonNull`', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      await card.set('Name', null);
      await card.set('Name', jsonNull);
      expect(
        <Object?>[
          for (final Map<String, Object?> sent in commandsSent(
            transport,
          ).skip(1))
            sent['params'],
        ],
        <Object?>[
          <String, Object?>{'layer': 7, 'control': 'Name', 'comp': 3},
          <String, Object?>{
            'layer': 7,
            'control': 'Name',
            'value': null,
            'comp': 3,
          },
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
    const Map<String, Object?> imported = <String, Object?>{
      'comps': <Object?>[],
      'errors': <Object?>[],
      'items': <Object?>[163.0],
    };

    test('imports the file, then points the control at what was imported, '
        'whether the engine wrote the item `163` or `163.0`', () async {
      final RecordingTransport transport = standIn(
        commands: <String, Object?>{'file.import': imported},
      );
      final TemplateInstance card = await opened(transport);
      expect(await card.setMedia('Photo', photoPath), 'ok');
      expect(
        commandsSent(transport).skip(1).toList(),
        steps(<Matcher>[
          step('file.import', <String, Object?>{
            'paths': <String>[photoPath],
          }),
          step('essential.set', <String, Object?>{
            'layer': 7,
            'control': 'Photo',
            'item': 163,
            'comp': 3,
          }),
        ]),
      );
    });

    test('refuses a file the engine could not import in the words of its own '
        'template runner, with the error as the JSON it came in, and sets '
        'nothing', () async {
      final RecordingTransport transport = standIn(
        commands: <String, Object?>{
          'file.import': <String, Object?>{
            'errors': <Object?>['$photoPath: unsupported media'],
            'items': <Object?>[],
          },
        },
      );
      final TemplateInstance card = await opened(transport);
      await expectLater(
        card.setMedia('Photo', photoPath),
        throwsA(
          notImported(
            'control `Photo`: cannot import $photoPath: '
            '"$photoPath: unsupported media"',
          ),
        ),
      );
      expect(commandIds(transport), <String>['comp.info', 'file.import']);
    });

    test('refuses an error that is no text as the JSON it is', () async {
      final RecordingTransport transport = standIn(
        commands: <String, Object?>{
          'file.import': <String, Object?>{
            'errors': <Object?>[
              <String, Object?>{'path': photoPath},
            ],
          },
        },
      );
      final TemplateInstance card = await opened(transport);
      await expectLater(
        card.setMedia('Photo', photoPath),
        throwsA(
          notImported(
            'control `Photo`: cannot import $photoPath: {"path":"$photoPath"}',
          ),
        ),
      );
    });

    for (final (String why, Object? reply) in <(String, Object?)>[
      (
        'no items',
        <String, Object?>{'errors': <Object?>[], 'items': <Object?>[]},
      ),
      ('no items key', <String, Object?>{}),
      ('an answer that is no object', 'imported'),
    ]) {
      test('refuses a file that imports as no footage ($why) in the same '
          'words, and sets nothing', () async {
        final RecordingTransport transport = standIn(
          commands: <String, Object?>{'file.import': reply},
        );
        final TemplateInstance card = await opened(transport);
        await expectLater(
          card.setMedia('Photo', photoPath),
          throwsA(
            notImported(
              'control `Photo`: $photoPath did not import as footage',
            ),
          ),
        );
        expect(commandIds(transport), <String>['comp.info', 'file.import']);
      });
    }

    test('lets the engine\'s refusal of the import reach the caller as it '
        'is', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      const IoException refusal = IoException(
        'outside the folders',
        message: 'io',
      );
      transport.failure = refusal;
      await expectLater(
        card.setMedia('Photo', photoPath),
        throwsA(same(refusal)),
      );
    });
  });

  group('controls', () {
    test('lists each control with its value, a number as the engine wrote '
        'it', () async {
      final RecordingTransport transport = standIn();
      final TemplateInstance card = await opened(transport);
      final List<TemplateControl> controls = await card.controls();
      expect(
        commandsSent(transport).last,
        step('essential.instance', <String, Object?>{'layer': 7, 'comp': 3}),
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
      await EffectsEngine(transport).job('b.method');
      expect(transport.life.jobs.last.params, isEmpty);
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
