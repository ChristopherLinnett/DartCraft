// What makes a source a second stand-in for the native side of the bridge, read from the source as the analyzer parses
// it: a name written in parts is read as the one text it makes, and a comment is no code.

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:dart_craft/src/testing/stand_in_host.dart' show channelPrefix;

/// The words every channel name of the bridge holds, taken from the host's own so that nothing here writes them.
final String bridgeWords = channelPrefix
    .replaceFirst('dev.flutter.', '')
    .replaceFirst('CraftBridgeApi.', '');

/// What names a channel of the bridge, or the codec its messages are in, without writing one.
const _bridgeNames = {
  'channelPrefix',
  'CraftBridgeApi',
  'pigeonChannelCodec',
  'pigeonMethodCodec',
};

/// What of a test binding's messenger answers a channel in the native side's place.
const _answering = {
  'allMessagesHandler',
  'outboundHandlers',
  'setMockDecodedMessageHandler',
  'setMockMessageHandler',
  'setMockMethodCallHandler',
  'setMockStreamHandler',
};

/// The messages a preview report is made of, and the one call that makes a report of a failure
/// instead. Only a preview's answer, or its host's door, has business making one.
const _previewReports = {
  'PreviewMessage',
  'PreviewShownMessage',
  'PreviewEventMessage',
  'PreviewStatusMessage',
  'PreviewStatsMessage',
  'encodeErrorEnvelope',
};

/// The calls a preview makes of the native side, and the stream of its reports: a source that
/// fills the answer to one, or hands one over by its name, stands in for the native preview too.
const _previewBridgeNames = {
  'createPreview',
  'showPreview',
  'playPreview',
  'stopPreview',
  'shownPreview',
  'sizePreview',
  'endPreview',
  'previewEvents',
};

/// The calls a map fills an entry with by itself, beside the index assignment. A map made under
/// another name and handed whole to `addAll` holds its keys in the source it was made in, which
/// is past what the text of this one can read.
const _mapWriters = {'addAll', 'addEntries', 'putIfAbsent', 'update'};

/// What a source holds of a stand-in for the bridge: whether it writes a channel's name, names
/// the bridge in that way or another, answers a channel, and builds a preview's report or hands a
/// bridge a stream of them; and every name it uses, apart from what it hides of another library.
typedef SourceRead = ({
  bool writesAChannel,
  bool namesTheBridge,
  bool answersAChannel,
  bool makesPreviewReports,
  Set<String> called,
});

/// What [source] holds of a stand-in for the bridge.
SourceRead readOf(String source) {
  final reader = _Reader(source);
  parseString(content: source, throwIfDiagnostics: false).unit.accept(reader);
  return (
    writesAChannel: reader.writes,
    namesTheBridge: reader.writes || reader.names,
    answersAChannel: reader.answers,
    makesPreviewReports: reader.previews,
    called: reader.called,
  );
}

final class _Reader extends RecursiveAstVisitor<void> {
  _Reader(this.source);

  final String source;

  bool writes = false;
  bool names = false;
  bool answers = false;
  bool previews = false;
  final Set<String> called = {};
  final Set<String> prefixes = {};

  /// The text [expression] makes, with what the program puts into it left out.
  static String _textOf(Argument expression) => switch (expression) {
    SimpleStringLiteral(:final value) => value,
    AdjacentStrings(:final strings) => strings.map(_textOf).join(),
    StringInterpolation(:final elements) => [
      for (final element in elements)
        switch (element) {
          InterpolationString(:final value) => value,
          InterpolationExpression(:final expression) => _textOf(expression),
        },
    ].join(),
    BinaryExpression(:final leftOperand, :final rightOperand) =>
      _textOf(leftOperand) + _textOf(rightOperand),
    ParenthesizedExpression(:final expression) => _textOf(expression),
    _ => '',
  };

