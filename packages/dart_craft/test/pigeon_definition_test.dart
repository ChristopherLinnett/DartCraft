import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/bridge_rules.dart';

/// A bridge defined for these tests: [api] holds the methods, written as the definition writes them, and [types]
/// the classes they name.
String _definition(String api, String types) =>
    '''
import 'package:pigeon/pigeon.dart';

class ReplyMessage { Uint8List? bytes; }

$types

@HostApi()
abstract class CraftBridgeApi {
$api
}
''';

const _queue = '@async @TaskQueue(type: TaskQueueType.serialBackgroundThread)';

void main() {
  late Directory scratch;

  List<String> problemsOf(String api, {String types = ''}) {
    final file = File(p.join(scratch.path, 'definition.dart'))
      ..writeAsStringSync(_definition(api, types));
    return bridgeProblems(file.path);
  }

  setUp(() => scratch = Directory.systemTemp.createTempSync('bridge-rules-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  test('the bridge as it is defined breaks no rule', () {
    expect(bridgeProblems('pigeons/bridge.dart'), isEmpty);
  });

  test('a well-formed method passes', () {
    expect(
      problemsOf(
        '$_queue\nReplyMessage request(int handle, String method, Uint8List params);',
      ),
      isEmpty,
    );
  });

  test('a method without the task queue fails', () {
    expect(
      problemsOf(
        '@async\nReplyMessage request(int handle, String method, Uint8List params);',
      ),
      [
        'CraftBridgeApi.request: is not @async on the serial background task queue',
      ],
    );
  });

  test('a method that is not async fails, queue or not', () {
    expect(
      problemsOf(
        '@TaskQueue(type: TaskQueueType.serialBackgroundThread)\nvoid shutDown(int handle);',
      ),
      [
        'CraftBridgeApi.shutDown: is not @async on the serial background task queue',
      ],
    );
  });

  test('a method on the default task queue fails', () {
    expect(
      problemsOf(
        '@async @TaskQueue(type: TaskQueueType.serial)\nvoid shutDown(int handle);',
      ),
      [
        'CraftBridgeApi.shutDown: is not @async on the serial background task queue',
      ],
    );
  });

  test('engine JSON as a String parameter fails', () {
    expect(
      problemsOf(
        '$_queue\nReplyMessage request(int handle, String method, String params);',
      ),
      [
        'CraftBridgeApi.request: params is a String, where engine JSON crosses as Uint8List',
      ],
    );
  });

  test('engine JSON as a Map parameter fails', () {
    expect(
      problemsOf(
        '$_queue\nReplyMessage request(int handle, String method, Map<String, Object?> params);',
      ),
      ['CraftBridgeApi.request: params is a Map, not Uint8List'],
    );
  });

  test('a reply answered as a bare Uint8List fails', () {
    expect(
      problemsOf(
        '$_queue\nUint8List request(int handle, String method, Uint8List params);',
      ),
      [
        'CraftBridgeApi.request: answers a Uint8List, where a reply crosses as a ReplyMessage that can carry the address of native memory',
      ],
    );
  });

  test('an answer that is a String or a Map or an Object fails', () {
    for (final type in ['String', 'Map<String, Object?>', 'Object?']) {
      expect(
        problemsOf(
          '$_queue\n$type request(int handle, String method, Uint8List params);',
        ),
        [
          'CraftBridgeApi.request: answers a ${type.split('<').first.replaceAll('?', '')}, where engine JSON crosses as a ReplyMessage',
        ],
        reason: type,
      );
    }
  });

  test('a frame method that answers where the frame is passes', () {
    expect(
      problemsOf(
        '$_queue\nFrameMessage frame(int session, int handle, Uint8List params);',
        types: 'class FrameMessage { int? address; }',
      ),
      isEmpty,
    );
  });

  test('a frame method that answers its pixels as a Uint8List fails', () {
    for (final name in ['frame', 'frameBytes', 'previewFrame']) {
      expect(
        problemsOf('$_queue\nUint8List $name(int handle, Uint8List params);'),
        [
          'CraftBridgeApi.$name: answers a frame as a Uint8List, where a frame crosses as the address of its memory',
        ],
        reason: name,
      );
    }
  });

  test('a method that gives memory back fails, by its name or by taking an '
      'address', () {
    for (final method in [
      'void releaseFrame(int frame);',
      'void freeFrame(int frame);',
      'void disposeFrame(int frame);',
      'void forget(int address);',
    ]) {
      final name = method.split(' ')[1].split('(').first;
      expect(problemsOf('$_queue\n$method'), [
        'CraftBridgeApi.$name: gives memory back, which only Dart does once a frame is answered',
      ], reason: method);
    }
  });

  group('a method whose answer can hold the address of native memory', () {
    const types = '''
class AtAnAddress { int? address; }
class HoldingOne { List<String?>? notes; AtAnAddress? carried; }
class HoldingMany { List<AtAnAddress?>? many; }
class HoldingItself { HoldingItself? next; HoldingOne? one; }
''';
    const problem =
        'CraftBridgeApi.ask: can answer native memory, and does not name the session it answers first';

    for (final answer in [
      'AtAnAddress',
      'AtAnAddress?',
      'HoldingOne',
      'HoldingMany',
      'HoldingItself',
      'List<AtAnAddress>',
    ]) {
      test('passes when it names the session first: $answer', () {
        expect(
          problemsOf(
            '$_queue\n$answer ask(int session, int handle);',
            types: types,
          ),
          isEmpty,
        );
      });

      for (final parameters in [
        '',
        'int handle',
        'int handle, int session',
        'Uint8List session',
      ]) {
        test('fails with ($parameters): $answer', () {
          expect(
            problemsOf('$_queue\n$answer ask($parameters);', types: types),
            [problem],
          );
        });
      }
    }

    test('is one that answers an address, and no other', () {
      expect(
        problemsOf(
          '$_queue\nNothingOfIt ask(int handle);',
          types:
              'class NothingOfIt { int? length; NothingOfIt? next; List<int?>? all; }',
        ),
        isEmpty,
      );
    });
  });

  test('a definition that does not parse fails by saying so', () {
    expect(
      problemsOf('Uint8List request(Strange x);').single,
      startsWith('the definition does not parse'),
    );
  });
}
