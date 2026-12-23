// A field the parent's surface describes is read through its generated view alone, so a pin whose
// engine renames it, drops it or answers it as another kind of value no longer compiles where the
// field is read, and says so by the field's name. The engine's tick is the surface's as well.

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:craft_gate/craft_gate.dart' show runWithoutParent;
import 'package:effects_dart/effects_dart.dart' show EngineTools;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';

import '../../tool/generate.dart' show generatorName, surfaceFile;
import '../../tool/generator/emit.dart'
    show countsFile, repliesFile, writeFacade;
import '../support/built_parent.dart';
import '../support/hand_written_keys.dart' show resolve;
import '../support/model_builder.dart';
import '../support/parser_keys.dart' show repliesSource;
import '../support/workbench.dart';

/// The two libraries that read the replies of the document's reads.
const List<String> readers = <String>[
  'lib/src/state/reply_parsers.dart',
  'lib/src/state/document_reads.dart',
];

/// A read of a field through its generated view: the file and the line, the getter and the view.
typedef ViewRead = ({String source, int line, String getter, String view});

/// What the readers do with the replies: the fields they read through a view, and each place that
/// reads by hand what a view is there to read.
final class _Reads extends RecursiveAstVisitor<void> {
  _Reads(this.source, this.unit, this.described);

  final String source;
  final ResolvedUnitResult unit;

  /// The fields each view describes, as the engine spells them, by the view's name.
  final Map<String, Set<String>> described;

  final List<ViewRead> throughViews = <ViewRead>[];
  final List<String> byHand = <String>[];

  int _line(AstNode node) => unit.lineInfo.getLocation(node.offset).lineNumber;

  void _refuse(AstNode node, String why) =>
      byHand.add('$source:${_line(node)}: $why');

  /// A name a doc comment refers to reads nothing.
  @override
  void visitComment(Comment node) {}

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'undescribed') {
      final String? view = node.realTarget?.staticType?.element?.name;
      final Expression key =
          node.argumentList.arguments.single.argumentExpression;
      if (key is! SimpleStringLiteral) {
        _refuse(node, '`$key` is no key written in place');
      } else if (described[view]?.contains(key.value) ?? true) {
        _refuse(node, '`$view` describes `${key.value}`');
      }
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    final Element? element = node.element;
    if (element is GetterElement) {
      final String? view = element.enclosingElement.name;
      if (described.containsKey(view)) {
        throughViews.add((
          source: source,
          line: _line(node),
          getter: node.name,
          view: view!,
        ));
      }
    }
    // A read is handed its whole reply as a plain value, which it may only make a view of.
    if (element is FormalParameterElement &&
        element.type.element?.name == 'ReplyValue' &&
        element.enclosingElement is MethodElement &&
        !_makesView(node.parent?.parent)) {
      _refuse(node, 'a whole reply is read as `${node.name}`, with no view');
    }
    super.visitSimpleIdentifier(node);
  }

  bool _makesView(AstNode? node) =>
      node is InstanceCreationExpression &&
      described.containsKey(node.staticType?.element?.name);
}

/// What [readers] read, with [overlays] laid over the tree.
Future<({List<ViewRead> throughViews, List<String> byHand})> readsOf({
  Map<String, String> overlays = const <String, String>{},
}) async {
  final (Map<String, ResolvedUnitResult> units, _) = await resolve(<String>[
    ...readers,
    repliesSource,
  ], overlays: overlays);
  final Map<String, Set<String>> described = <String, Set<String>>{
    for (final ExtensionTypeDeclaration view
        in units[repliesSource]!.unit.declarations
            .whereType<ExtensionTypeDeclaration>())
      view.namePart.typeName.lexeme: _keysOf(view),
  };
  final List<_Reads> reads = <_Reads>[
    for (final String source in readers)
      _Reads(source, units[source]!, described),
  ];
  for (final _Reads each in reads) {
    each.unit.unit.accept(each);
  }
  return (
    throughViews: <ViewRead>[
      for (final _Reads each in reads) ...each.throughViews,
    ],
    byHand: <String>[for (final _Reads each in reads) ...each.byHand],
  );
}

/// The fields [view] reads, as the engine spells them.
Set<String> _keysOf(ExtensionTypeDeclaration view) {
  final _Keys keys = _Keys();
  view.accept(keys);
  return keys.found;
}

