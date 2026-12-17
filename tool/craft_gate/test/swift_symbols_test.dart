// What a Swift file declares, as Apple's Swift language server answers it.
// The server is a Mac's, so the tests that ask it are skipped elsewhere, by
// name; the reading of what it answers is held on every system.

import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'language_server.dart';
import 'recording_shell.dart';

/// The protocol's SymbolKind number the Swift server answers an extension of
/// a type as: a namespace.
const _extensionKind = 3;

/// The protocol's SymbolKind number of a property.
const _propertyKind = 7;

/// A file that declares an enum with a case that carries a value and one that
/// does not, and an extension of it that declares a struct with a property.
const _kindsSource =
    'public enum Kinds: Error {\n'
    '    case Io(detail: String)\n'
    '    case Cancelled\n'
    '}\n'
    'extension Kinds {\n'
    '    public struct Own: Error { public let detail: String }\n'
    '}\n';

/// What the server reads [_kindsSource] as, each symbol as its name, its kind
/// and what it holds, as [_shape] writes them.
const _kinds = [
  [
    'Kinds',
    SwiftSymbol.enumKind,
    [
      ['Io(detail:)', SwiftSymbol.enumCaseKind, <Object>[]],
      ['Cancelled', SwiftSymbol.enumCaseKind, <Object>[]],
    ],
  ],
  [
    'Kinds',
    _extensionKind,
    [
      [
        'Own',
        SwiftSymbol.structKind,
        [
          ['detail', _propertyKind, <Object>[]],
        ],
      ],
    ],
  ],
];

/// [symbols] as plain values a test compares whole: each symbol's name, its
/// kind and what it holds.
List<Object> _shape(List<SwiftSymbol> symbols) => [
  for (final symbol in symbols)
    [symbol.name, symbol.kind, _shape(symbol.children)],
];

/// The symbols of [shape] as the nested answer of the server writes them, a
/// symbol that holds nothing as a leaf with no children at all.
List<Object?> _listed(List<Object> shape) => [
  for (final symbol in shape)
    if (symbol case [
      final String name,
      final int kind,
      final List<Object> children,
    ])
      listedSymbol(name, kind, children.isEmpty ? null : _listed(children)),
];

void main() {
  final onMac = Platform.isMacOS
      ? null
      : 'the Swift language server this asks is a Mac\'s';
  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('swift-symbols-'));
  tearDown(() => scratch.deleteSync(recursive: true));

  File swift(String name, String text) =>
      File(p.join(scratch.path, name))..writeAsStringSync(text);

  group('what the language server answers,', () {
    /// What is read of one file where the server answers [symbols] of it.
    Future<DeclaredSymbols> read(Object? symbols) => symbolsDeclaredIn(
      RecordingShell(
        converseOf: (_, _, said) =>
            languageServer(said, (_) => null, classesOf: (_) => symbols),
      ),
      [swift('T.swift', '')],
      scratch,
    );

    test('is the symbols of each file in the order the files are asked, each '
        'holding what is declared inside it', () async {
      final shell = RecordingShell(
        converseOf: (_, _, said) => languageServer(
          said,
          (_) => null,
          classesOf: (file) =>
              file == 'Kinds.swift' ? _listed(_kinds) : <Object?>[],
        ),
      );
      final (:files, :problem) = await symbolsDeclaredIn(shell, [
        swift('Kinds.swift', ''),
        swift('None.swift', ''),
      ], scratch);
      expect(problem, isNull);
      expect(files!.map(_shape), [_kinds, <Object>[]]);
      expect(shell.asked.single.command, 'xcrun sourcekit-lsp');
    });

    test('is refused whole, by that name, where the server answers its '
        'symbols flat', () async {
      final (:files, :problem) = await read([
        {
          'name': 'Io(detail:)',
          'kind': SwiftSymbol.enumCaseKind,
          'containerName': 'Kinds',
          'location': {
            'uri': 'file:///craft-gate/T.swift',
            'range': {
              'start': {'line': 0, 'character': 0},
              'end': {'line': 0, 'character': 2},
            },
          },
        },
      ]);
      expect(files, isNull);
      expect(
        problem,
        'xcrun sourcekit-lsp answered its textDocument/documentSymbol of '
        'T.swift flat, which names a nested symbol under its own name and not '
        'the name of the type it stands in: the gate has said it reads the '
        'nested answer',
      );
    });

    test('is not known where an answer is no list of symbols, by that '
        'name', () async {
      for (final answer in [
        'no list',
        [
          {'name': 'Kinds'},
        ],
        [
          listedSymbol('Kinds', SwiftSymbol.enumKind, ['Io']),
        ],
      ]) {
        final (:files, :problem) = await read(answer);
        expect(files, isNull, reason: '$answer');
        expect(
          problem,
          'xcrun sourcekit-lsp said what no language server says: its '
          'textDocument/documentSymbol of T.swift answered no list of symbols',
          reason: '$answer',
        );
      }
    });
  });

  group('Apple\'s language server', skip: onMac, () {
    test('names the cases of an enum with their labels, and the types an '
        'extension of it declares under it, as the file nests them', () async {
      final (:files, :problem) = await symbolsDeclaredIn(SystemShell(), [
        swift('Kinds.swift', _kindsSource),
      ], scratch);
      expect(problem, isNull);
      expect(_shape(files!.single), _kinds);
    });
  });
}
