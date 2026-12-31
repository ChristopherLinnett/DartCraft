// Every stand-in transport answers a message handed over as JSON the one way: through the helper
// the tests share, which is held here to what `EngineTransport.mcpJson` promises. It answers what
// its engine's start did, ends its engine, starts a job and renders a frame the one way too: through
// the helpers of those. A transport over a real engine stands in for none of it, and hands each on
// to the engine's own transport as it was given.

import 'dart:async';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/engine_life.dart';
import 'support/expectations.dart';
import 'support/hand_written_names.dart';
import 'support/mcp_json.dart';

/// How a stand-in answers one member of the transport.
enum Answers {
  /// By a call of the shared helper, and nothing else.
  throughTheHelper,

  /// With `null`, to every message.
  withNothing,

  /// By throwing, and nothing else, before any future.
  byThrowing,

  /// By handing the call to the same member of another transport, with what it was given and
  /// nothing else: a transport over a real engine, which stands in for none of it.
  handedOn,

  /// In some way of its own.
  itsOwnWay,
}

/// The helper every stand-in answers each of these members of the transport through.
const Map<String, String> helpers = <String, String>{
  'mcpJson': 'answerMcpJson',
  'recovery': 'answerRecovery',
  'shutDown': 'answerShutDown',
  'startJob': 'answerStartJob',
  'frame': 'answerFrame',
  'frameImage': 'answerFrameImage',
};

/// The stand-in transports [source] declares, each by its name with how it answers [member],
/// `mcpJson` unless another is named, and those declared in Dart that [source] holds as text, as a
/// test that compiles a package does.
///
/// A text [source] holds is read as Dart as far as it is Dart: one that only speaks of a stand-in
/// declares none.
Map<String, Answers> standInsOf(
  String source, {
  String member = 'mcpJson',
  bool isHeldText = false,
}) {
  final Map<String, Answers> found = <String, Answers>{};
  for (final CompilationUnitMember declared in parseString(
    content: source,
    throwIfDiagnostics: !isHeldText,
  ).unit.declarations) {
    if (declared is ClassDeclaration &&
        (declared.implementsClause?.interfaces.any(
              (NamedType type) => type.name.lexeme == 'EngineTransport',
            ) ??
            false)) {
      found[declared.namePart.typeName.lexeme] = _answers(declared, member);
    }
  }
  if (!isHeldText) {
    for (final String text in literalsIn(source)) {
      if (text.contains('implements EngineTransport')) {
        found.addAll(standInsOf(text, member: member, isHeldText: true));
      }
    }
  }
  return found;
}

Answers _answers(ClassDeclaration standIn, String name) {
  for (final ClassMember member in standIn.body.members) {
    if (member is MethodDeclaration && member.name.lexeme == name) {
      final FunctionBody body = member.body;
      if (body is ExpressionFunctionBody) {
        final Expression answer = body.expression;
        if (answer is MethodInvocation &&
            answer.target == null &&
            answer.methodName.name == helpers[name]) {
          return Answers.throughTheHelper;
        }
        if (answer is NullLiteral) {
          return Answers.withNothing;
        }
        if (answer is ThrowExpression) {
          return Answers.byThrowing;
        }
        if (answer is MethodInvocation &&
            answer.target is SimpleIdentifier &&
            answer.methodName.name == name &&
            _asGiven(member.parameters, answer.argumentList)) {
          return Answers.handedOn;
        }
      }
    }
  }
  return Answers.itsOwnWay;
}

/// Whether [arguments] are [parameters] as they were given, in their order: a positional one by
/// its name, and a named one under its name, by its name.
bool _asGiven(FormalParameterList? parameters, ArgumentList arguments) {
  final List<FormalParameter> given =
      parameters?.parameters ?? const <FormalParameter>[];
  final List<Argument> passed = arguments.arguments;
  if (given.length != passed.length) {
    return false;
  }
  for (int at = 0; at < given.length; at++) {
    final String? name = given[at].name?.lexeme;
    final Argument argument = passed[at];
    final Expression value = argument.argumentExpression;
    final bool namedAsGiven =
        argument is NamedArgument && argument.name.lexeme == name;
    if (given[at].isNamed != namedAsGiven ||
        value is! SimpleIdentifier ||
        value.name != name) {
      return false;
    }
  }
  return true;
}