final class _Keys extends RecursiveAstVisitor<void> {
  final Set<String> found = <String>{};

  @override
  void visitIndexExpression(IndexExpression node) {
    found.add((node.index as SimpleStringLiteral).value);
    super.visitIndexExpression(node);
  }
}

/// The parent's surface, as JSON.
Map<String, Object?> parentSurface() =>
    jsonDecode(File(p.join(builtParent().path, surfaceFile)).readAsStringSync())
        as Map<String, Object?>;

/// The shape of each reply the parent's surface describes for a call that picks no other form, by
/// the name of its tool or its command.
Map<String, Object?> describedReplies() => <String, Object?>{
  for (final (String list, String name) in <(String, String)>[
    ('tools', 'name'),
    ('commands', 'id'),
  ])
    for (final Object? entry in parentSurface()[list]! as List<Object?>)
      if (entry case {'replies': final List<Object?> forms})
        for (final Object? form in forms)
          if (form
              case {
                'arguments': final Map<String, Object?> picks,
                'shape': final Object? shape,
              }
              when picks.isEmpty)
            (entry as Map<String, Object?>)[name]! as String: shape,
};

/// The files a facade of [replies] writes the views and the tick in, by their places in the
/// package. The tick is the one of every surface a test builds, 600.
Future<Map<String, String>> generatedFrom(Map<String, Object?> replies) async {
  final Map<String, String> files = writeFacade(
    planOf(
      <Map<String, Object?>>[],
      await readRepositoryScope(),
      tools: replies.keys.where((String name) => !name.contains('.')),
      refused: replies.keys.where((String name) => name.contains('.')),
      replies: replies,
    ),
    generator: generatorName,
    language: Version(3, 14, 0),
  );
  return <String, String>{
    for (final String file in <String>[repliesFile, countsFile])
      p.join(p.dirname(repliesSource), file): files[file]!,
  };
}

/// The fields of [shape], an object of named fields.
Map<String, Object?> fieldsOf(Object? shape) =>
    (shape! as Map<String, Object?>)['fields']! as Map<String, Object?>;

/// [shape] with every field that lies [depth] fields below its top renamed.
Object? renamedAt(Object? shape, int depth) => switch (shape) {
  final Map<String, Object?> node => <String, Object?>{
    for (final MapEntry<String, Object?> part in node.entries)
      part.key: switch ((part.key, part.value)) {
        ('fields', final Map<String, Object?> fields) => <String, Object?>{
          for (final MapEntry<String, Object?> field in fields.entries)
            depth == 0 ? '${field.key}Renamed' : field.key: depth == 0
                ? field.value
                : renamedAt(field.value, depth - 1),
        },
        ('items' || 'entries', final Object? each) => renamedAt(each, depth),
        (_, final Object? value) => value,
      },
  },
  _ => shape,
};

