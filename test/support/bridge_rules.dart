// The rules the bridge's Pigeon definition is held to, read through Pigeon's own parser so that no text of the
// definition is scanned by hand.

// Pigeon's syntax tree is its own, and only its parser makes one.
// ignore: implementation_imports
import 'package:pigeon/src/ast.dart';

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pigeon/pigeon.dart';

/// The parameters that are text of the bridge's own, never engine JSON: the noun an engine starts under, and the
/// name of the method a request asks for.
const _plainTextParameters = {'noun', 'method'};

/// The types no method carries, because each is a standard-codec value that costs several times what bytes do.
const _valueTypes = {'Map', 'Object', 'dynamic'};

/// What is wrong with the bridge defined in the file at [path], one line for each problem, or nothing.
///
/// - Every method is `@async` on the serial background task queue.
/// - No method takes or answers a `Map`, an `Object` or a `dynamic`, and none answers a `String`.
/// - A `String` parameter is one of the bridge's own words, never engine JSON, which crosses as `Uint8List`.
List<String> bridgeProblems(String path) {
  // Under `flutter test` Pigeon's parser looks for the Dart SDK beside the test runner, where Flutter has none; the one
  // Flutter ships is in its own folder.
  final results = Pigeon.setup().parseFile(
    path,
    sdkPath: p.join(
      Platform.environment['FLUTTER_ROOT']!,
      'bin',
      'cache',
      'dart-sdk',
    ),
  );
  final problems = <String>[
    for (final error in results.errors)
      'the definition does not parse: ${error.message}',
  ];
  for (final api in results.root.apis.whereType<AstHostApi>()) {
    for (final method in api.methods) {
      final name = '${api.name}.${method.name}';
      if (!method.isAsynchronous ||
          method.taskQueueType != TaskQueueType.serialBackgroundThread) {
        problems.add(
          '$name: is not @async on the serial background task queue',
        );
      }
      if (_valueTypes.contains(method.returnType.baseName) ||
          method.returnType.baseName == 'String') {
        problems.add(
          '$name: answers a ${method.returnType.baseName}, where engine JSON '
          'crosses as Uint8List',
        );
      }
      for (final parameter in method.parameters) {
        final type = parameter.type.baseName;
        if (_valueTypes.contains(type)) {
          problems.add('$name: ${parameter.name} is a $type, not Uint8List');
        } else if (type == 'String' &&
            !_plainTextParameters.contains(parameter.name)) {
          problems.add(
            '$name: ${parameter.name} is a String, where engine JSON crosses as Uint8List',
          );
        }
      }
    }
  }
  return problems;
}
