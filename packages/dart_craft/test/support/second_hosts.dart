// What makes a source a second stand-in for the native side of the bridge, read from the source as the analyzer parses
// it: a name written in parts is read as the one text it makes, and a comment is no code.

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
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

/// What a source holds of a stand-in for the bridge: whether it writes a channel's name, names the bridge in that way
/// or another, and answers a channel; and every name it uses, apart from what it hides of another library.
typedef SourceRead = ({
  bool writesAChannel,
  bool namesTheBridge,
  bool answersAChannel,
  Set<String> called,
});

/// What [source] holds of a stand-in for the bridge.
SourceRead readOf(String source) {
  final reader = _Reader();
  parseString(content: source, throwIfDiagnostics: false).unit.accept(reader);
  return (
    writesAChannel: reader.writes,
    namesTheBridge: reader.writes || reader.names,
    answersAChannel: reader.answers,
    called: reader.called,
  );
}

final class _Reader extends RecursiveAstVisitor<void> {
  bool writes = false;
  bool names = false;
  bool answers = false;
  final Set<String> called = {};

  /// The text [expression] makes, with what the program puts into it left out.
  static String _textOf(Expression expression) => switch (expression) {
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

  @override
  void visitHideCombinator(HideCombinator node) {}

  @override
  void visitNamedArgument(NamedArgument node) {
    answers |= _answering.contains(node.name.lexeme);
    super.visitNamedArgument(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    called.add(node.name);
    names |= _bridgeNames.contains(node.name);
    answers |= _answering.contains(node.name) && !_isHandedToAHost(node);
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
