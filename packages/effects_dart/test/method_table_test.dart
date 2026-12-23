// Every typed call of the engine's method table sends its method by the name the generated table
// gives it, and the keys the table gives that method: a call given every argument sends every key
// it types, and none the table lacks. What the table holds is the parent's model, which
// `test/generator/real_model_test.dart` holds it to.

import 'dart:convert';

import 'package:effects_dart/effects_dart.dart';
import 'package:effects_dart/src/generated/engine_methods.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/engine_life.dart';
import 'support/recording_transport.dart';

/// What the stand-in answers [method] with: what each typed call reads of its method's reply.
Object? _answer(String method, Map<String, Object?> _) => switch (method) {
  EngineMethods.run => <Object?>[],
  EngineMethods.templateOpen => <String, Object?>{'comp': 3, 'instance': 7},
  _ => <String, Object?>{},
};

/// What one typed call sent: its method and the keys of its request.
typedef _Sent = (String, Set<String>);

/// What each call of [transport] sent, requests and jobs, in the order of each.
List<_Sent> _sent(RecordingTransport transport) => <_Sent>[
  for (final Sent request in transport.requests)
    (
      request.method,
      (jsonDecode(request.json)! as Map<String, Object?>).keys.toSet(),
    ),
  for (final StandInJob job in transport.life.jobs)
    (job.method, job.params.keys.toSet()),
];

void main() {
  /// Each typed call given every argument it takes, and the method it sends.
  final Map<String, (String, Future<Object?> Function(EffectsEngine))> calls =
      <String, (String, Future<Object?> Function(EffectsEngine))>{
        'exec': (
          EngineMethods.exec,
          (EffectsEngine e) =>
              e.exec('a.command', params: <String, Object?>{'k': 1}),
        ),
        'run': (
          EngineMethods.run,
          (EffectsEngine e) => e.run(const <RunStep>[RunStep('a')]),
        ),
        'props': (
          EngineMethods.props,
          (EffectsEngine e) => e.props(
            layer: const ItemReference.number(1),
            comp: const ItemReference.number(2),
            flat: true,
            time: 1.5,
            depth: 2,
          ),
        ),
        'get': (
          EngineMethods.get_,
          (EffectsEngine e) => e.get(
            path: 'p',
            layer: const ItemReference.number(1),
            comp: const ItemReference.number(2),
            time: 1.5,
          ),
        ),
        'set': (
          EngineMethods.set_,
          (EffectsEngine e) => e.set(
            path: 'p',
            layer: const ItemReference.number(1),
            comp: const ItemReference.number(2),
            value: 1,
            expression: 'time',
            time: 1.5,
          ),
        ),
        'timings': (
          EngineMethods.timings,
          (EffectsEngine e) => e.timings(
            comp: const ItemReference.number(2),
            time: 1.5,
            scale: 0.5,
            runs: 2,
            play: 3,
            gpu: true,
          ),
        ),
        'replay': (
          EngineMethods.replay,
          (EffectsEngine e) => e.replay('s', keepGoing: true),
        ),
        'templates.open': (
          EngineMethods.templateOpen,
          (EffectsEngine e) => e.templates.open(
            '/c/Card.ectemplate',
            values: <String, Object?>{'Name': 'Sam'},
          ),
        ),
        'templates.render': (
          EngineMethods.templateRender,
          (EffectsEngine e) => e.templates.render(
            '/c/Card.ectemplate',
            output: <String, Object?>{'output': '/c/card.mp4'},
            values: <String, Object?>{'Name': 'Sam'},
          ),
        ),
        'setMedia': (
          EngineMethods.templateSetMedia,
          (EffectsEngine e) async =>
              (await e.templates.open('/c/Card.ectemplate'))
                  .setMedia('Photo', '/c/photo.png'),
        ),
      };

  calls.forEach((
    String name,
    (String, Future<Object?> Function(EffectsEngine)) call,
  ) {
    final (String method, Future<Object?> Function(EffectsEngine) make) = call;
    test('`$name` sends `$method` with every key the table gives it', () async {
      final RecordingTransport transport = RecordingTransport(
        answerRequest: _answer,
      );
      await make(EffectsEngine(transport));
      final (String sent, Set<String> keys) = _sent(transport).last;
      expect(sent, method);
      expect(keys, EngineMethods.keysOf[method]!.toSet());
    });
  });

  test('the typed export sends `export` with the three keys it types, each '
      'one the table gives it', () async {
    final RecordingTransport transport = RecordingTransport();
    await EffectsEngine(transport).export(
      comp: const ItemReference.number(1),
      output: '/c/out.mp4',
      format: RenderQueueAddFormat.h264,
    );
    final (String method, Set<String> keys) = _sent(transport).single;
    expect(method, EngineMethods.export_);
    expect(EngineMethods.keysOf[method], containsAll(keys));
    expect(keys, hasLength(3));
  });

  test('a preview\'s source sends keys of `previewRequest` alone, the box and '
      'the time the core adds beside them', () {
    final Object? source = jsonDecode(
      utf8.decode(compositionSource(const ItemReference.number(1)).params),
    );
    expect(
      EngineMethods.keysOf[EngineMethods.previewRequest],
      containsAll((source! as Map<String, Object?>).keys),
    );
  });
}
