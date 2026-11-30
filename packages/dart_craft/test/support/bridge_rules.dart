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

/// The words a method that gave native memory back would be named with. Frame memory is Dart's once a frame is
/// answered, and Dart frees it itself, so the bridge has no such method.
const _releaseWords = ['release', 'free', 'dispose'];

/// The bridge defined in the file at [path], as Pigeon's parser reads it.
///
/// Under `flutter test` that parser looks for the Dart SDK beside the test runner, where Flutter has none; the one
/// Flutter ships is in its own folder.
ParseResults _parsed(String path) => Pigeon.setup().parseFile(
  path,
  sdkPath: p.join(
    Platform.environment['FLUTTER_ROOT']!,
    'bin',
    'cache',
    'dart-sdk',
  ),
);

/// The host methods of the bridge defined in the file at [path], in the order it writes them, each by its name with
/// whether it answers an engine's reply.
List<({String name, bool answersAReply})> hostMethodsOf(String path) => [
  for (final api in _parsed(path).root.apis.whereType<AstHostApi>())
    for (final method in api.methods)
      (
        name: method.name,
        answersAReply: method.returnType.baseName == 'ReplyMessage',
      ),
];

/// What is wrong with the bridge defined in the file at [path], one line for each problem, or nothing.
///
/// - Every method is `@async` on the serial background task queue.
/// - No method takes or answers a `Map`, an `Object` or a `dynamic`, and none answers a `String` or a bare
///   `Uint8List`: a reply is a `ReplyMessage`, which a large one carries as the address of native memory.
/// - A `String` parameter is one of the bridge's own words, never engine JSON, which crosses as `Uint8List`.
/// - A method that answers a frame answers where it is, never its bytes as a `Uint8List`.
/// - No method gives memory back: none is named for it, and none takes an address.
/// - A method whose answer can hold the address of native memory, in a field of its own or of anything it holds, names
///   the session it answers, as its first parameter: memory answered to no session is nobody's when its Dart is gone.
List<String> bridgeProblems(String path) {
  final results = _parsed(path);
  final problems = <String>[
    for (final error in results.errors)
      'the definition does not parse: ${error.message}',
  ];
  final classes = {for (final made in results.root.classes) made.name: made};
  bool holdsAnAddress(TypeDeclaration type, [Set<String> within = const {}]) {
    final name = type.baseName;
    return type.typeArguments.any((of) => holdsAnAddress(of, within)) ||
        !within.contains(name) &&
            (classes[name]?.fields ?? []).any(
              (field) =>
                  field.name == 'address' ||
                  holdsAnAddress(field.type, {...within, name}),
            );
  }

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
          'crosses as a ReplyMessage',
        );
      }
      final lowered = method.name.toLowerCase();
      if (method.returnType.baseName == 'Uint8List') {
        problems.add(
          lowered.contains('frame')
              ? '$name: answers a frame as a Uint8List, where a frame crosses '
                    'as the address of its memory'
              : '$name: answers a Uint8List, where a reply crosses as a '
                    'ReplyMessage that can carry the address of native memory',
        );
      }
      if (_releaseWords.any(lowered.contains) ||
          method.parameters.any((parameter) => parameter.name == 'address')) {
        problems.add(
          '$name: gives memory back, which only Dart does once a frame is '
          'answered',
        );
      }
      final first = method.parameters.firstOrNull;
      if (holdsAnAddress(method.returnType) &&
          (first?.name != 'session' || first?.type.baseName != 'int')) {
        problems.add(
          '$name: can answer native memory, and does not name the session it '
          'answers first',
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
