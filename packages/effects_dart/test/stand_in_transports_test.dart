// Every stand-in transport answers a message handed over as JSON the one way: through the helper
// the tests share, which is held here to what `EngineTransport.mcpJson` promises.

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/expectations.dart';
import 'support/hand_written_names.dart';
import 'support/mcp_json.dart';

/// How a stand-in answers `mcpJson`.
enum Answers {
  /// By a call of the shared helper, and nothing else.
  throughTheHelper,

  /// With `null`, to every message.
  withNothing,

  /// In some way of its own.
  itsOwnWay,
}

/// The stand-in transports [source] declares, each by its name with how it answers `mcpJson`, and
/// those declared in Dart that [source] holds as text, as a test that compiles a package does.
///
/// A text [source] holds is read as Dart as far as it is Dart: one that only speaks of a stand-in
/// declares none.
Map<String, Answers> standInsOf(String source, {bool isHeldText = false}) {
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
      found[declared.namePart.typeName.lexeme] = _answers(declared);
    }
  }
  if (!isHeldText) {
    for (final String text in literalsIn(source)) {
      if (text.contains('implements EngineTransport')) {
        found.addAll(standInsOf(text, isHeldText: true));
      }
    }
  }
  return found;
}

Answers _answers(ClassDeclaration standIn) {
  for (final ClassMember member in standIn.body.members) {
    if (member is MethodDeclaration && member.name.lexeme == 'mcpJson') {
      final FunctionBody body = member.body;
      if (body is ExpressionFunctionBody) {
        final Expression answer = body.expression;
        if (answer is MethodInvocation &&
            answer.target == null &&
            answer.methodName.name == 'answerMcpJson') {
          return Answers.throughTheHelper;
        }
        if (answer is NullLiteral) {
          return Answers.withNothing;
        }
      }
    }
  }
  return Answers.itsOwnWay;
}

/// This file, whose own text holds stand-ins the check is tried on, and none that is used.
const String thisFile = 'test/stand_in_transports_test.dart';

void main() {
  group('every stand-in transport of the tests and of the example', () {
    final Map<String, Answers> standIns = <String, Answers>{
      for (final String folder in <String>['test', 'example'])
        for (final FileSystemEntity entity in Directory(
          folder,
        ).listSync(recursive: true))
          if (entity is File &&
              entity.path.endsWith('.dart') &&
              entity.path != thisFile)
            for (final MapEntry<String, Answers> standIn in standInsOf(
              entity.readAsStringSync(),
            ).entries)
              '${entity.path}: ${standIn.key}': standIn.value,
    };

    // The two that are compiled where the tests' support cannot be imported, the example and the
    // package a generator test builds, answer no line at all, so they have nothing to decode.
    const Set<String> answerNoLine = <String>{
      'example/example.dart: PrintingTransport',
      'test/generator/emit_test.dart: Recording',
    };

    test('answers a message handed over as JSON through the one helper, or '
        'with nothing where it answers no line: none decodes a line its own '
        'way', () {
      expect(
        standIns.keys,
        containsAll(<String>[
          ...answerNoLine,
          'test/support/recording_transport.dart: RecordingTransport',
          'test/effects_engine_test.dart: ThrowingTransport',
          'test/one_package_test.dart: MissingLayer',
          'test/state/document_failures_test.dart: BrokenTransport',
        ]),
      );
      standIns.forEach((String standIn, Answers answers) {
        expect(
          answers,
          answerNoLine.contains(standIn)
              ? Answers.withNothing
              : Answers.throughTheHelper,
          reason: standIn,
        );
      });
    });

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
'''),
        <String, Answers>{
          'A': Answers.throughTheHelper,
          'B': Answers.withNothing,
          'C': Answers.itsOwnWay,
          'D': Answers.itsOwnWay,
          'E': Answers.itsOwnWay,
          'G': Answers.itsOwnWay,
        },
      );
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
