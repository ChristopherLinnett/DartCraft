import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/bridge_rules.dart';

/// A bridge defined for these tests: [api] holds the methods, written as the definition writes them.
String _definition(String api) =>
    '''
import 'package:pigeon/pigeon.dart';

@HostApi()
abstract class CraftBridgeApi {
$api
}
''';

const _queue = '@async @TaskQueue(type: TaskQueueType.serialBackgroundThread)';

void main() {
  late Directory scratch;

  List<String> problemsOf(String api) {
    final file = File(p.join(scratch.path, 'definition.dart'))
      ..writeAsStringSync(_definition(api));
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
        '$_queue\nUint8List request(int handle, String method, Uint8List params);',
      ),
      isEmpty,
    );
  });

  test('a method without the task queue fails', () {
    expect(
      problemsOf(
        '@async\nUint8List request(int handle, String method, Uint8List params);',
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
        '$_queue\nUint8List request(int handle, String method, String params);',
      ),
      [
        'CraftBridgeApi.request: params is a String, where engine JSON crosses as Uint8List',
      ],
    );
  });

  test('engine JSON as a Map parameter fails', () {
    expect(
      problemsOf(
        '$_queue\nUint8List request(int handle, String method, Map<String, Object?> params);',
      ),
      ['CraftBridgeApi.request: params is a Map, not Uint8List'],
    );
  });

  test('an answer that is a String or a Map or an Object fails', () {
    for (final type in ['String', 'Map<String, Object?>', 'Object?']) {
      expect(
        problemsOf(
          '$_queue\n$type request(int handle, String method, Uint8List params);',
        ),
        [
          'CraftBridgeApi.request: answers a ${type.split('<').first.replaceAll('?', '')}, where engine JSON crosses as Uint8List',
        ],
        reason: type,
      );
    }
  });

  test('a definition that does not parse fails by saying so', () {
    expect(
      problemsOf('Uint8List request(Strange x);').single,
      startsWith('the definition does not parse'),
    );
  });
}
