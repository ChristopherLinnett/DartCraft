import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:dart_craft/dart_craft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/public_api.dart';

/// Where the parent's generated Swift boundary is in the built parent of the pin, the one the plugin's own Swift
/// package builds against: its `CraftError` cases are the refusals the engine answers with, and its `GpuRefusal` cases
/// the reasons of a GPU one.
const _boundary =
    '$builtParentSwiftPackage/Sources/CraftBridgeFFI/Platform/Generated/craftbridge_core_ffi.swift';

/// Where the parent's Swift SDK, the module the plugin's Swift imports, is in the built parent: the types it
/// declares under `CraftError`'s name are the refusals it makes itself, before a call reaches the boundary, beside
/// the boundary's cases, which no compiler holds the bridge's `switch` to.
const _sdk = '$builtParentSwiftPackage/Sources/CraftBridge';

/// The kinds of the refusals [symbols] declare, as the words `CraftException.fromReport` takes: every case of
/// `CraftError` and every type declared under that name, each by its name with its first letter lowered. The
/// language server names a case that carries values with its labels after it, as Swift writes a compound name
/// (`Io(detail:)`), so a kind is the name before them.
List<String> _kindsIn(List<SwiftSymbol> symbols) => [
  for (final symbol in symbols)
    if (symbol.name == 'CraftError')
      for (final refusal in symbol.children)
        if (refusal.kind == SwiftSymbol.enumCaseKind || refusal.isType)
          refusal.name
              .split('(')
              .first
              .replaceRange(0, 1, refusal.name[0].toLowerCase()),
];

/// What the Swift of [files] declares, as Apple's Swift language server started in [directory] reads it: each
/// file's symbols, in the order of [files].
Future<List<List<SwiftSymbol>>> _declaredIn(
  List<File> files,
  Directory directory,
) async {
  final (files: declared, :problem) = await symbolsDeclaredIn(
    SystemShell(),
    files,
    directory,
  );
  expect(problem, isNull);
  return declared!;
}

/// The built parent of the pin, and its [_boundary]. The pin sits at the workspace root above this package; the run that
/// says it has no built parent skips what asks for one, and looking for one refuses.
(Directory built, File boundary) _builtBoundary() {
  final built = Parent.read(
    pinRepositoryFrom(Directory.current)!,
  ).built(Platform.environment);
  final boundary = File(p.join(built.path, _boundary));
  expect(
    boundary.existsSync(),
    isTrue,
    reason: 'the built parent in ${built.path} has no $_boundary',
  );
  return (built, boundary);
}

void main() {
  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('error-kinds-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  // On the one run that says it cannot reach the built parent, the hosted one, each test that reads it is listed as
  // skipped with that reason. Every other run reads the parent, and fails naming the fix where it is not built.
  test('every kind the parent can refuse with has a type in Dart', () async {
    final (built, boundary) = _builtBoundary();
    final sdk = Directory(p.join(built.path, _sdk));
    expect(
      sdk.existsSync(),
      isTrue,
      reason: 'the built parent in ${built.path} has no $_sdk',
    );
    final [ofBoundary, ...ofSdk] = await _declaredIn([
      boundary,
      for (final entity in sdk.listSync(recursive: true))
        if (entity is File && p.extension(entity.path) == '.swift') entity,
    ], scratch);
    final kinds = _kindsIn(ofBoundary);
    expect(kinds, isNotEmpty, reason: 'the boundary no longer has CraftError');
    for (final kind in [
      ...kinds,
      for (final symbols in ofSdk) ..._kindsIn(symbols),
    ]) {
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

  test('the reasons of a GPU refusal are the parent\'s, each under the '
      'parent\'s own name, and no other', () async {
    final (_, boundary) = _builtBoundary();
    final [declared] = await _declaredIn([boundary], scratch);
    final reasons = [
      for (final symbol in declared)
        if (symbol.name == 'GpuRefusal')
          for (final reason in symbol.children)
            if (reason.kind == SwiftSymbol.enumCaseKind) reason.name,
    ];
    expect(
      reasons,
      isNotEmpty,
      reason: 'the boundary no longer has GpuRefusal',
    );
    final named = await resolvedLibrary(
      'lib/src/gpu_refusal.dart',
      (library) => {
        for (final field in library.getClass('GpuRefusal')!.fields)
          if (field.isStatic)
            field.name: field
                .computeConstantValue()
                ?.getField('word')
                ?.toStringValue(),
      },
    );
    expect(named, {for (final reason in reasons) reason: reason});
  }, skip: runWithoutParent());

  test(
    'the kinds are the cases of CraftError and the types declared under its name, as Apple\'s Swift language '
    'server reads them',
    () async {
      final swift = File(p.join(scratch.path, 'Kinds.swift'))
        ..writeAsStringSync(
          'public enum CraftError: Swift.Error {\n'
          '    case InvalidParams(detail: String)\n'
          '    case CommandFailed(command: String, detail: String, step: UInt32?)\n'
          '    case Cancelled\n'
          '}\n'
          'extension CraftError {\n'
          '    public var errorDescription: String? { nil }\n'
          '    public struct ProjectReplaced: LocalizedError { public let detail: String }\n'
          '}\n'
          'public enum Other { case Elsewhere }\n',
        );
      expect(_kindsIn((await _declaredIn([swift], scratch)).single), [
        'invalidParams',
        'commandFailed',
        'cancelled',
        'projectReplaced',
      ]);
    },
    skip: Platform.isMacOS
        ? null
        : 'Apple\'s Swift language server, which this asks, is a Mac\'s',
  );
}