/// Every stand-in transport of the tests and of the example, each by its file and its name with
/// how it answers [member]. A folder no commit holds, of a build or of a tool, holds none.
Map<String, Answers> everyStandIn(String member) {
  final Map<String, Answers> found = <String, Answers>{};
  void read(Directory folder) {
    for (final FileSystemEntity entity in folder.listSync()) {
      final String name = entity.uri.pathSegments.lastWhere(
        (String segment) => segment.isNotEmpty,
      );
      if (entity is Directory && name != 'build' && !name.startsWith('.')) {
        read(entity);
      } else if (entity is File &&
          name.endsWith('.dart') &&
          entity.path != thisFile) {
        for (final MapEntry<String, Answers> standIn in standInsOf(
          entity.readAsStringSync(),
          member: member,
        ).entries) {
          found['${entity.path}: ${standIn.key}'] = standIn.value;
        }
      }
    }
  }

  for (final String folder in <String>['test', 'example']) {
    read(Directory(folder));
  }
  return found;
}

/// This file, whose own text holds stand-ins the check is tried on, and none that is used.
const String thisFile = 'test/stand_in_transports_test.dart';

/// The stand-in the generator test builds, named once for the two rules that weigh it.
const String emitRecording = 'test/generator/emit_test.dart: Recording';