void main() {
  test('no field a view describes is read by hand', () async {
    final (:List<ViewRead> throughViews, :List<String> byHand) =
        await readsOf();
    expect(byHand, isEmpty);
    expect(throughViews, isNotEmpty);
  }, timeout: _analysis);

  test(
    'the check finds a described field read by hand, each way it can be',
    () async {
      final String parsers = File(readers.first).readAsStringSync();
      final String reads = File(readers.last).readAsStringSync();
      String changed(String text, String from, String to) {
        expect(text, contains(from));
        return text.replaceFirst(from, to);
      }

      final (:List<String> byHand, throughViews: _) = await readsOf(
        overlays: <String, String>{
          readers.first: changed(
            changed(
              parsers,
              "node.undescribed('truncated')",
              "node.undescribed('effect')",
            ),
            'width: reply.width.integer',
            "width: reply.undescribed('wi' 'dth')!.integer",
          ),
          readers.last: changed(
            reads,
            'readState(GetStateReply(reply))',
            "readState(GetStateReply(reply['state']))",
          ),
        },
      );
      expect(
        byHand.map((String each) => each.split(': ').skip(1).join(': ')),
        unorderedEquals(<String>[
          '`GetLayerReplyProperties` describes `effect`',
          "`'wi' 'dth'` is no key written in place",
          'a whole reply is read as `reply`, with no view',
        ]),
      );
    },
    timeout: _analysis,
  );

  test('the tick is the surface\'s: beside a facade of another, it is that '
      'one', () async {
    const String source = 'lib/src/state/editor_values.dart';
    final (Map<String, ResolvedUnitResult> units, _) = await resolve(<String>[
      source,
    ], overlays: await generatedFrom(const <String, Object?>{}));
    final ClassElement ticks = units[source]!.libraryElement.getClass(
      'EngineTicks',
    )!;
    expect(
      ticks.getField('perSecond')!.computeConstantValue()?.toIntValue(),
      600,
    );
  }, timeout: _analysis);

  group('a surface that', () {
    /// The errors of the readers beside the views of [replies], each as its file, its line and
    /// its words.
    Future<Set<String>> errorsBeside(Map<String, Object?> replies) async {
      final (_, Map<String, List<String>> errors) = await resolve(
        readers,
        overlays: await generatedFrom(replies),
      );
      return <String>{
        for (final MapEntry<String, List<String>> file in errors.entries)
          for (final String error in file.value) '${file.key}:$error',
      };
    }

    test(
      'is the parent\'s gives the views the package holds, which every '
      'reader compiles beside',
      () async {
        final Map<String, Object?> replies = describedReplies();
        expect(
          (await generatedFrom(replies))[repliesSource],
          File(repliesSource).readAsStringSync(),
        );
        expect(await errorsBeside(replies), isEmpty);
      },
      timeout: _analysis,
      skip: runWithoutParent(),
    );

    test(
      'answers a field that is read as any JSON as several kinds of value '
      'breaks no reader',
      () async {
        final Map<String, Object?> replies = describedReplies();
        final Map<String, Object?> property = fieldsOf(
          replies[EngineTools.getProperty],
        );
        property['evaluated'] = shapeJson(<String>[
          'array',
          'number',
        ], optional: true);
        final Map<String, Object?> node = fieldsOf(
          fieldsOf(replies[EngineTools.getLayer])['properties'],
        );
        final Map<String, Object?> option = fieldsOf(
          (node['options']! as Map<String, Object?>)['items'],
        );
        option['value'] = shapeJson(<String>['number', 'string']);
        expect(await errorsBeside(replies), isEmpty);
      },
      timeout: _analysis,
      skip: runWithoutParent(),
    );

    test(
      'renames a field fails every line that reads it, by the field\'s '
      'name: each described field the document reads, in turn with those as '
      'deep',
      () async {
        final Map<String, Object?> replies = describedReplies();
        final Set<String> errors = <String>{};
        for (int depth = 0; ; depth++) {
          final Map<String, Object?> renamed = <String, Object?>{
            for (final MapEntry<String, Object?> reply in replies.entries)
              reply.key: renamedAt(reply.value, depth),
          };
          // No field lies deeper: the last renaming changed nothing.
          if (jsonEncode(renamed) == jsonEncode(replies)) break;
          errors.addAll(await errorsBeside(renamed));
        }
        final Set<String> read = <String>{
          for (final ViewRead each in (await readsOf()).throughViews)
            "${each.source}:${each.line}: The member '${each.getter}' isn't "
                "defined for the type '${each.view}'.",
        };
        expect(read, isNotEmpty);
        expect(read.difference(errors), isEmpty);
      },
      timeout: _analysis,
      skip: runWithoutParent(),
    );

    test(
      'drops a field, leaves one out of some reply or answers one as '
      'another kind of value fails the line that reads it',
      () async {
        final Map<String, Object?> replies = describedReplies();
        fieldsOf(replies[EngineTools.getComp])
          ..remove('frameRate')
          ..['height'] = shapeJson(<String>['number'], optional: true)
          ..['width'] = shapeJson(<String>['string']);
        expect(
          (await errorsBeside(replies))
              .map((String each) => each.split(': ').last),
          unorderedEquals(<String>[
            "The member 'frameRate' isn't defined for the type 'GetCompReply'.",
            "The member 'integer' isn't defined for the type "
                "'ReplyOptional<ReplyNumber>'.",
            "The member 'integer' isn't defined for the type 'String'.",
          ]),
        );
      },
      timeout: _analysis,
      skip: runWithoutParent(),
    );
  });
}

/// How long the resolutions of one test may take.
const Timeout _analysis = Timeout(Duration(minutes: 10));
