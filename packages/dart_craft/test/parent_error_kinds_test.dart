import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:dart_craft/dart_craft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Where the parent's generated Swift boundary is in the built parent of the pin: the one place the boundary's
/// error kinds are written as text, and the one the plugin's own Swift package already builds against.
const _boundary =
    '$builtParentSwiftPackage/Sources/CraftBridgeFFI/Platform/Generated/craftbridge_core_ffi.swift';

/// Where the parent's Swift SDK declares the refusals it makes itself, before a call reaches the boundary: each a
/// type of its own under `CraftError`'s name, beside the boundary's cases, which no compiler holds the bridge's
/// `switch` to.
const _ownRefusals =
    '$builtParentSwiftPackage/Sources/CraftBridge/CraftError.swift';

/// The kinds of the refusals the parent's SDK makes itself, as the words `CraftException.fromReport` takes: the name
/// of each error type the file declares, with its first letter lowered.
List<String> _ownKinds(String source) => [
  for (final match in RegExp(
    r'^\s+public struct (\w+)\s*:[^{]*\b(?:Error|LocalizedError)\b',
    multiLine: true,
  ).allMatches(source))
    match[1]!.replaceRange(0, 1, match[1]![0].toLowerCase()),
];

/// The kinds the parent's `CraftError` has, as the words `CraftException.fromReport` takes: each case's name with
/// its first letter lowered.
List<String> _parentKinds(String source) {
  final start = source.indexOf('enum CraftError: Swift.Error');
  expect(start, isNonNegative, reason: 'the boundary no longer has CraftError');
  final end = source.indexOf('\n}\n', start);
  return [
    for (final match in RegExp(
      r'^    case (\w+)',
      multiLine: true,
    ).allMatches(source.substring(start, end)))
      match[1]!.replaceRange(0, 1, match[1]![0].toLowerCase()),
  ];
}

void main() {
  // On the one run that says it cannot reach the built parent, the hosted one, this is listed as skipped with
  // that reason. Every other run reads the parent, and fails naming the fix where it is not built.
  test('every kind the parent can refuse with has a type in Dart', () {
    // The pin sits at the workspace root above this package; the run that
    // is skipped has no built parent, and looking for one refuses.
    final built = Parent.read(
      pinRepositoryFrom(Directory.current)!,
    ).built(Platform.environment);
    final file = File(p.join(built.path, _boundary));
    expect(
      file.existsSync(),
      isTrue,
      reason: 'the built parent in ${built.path} has no $_boundary',
    );
    final own = File(p.join(built.path, _ownRefusals));
    expect(
      own.existsSync(),
      isTrue,
      reason: 'the built parent in ${built.path} has no $_ownRefusals',
    );
    final kinds = _parentKinds(file.readAsStringSync());
    expect(kinds, isNotEmpty);
    for (final kind in [...kinds, ..._ownKinds(own.readAsStringSync())]) {
      final failure = CraftException.fromReport(
        kind: kind,
        message: 'the words',
        details: {'detail': 'd', 'command': 'c'},
      );
      expect(
        failure.message,
        'the words',
        reason:
            'Dart has no type for the parent\'s error kind `$kind`: '
            'add one to CraftException',
      );
    }
  }, skip: runWithoutParent());

  test(
    'the kinds of the parent SDK\'s own refusals are read from the types its source declares',
    () {
      expect(
        _ownKinds(
          'extension CraftError {\n    public struct ProjectReplaced: LocalizedError {\n        public let detail: String\n'
          '    }\n    struct Hidden: Error {}\n    public struct Note {}\n}\n',
        ),
        ['projectReplaced'],
      );
    },
  );

  test('the kinds are read from the parent\'s source of the boundary', () {
    expect(
      _parentKinds(
        'enum CraftError: Swift.Error, Equatable {\n\n    case Io(\n        detail: String\n    )\n    case Cancelled\n\n}\n',
      ),
      ['io', 'cancelled'],
    );
  });
}