void main() {
  group('every stand-in transport of the tests and of the example', () {
    final Map<String, Answers> standIns = everyStandIn('mcpJson');

    // The one that is compiled in a package of its own, the one a generator test builds, has no
    // start, end, job or frame to answer: nothing asks it what its engine's start did, or to end
    // it. The example's reaches the helpers of the line and of the engine's life by its path,
    // like every other stand-in; the generator test's answers no line at all.
    const Set<String> compiledApart = <String>{emitRecording};
    const Set<String> answersNoLine = <String>{emitRecording};

    // The one that breaks the transport's contract by throwing at once, which is what it is for.
    const String throwsAtOnce =
        'test/effects_engine_test.dart: ThrowingTransport';

    // The one over a real engine, which stands in for none of it: it hands every call on to the
    // engine's own transport, and makes something happen between two of them.
    const Set<String> overARealEngine = <String>{
      'example/integration_test/state_engine_test.dart: _MovesBeforeUndo',
    };

    const List<String> known = <String>[
      ...compiledApart,
      ...overARealEngine,
      throwsAtOnce,
      'test/support/recording_transport.dart: RecordingTransport',
      'test/one_package_test.dart: MissingLayer',
      'test/state/document_failures_test.dart: BrokenTransport',
    ];

    test('answers a message handed over as JSON through the one helper, with '
        'nothing where it answers no line, or by handing it on to a real '
        'engine: none decodes a line its own way', () {
      expect(standIns.keys, containsAll(known));
      standIns.forEach((String standIn, Answers answers) {
        expect(
          answers,
          answersNoLine.contains(standIn)
              ? Answers.withNothing
              : overARealEngine.contains(standIn)
              ? Answers.handedOn
              : Answers.throughTheHelper,
          reason: standIn,
        );
      });
    });

    for (final String member in <String>[
      'recovery',
      'shutDown',
      'startJob',
      'frame',
      'frameImage',
    ]) {
      test('answers $member through the one helper, by throwing where it is '
          'asked for none or breaks the contract, or by handing it on to a '
          'real engine: none has an engine\'s start, end, job or frame of its '
          'own', () {
        final Map<String, Answers> answers = everyStandIn(member);
        expect(answers.keys, standIns.keys);
        expect(answers.keys, containsAll(known));
        answers.forEach((String standIn, Answers answer) {
          expect(
            answer,
            compiledApart.contains(standIn) || standIn == throwsAtOnce
                ? Answers.byThrowing
                : overARealEngine.contains(standIn)
                ? Answers.handedOn
                : Answers.throughTheHelper,
            reason: standIn,
          );
        });
      });
    }

    test('is found by what it implements, and read by how it answers', () {
      expect(
        standInsOf(r'''
final class A implements EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) =>
      answerMcpJson(mcp, message, thenParse: thenParse);
}
final class B implements Other, EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) async => null;
}
final class C implements EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) async =>
      thenParse!(jsonDecode((await mcp(jsonEncode(message)))!));
}
final class D implements EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) async {
    return answerMcpJson(mcp, message, thenParse: thenParse);
  }
}
final class E implements EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) =>
      other.answerMcpJson(mcp, message);
}
final class F implements Other {}
const String held = 'final class G implements EngineTransport {}';
final class H implements EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) =>
      _engine.mcpJson(message, thenParse: thenParse);
}
final class I implements EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) =>
      _engine.mcpJson(message);
}
final class J implements EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) =>
      _engine.mcpJson(message, thenParse: other);
}
final class K implements EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) =>
      _engine.mcp(message);
}
final class L implements EngineTransport {
  @override
  Future<Object?> mcpJson(Object? message, {Object? Function(Object? reply)? thenParse}) =>
      _engine.mcpJson(thenParse, thenParse: message);
}
'''),
        <String, Answers>{
          'A': Answers.throughTheHelper,
          'B': Answers.withNothing,
          'C': Answers.itsOwnWay,
          'D': Answers.itsOwnWay,
          'E': Answers.itsOwnWay,
          'G': Answers.itsOwnWay,
          'H': Answers.handedOn,
          'I': Answers.itsOwnWay,
          'J': Answers.itsOwnWay,
          'K': Answers.itsOwnWay,
          'L': Answers.itsOwnWay,
        },
      );
    });

    test('is read the same way for what its engine\'s start did and for its '
        'end, each by the helper of its own', () {
      const String source = r'''
final class A implements EngineTransport {
  @override
  Future<Recovery> recovery() => answerRecovery(life);
  @override
  Future<void> shutDown() => answerShutDown(life, failure: failure);
}
final class B implements EngineTransport {
  @override
  Future<Recovery> recovery() => throw failure;
  @override
  Future<void> shutDown() => throw UnimplementedError();
}
final class C implements EngineTransport {
  @override
  Future<Recovery> recovery() async => nothingRecovered;
  @override
  Future<void> shutDown() async {}
}
final class D implements EngineTransport {
  @override
  Future<Recovery> recovery() => answerShutDown(life);
  @override
  Future<void> shutDown() => answerRecovery(life);
}
final class E implements EngineTransport {}
''';
      expect(standInsOf(source, member: 'recovery'), <String, Answers>{
        'A': Answers.throughTheHelper,
        'B': Answers.byThrowing,
        'C': Answers.itsOwnWay,
        'D': Answers.itsOwnWay,
        'E': Answers.itsOwnWay,
      });
      expect(standInsOf(source, member: 'shutDown'), <String, Answers>{
        'A': Answers.throughTheHelper,
        'B': Answers.byThrowing,
        'C': Answers.itsOwnWay,
        'D': Answers.itsOwnWay,
        'E': Answers.itsOwnWay,
      });
    });
  });

  group('the helpers answer what an engine\'s start did, and end it, as a '
      'transport must:', () {
    const NotFoundException failure = NotFoundException('d', message: 'm');
    const Recovery report = Recovery(
      removed: <String>['/c/out.mp4'],
      untouched: <String>[],
      refused: <RecoveryNote>[],
      failed: <RecoveryNote>[],
      journal: <String>[],
    );

    test('a start that recovered nothing is the report until another is '
        'given, and every ask is counted', () async {
      final EngineLife life = EngineLife();
      expect(await answerRecovery(life), same(nothingRecovered));
      life.recovered = report;
      expect(await answerRecovery(life), same(report));
      expect(life.recoveries, 2);
      expect(life.shutDowns, 0);
      expect(life.hasEnded, isFalse);
    });

    test('a shut down ends the engine, and from then on a second one succeeds '
        'and ends nothing and the start\'s report is answered again, while '
        'every other call is refused', () async {
      final EngineLife life = EngineLife();
      expect(life.refusal, isNull);
      expect(await answerRecovery(life), same(nothingRecovered));
      life.recovered = report;
      expect(await answerRecovery(life), same(report));
      await answerShutDown(life);
      expect(life.hasEnded, isTrue);
      expect(life.refusal, same(shutDownAlready));
      await answerShutDown(life);
      expect(await answerRecovery(life), same(report));
      expect(life.shutDowns, 2);
      expect(life.recoveries, 3);
      expect(
        shutDownAlready,
        internalError('not-started: the stand-in engine was shut down'),
      );
      final EngineJob refused = await answerStartJob(
        life,
        'export',
        <String, Object?>{},
        systemHeld: false,
      );
      await expectLater(refused.result, throwsA(same(shutDownAlready)));
    });

    test('a shut down a test holds in flight ends the engine only once what '
        'holds it has completed', () async {
      final EngineLife life = EngineLife();
      final Completer<void> ends = Completer<void>();
      life.endsWhen = ends.future;
      bool answered = false;
      final Future<void> shutDown = answerShutDown(life)
          .then((_) => answered = true);
      await pumpEventQueue();
      expect(life.shutDowns, 1);
      expect(life.hasEnded, isFalse);
      expect(answered, isFalse);
      ends.complete();
      await shutDown;
      expect(life.hasEnded, isTrue);
    });

    test('a stand-in made to fail fails both, through the future, and a '
        'shut down that failed has ended the engine all the same: the next '
        'one succeeds and tells the failure no more', () async {
      final EngineLife life = EngineLife();
      final Future<Recovery> recovery = answerRecovery(life, failure: failure);
      final Future<void> shutDown = answerShutDown(life, failure: failure);
      await expectLater(recovery, throwsA(same(failure)));
      await expectLater(shutDown, throwsA(same(failure)));
      expect(life.hasEnded, isTrue);
      expect(life.refusal, same(shutDownAlready));
      await answerShutDown(life, failure: failure);
      expect(life.shutDowns, 2);
      expect(await answerRecovery(life), same(nothingRecovered));
    });
  });

  group('the helper answers the start of a job as the engine\'s transport '
      'does:', () {
    test('a job is under way at once, is kept, and is numbered', () async {
      final EngineLife life = EngineLife();
      final EngineJob first = await answerStartJob(
        life,
        'export',
        <String, Object?>{'a': 1},
        systemHeld: false,
      );
      final EngineJob second = await answerStartJob(
        life,
        'export',
        <String, Object?>{},
        systemHeld: false,
      );
      expect(life.jobs, <EngineJob>[first, second]);
      expect(<int>[first.id, second.id], <int>[1, 2]);
      expect(first.method, 'export');
      expect(life.jobs.first.params, <String, Object?>{'a': 1});
      expect(life.jobs.first.hasEnded, isFalse);
    });

    test('it keeps whether it was started held by a task of the system, and '
        'each later word of the hold', () async {
      final EngineLife life = EngineLife();
      for (final bool systemHeld in <bool>[true, false]) {
        final EngineJob job = await answerStartJob(
          life,
          'export',
          <String, Object?>{},
          systemHeld: systemHeld,
        );
        expect(life.jobs.last.startedHeld, systemHeld);
        await job.systemHeldNoLonger();
        await job.systemHeld();
        expect(life.jobs.last.heldWords, <bool>[false, true]);
      }
    });

    test('its progress is heard until its answer, which closes the stream '
        'first', () async {
      final StandInJob job = StandInJob(1, 'export', <String, Object?>{});
      final List<Progress> heard = <Progress>[];
      bool closed = false;
      job.progress.listen(heard.add, onDone: () => closed = true);
      job.report(1, 2);
      job.report(2, 2, secondsLeft: 0);
      job.finish('answer');
      job.report(3, 2);
      await pumpEventQueue();
      expect(heard, const <Progress>[
        Progress(done: 1, total: 2),
        Progress(done: 2, total: 2, secondsLeft: 0),
      ]);
      expect(closed, isTrue);
      expect(await job.result, 'answer');
      expect(job.hasEnded, isTrue);
    });

    test('a cancel ends it with a CancelledException, any number of times, '
        'and changes nothing once it has ended', () async {
      final StandInJob job = StandInJob(1, 'export', <String, Object?>{});
      await job.cancel();
      await job.cancel();
      await expectLater(job.result, throwsA(isA<CancelledException>()));
      expect(job.cancels, 2);
      final StandInJob ended = StandInJob(2, 'export', <String, Object?>{})
        ..finish(7);
      await ended.cancel();
      expect(await ended.result, 7);
    });

    test(
      'a listener of its progress may cancel it from the report it hears, and '
      'every listener has heard the report before the job ends',
      () async {
        final StandInJob job = StandInJob(1, 'export', <String, Object?>{});
        final List<String> told = <String>[];
        final StreamSubscription<Progress> first = job.progress.listen(
          (Progress report) => unawaited(job.cancel()),
          onDone: () => told.add('done'),
        );
        final StreamSubscription<Progress> second = job.progress.listen(
          (Progress report) => told.add('report'),
        );
        addTearDown(first.cancel);
        addTearDown(second.cancel);
        job.report(1, 2);
        expect(job.hasEnded, isFalse);
        await expectLater(job.result, throwsA(isA<CancelledException>()));
        await pumpEventQueue();
        expect(told, <String>['report', 'done']);
      },
    );

    test('a start a test holds in flight starts the job only once what holds '
        'it has completed', () async {
      final EngineLife life = EngineLife();
      final Completer<void> starts = Completer<void>();
      life.startsWhen = starts.future;
      final Future<EngineJob> job = answerStartJob(
        life,
        'export',
        <String, Object?>{},
        systemHeld: false,
      );
      await pumpEventQueue();
      expect(life.jobs, isEmpty);
      starts.complete();
      expect(await job, same(life.jobs.single));
    });

    test('a cancel it is made to fail stops nothing', () async {
      const IoException untold = IoException('x', message: 'cannot be told');
      final StandInJob job = StandInJob(1, 'export', <String, Object?>{})
        ..cancelFailure = untold;
      await expectLater(job.cancel(), throwsA(same(untold)));
      expect(job.cancels, 1);
      expect(job.hasEnded, isFalse);
    });

    test('a stand-in made to fail, and one whose engine ended, answer a job '
        'whose result fails, and the call does not', () async {
      const NotFoundException failure = NotFoundException('d', message: 'm');
      final EngineLife life = EngineLife();
      final EngineJob failed = await answerStartJob(
        life,
        'export',
        <String, Object?>{},
        systemHeld: false,
        failure: failure,
      );
      await expectLater(failed.result, throwsA(same(failure)));
      await answerShutDown(life);
      final EngineJob refused = await answerStartJob(
        life,
        'export',
        <String, Object?>{},
        systemHeld: false,
      );
      await expectLater(refused.result, throwsA(same(shutDownAlready)));
    });
  });

  group('the helper answers a message handed over as JSON as a transport '
      'must:', () {
    final List<String> lines = <String>[];
    String? reply;
    Future<String?> mcp(String line) async {
      lines.add(line);
      return reply;
    }

    setUp(() {
      lines.clear();
      reply = '{"a":[1,"two"]}';
    });

    test('the message is written as the line, and the reply is read as '
        'JSON', () async {
      expect(
        await answerMcpJson(mcp, <String, Object?>{
          'id': 1,
          'at': const Vec2(1, 2),
        }),
        <String, Object?>{
          'a': <Object?>[1, 'two'],
        },
      );
      expect(lines, <String>['{"id":1,"at":[1.0,2.0]}']);
    });

    test('the second parse is made on the tree the first answered, and what '
        'it answers is the answer', () async {
      expect(
        await answerMcpJson(
          mcp,
          null,
          thenParse: (Object? tree) => <Object?>['parsed', tree],
        ),
        <Object?>[
          'parsed',
          <String, Object?>{
            'a': <Object?>[1, 'two'],
          },
        ],
      );
    });

    test('a message that is answered with no line answers nothing, and '
        'nothing is parsed', () async {
      reply = null;
      expect(
        await answerMcpJson(
          mcp,
          <Object?>[],
          thenParse: (_) => fail('there is nothing to parse'),
        ),
        isNull,
      );
    });

    test('a line that is not JSON is a typed error, and so is text inside it '
        'that the second parse finds is not, each in words that say which', () async {
      reply = '{"a":';
      await expectLater(
        answerMcpJson(mcp, null),
        throwsA(
          internalError(
            'the engine answered with text that is not JSON: Unexpected end '
            'of input',
          ),
        ),
      );
      reply = '{}';
      await expectLater(
        answerMcpJson(
          mcp,
          null,
          thenParse: (_) => throw const FormatException('no text'),
        ),
        throwsA(
          internalError(
            'the engine answered a line whose inner text is not JSON: no text',
          ),
        ),
      );
    });

    test('anything else the second parse throws is thrown as it is', () async {
      const GpuException failure = GpuException('d', message: 'm');
      await expectLater(
        answerMcpJson(mcp, null, thenParse: (_) => throw failure),
        throwsA(same(failure)),
      );
    });

    test(
      'another decoder decodes in place of the helper\'s own, on another '
      'isolate as well, where the second parse and its answer cross',
      () async {
        expect(
          await answerMcpJson(
            mcp,
            null,
            thenParse: (Object? tree) => <Object?>['parsed', tree],
            decode: decodeLineOffIsolate,
          ),
          <Object?>[
            'parsed',
            <String, Object?>{
              'a': <Object?>[1, 'two'],
            },
          ],
        );
        reply = 'no json';
        await expectLater(
          answerMcpJson(mcp, null, decode: decodeLineOffIsolate),
          throwsA(isA<InternalErrorException>()),
        );
      },
    );
  });
}