  void _read(Expression expression) {
    writes |= _textOf(expression).contains(bridgeWords);
    expression.visitChildren(this);
  }

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) => _read(node);

  @override
  void visitAdjacentStrings(AdjacentStrings node) => _read(node);

  @override
  void visitStringInterpolation(StringInterpolation node) => _read(node);

  @override
  void visitBinaryExpression(BinaryExpression node) => _read(node);

  // A name an import hides or shows only says which names the import brings; the source writes
  // none of them itself.
  @override
  void visitHideCombinator(HideCombinator node) {}

  @override
  void visitShowCombinator(ShowCombinator node) {}

  @override
  void visitNamedArgument(NamedArgument node) {
    answers |= _answering.contains(node.name.lexeme);
    // The one way a source hands a bridge a stream of the native preview's reports.
    previews |= node.name.lexeme == 'previewEvents';
    super.visitNamedArgument(node);
  }

  @override
  void visitImportDirective(ImportDirective node) {
    // A qualified name is built through an import only when this very source carried the prefix
    // in; without one the same shape says a member of that name was read.
    final prefix = node.prefix;
    if (prefix != null) prefixes.add(prefix.name);
    super.visitImportDirective(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    // The host's answers filled in bulk: the map's own writer naming a preview's call fills an
    // answer as surely as the index assignment does.
    previews |= _fillsPreviewAnswerByMap(node);
    super.visitMethodInvocation(node);
  }

  /// Whether [node] writes one of [_previewBridgeNames]'s calls into the host's map of answers
  /// through one of [_mapWriters].
  bool _fillsPreviewAnswerByMap(MethodInvocation node) =>
      _mapWriters.contains(node.methodName.name) &&
      _isHandlers(node.target) &&
      switch (node.methodName.name) {
        'addAll' => switch (node.argumentList.arguments) {
          [SetOrMapLiteral(:final elements), ...] => elements.any(
            (entry) =>
                entry is MapLiteralEntry &&
                _previewBridgeNames.contains(_textOf(entry.key)),
          ),
          _ => false,
        },
        'addEntries' => switch (node.argumentList.arguments) {
          [ListLiteral(:final elements), ...] => elements.any(
            _keyOfMapEntryIsAPreviewCall,
          ),
          _ => false,
        },
        _ => switch (node.argumentList.arguments) {
          [final key, ...] => _previewBridgeNames.contains(_textOf(key)),
          _ => false,
        },
      };

  /// Whether [entry] is a `MapEntry` built with one of [_previewBridgeNames]'s calls as its key.
  static bool _keyOfMapEntryIsAPreviewCall(CollectionElement entry) =>
      switch (entry) {
        MethodInvocation(:final methodName, :final argumentList)
            when methodName.name == 'MapEntry' =>
          switch (argumentList.arguments) {
            [final key, ...] => _previewBridgeNames.contains(_textOf(key)),
            _ => false,
          },
        _ => false,
      };

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    // An explicit `new` or `const` keeps its type's name out of the identifiers this walk visits,
    // so what is built stands only here. And a constructor named past its type keeps the type in
    // the slot an import prefix fills, with or without one of those in front.
    final type = node.constructorName.type;
    final through = type.importPrefix?.name.lexeme;
    previews |=
        _previewReports.contains(type.name.lexeme) ||
        (through != null && _previewReports.contains(through));
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    // Filling the answer to a preview's call in the host's hands is standing in for its native
    // side. No whole map is ever assigned to `handlers` in its place: the host's is final.
    final written = node.leftHandSide;
    previews |= switch (written) {
      IndexExpression(:final target, :final index) when _isHandlers(target) =>
        _previewBridgeNames.contains(_textOf(index)),
      PropertyAccess(:final target, :final propertyName)
          when _isHandlers(target) && propertyName.name.isEmpty =>
        _previewBridgeNames.contains(_keyHeldInBrackets(written)),
      _ => false,
    };
    super.visitAssignmentExpression(node);
  }

  /// The text of the key a `map?.['key'] = …` write holds between its brackets. The analyzer's
  /// own shape for a null-aware index leaves that key as text and nothing more, so the text goes
  /// back to the parser and is read as any other key is; nothing to read means no key at all.
  String _keyHeldInBrackets(PropertyAccess node) {
    final open = node.propertyName.beginToken.next;
    if (open == null || open.type != TokenType.OPEN_SQUARE_BRACKET) {
      return '';
    }
    final first = open.next;
    var last = first;
    while (last != null) {
      final next = last.next;
      if (next == null ||
          next.type == TokenType.SEMICOLON ||
          next.type == TokenType.EOF) {
        return '';
      }
      if (next.type == TokenType.CLOSE_SQUARE_BRACKET) break;
      last = next;
    }
    if (first == null ||
        last == null ||
        last.type == TokenType.CLOSE_SQUARE_BRACKET) {
      return '';
    }
    final probe = parseString(
      content: 'var _key = ${source.substring(first.offset, last.end)};',
      throwIfDiagnostics: false,
    );
    final held = switch (probe.unit.declarations) {
      [TopLevelVariableDeclaration(:final variables), ...]
          when variables.variables.length == 1 =>
        variables.variables.first.initializer,
      _ => null,
    };
    return held == null ? '' : _textOf(held);
  }

  /// Whether [target] names the host's map of scripted answers however the host is reached: the
  /// map under its own name, beside its host, further along a property chain, in a cascade's own
  /// section, and any of these read null-aware.
  static bool _isHandlers(Expression? target) => switch (target) {
    SimpleIdentifier(:final name) => name == 'handlers',
    PrefixedIdentifier(:final identifier) => identifier.name == 'handlers',
    PropertyAccess(:final propertyName) => propertyName.name == 'handlers',
    _ => false,
  };

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    called.add(node.name);
    names |= _bridgeNames.contains(node.name);
    answers |= _answering.contains(node.name) && !_isHandedToAHost(node);
    // A preview's report is built wherever its message's name, or the failure envelope's, stands
    // as a thing of its own: the name a call runs under, one a member is read off, a tear-off
    // handed over, each of these through an import prefix as well. A type kept as a type builds
    // nothing, and the analyzer holds a type's name off the identifiers this walk visits; a name
    // beside a field says a field of that name was read, and a name in a doc comment points at
    // what to read up, neither of them a report made.
    previews |=
        _previewReports.contains(node.name) &&
        !_readsAMember(node) &&
        !_insideADocComment(node);
    // The preview's report stream slipped into a call under whatever name it is given there: a
    // bridge so started hears its reports as the native side sends them, which stands in too.
    previews |= switch (node.parent) {
      NamedArgument() => node.name == 'previewEvents',
      _ => false,
    };
  }

  /// Whether [node] names a member read off something rather than a report: `report.PreviewMessage`
  /// reads a member of that name, and only `bridge.PreviewMessage`, the prefix this source
  /// imported, builds a report through it.
  bool _readsAMember(SimpleIdentifier node) => switch (node.parent) {
    PropertyAccess(:final propertyName) => propertyName == node,
    // A constructor named in the message's own definition names the definition, never a report.
    ConstructorDeclaration() => true,
    PrefixedIdentifier(:final prefix, :final identifier) =>
      identifier == node && !prefixes.contains(prefix.name),
    _ => false,
  };

  /// Whether [node] sits in a doc comment, where `[PreviewMessage]` and [bridge.PreviewEventMessage]
  /// say which names to read up, never a report built.
  static bool _insideADocComment(SimpleIdentifier node) {
    for (AstNode? outer = node.parent; outer != null; outer = outer.parent) {
      if (outer is Comment) return true;
      if (outer is CompilationUnit) return false;
    }
    return false;
  }

  /// Whether [name] is the messenger's setter handed whole to a host's `install`, which is how every test stands the
  /// one host in.
  bool _isHandedToAHost(SimpleIdentifier name) {
    final access = name.parent;
    final arguments = switch (access) {
      PropertyAccess() || PrefixedIdentifier() => access!.parent,
      _ => null,
    };
    return arguments is ArgumentList &&
        arguments.arguments.length == 1 &&
        switch (arguments.parent) {
          MethodInvocation(:final methodName) => methodName.name == 'install',
          _ => false,
        };
  }
}
