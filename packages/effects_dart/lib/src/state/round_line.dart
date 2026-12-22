// The one writer and the one reader of a round's line: a JSON-RPC batch of tool calls, and the
// batch of results the engine answers it with; and the one reader of the tools a line of the MCP
// transport calls.

import 'package:dart_craft/dart_craft.dart';

import '../reply_shape.dart';
import 'reply_value.dart';

/// The call a line goes through, as a failure names it: the engine's `mcp`, the door of the MCP
/// transport, which is no method of the engine's method table.
const String mcpCall = 'mcp';

// `tools/call` is the MCP transport's own name for a call of a tool, and the keys a call is written
// under are JSON-RPC's: the protocol's words and not the engine's, so no generated constant holds
// them, and they are written here, once, for the writer of a round's line and the reader of the
// tools a line calls.
const String _toolsCall = 'tools/call';
const String _methodKey = 'method';
const String _paramsKey = 'params';
const String _nameKey = 'name';

/// One call of a line: the tool it calls and the arguments it calls it with.
final class ToolCall {
  /// The call of [tool] with [arguments].
  const ToolCall(this.tool, this.arguments);

  /// The tool's name, as the engine gives it.
  final String tool;

  /// The tool's arguments, as JSON.
  final Map<String, Object?> arguments;
}

/// What the engine answered one call of a line with.
sealed class ToolAnswer {
  /// An answer of one of the two kinds.
  const ToolAnswer();
}

/// The text a tool answered: JSON, written as text inside the line.
final class ToolText extends ToolAnswer {
  /// The answer [text].
  const ToolText(this.text);

  /// What the tool answered, still as text.
  final String text;
}

/// A call that was not answered with a result.
final class ToolRefusal extends ToolAnswer {
  /// The refusal [failure].
  const ToolRefusal(this.failure, {this.byTool = false});

  /// Why there is no result, as a typed error that names the tool.
  final CraftException failure;

  /// Whether the tool itself answered that it failed, in the engine's words, rather than the line
  /// being unreadable or the call itself refused.
  final bool byTool;
}

/// The id a line gives its call at [index], which the reply gives back with that call's answer.
int _idOf(int index) => index + 1;

/// The line that makes [calls] in order, as one JSON-RPC batch: the JSON a transport is handed,
/// which writes it.
List<Object?> roundMessage(List<ToolCall> calls) => <Object?>[
  for (int index = 0; index < calls.length; index++)
    <String, Object?>{
      'jsonrpc': '2.0',
      'id': _idOf(index),
      _methodKey: _toolsCall,
      _paramsKey: <String, Object?>{
        _nameKey: calls[index].tool,
        'arguments': calls[index].arguments,
      },
    },
];

/// The tools [message] calls, a message of the MCP transport as JSON, one call or a batch of them:
/// the name of each, in order. `null` where the message is anything else, or holds anything else:
/// a batch that is empty, a call of another method, a call that names no tool.
List<String>? toolsCalledBy(Object? message) {
  final List<Object?> calls = message is List<Object?>
      ? message
      : <Object?>[message];
  final List<String> tools = <String>[];
  for (final Object? call in calls) {
    if (call case {
      _methodKey: _toolsCall,
      _paramsKey: {_nameKey: final String tool},
    }) {
      tools.add(tool);
    } else {
      return null;
    }
  }
  return tools.isEmpty ? null : tools;
}

/// What [reply], the decoded line the engine answered [calls] with, holds for each call, in the
/// calls' order.
///
/// A call the reply does not answer, or answers in a shape that cannot be read, is a
/// [ToolRefusal] naming the tool and the field. Throws an [InternalErrorException] when the reply
/// is no batch at all.
List<ToolAnswer> readRoundReply(Object? reply, List<ToolCall> calls) {
  if (reply is! List<Object?>) {
    throw answeredBadly(mcpCall, reply, 'a list');
  }
  final Map<Object?, Object?> byId = <Object?, Object?>{
    for (final Object? answer in reply)
      if (asJsonObject(answer) case final Map<String, Object?> object)
        object['id']: object,
  };
  return <ToolAnswer>[
    for (int index = 0; index < calls.length; index++)
      _answerTo(calls[index].tool, byId[_idOf(index)] ?? absentFromReply),
  ];
}

/// What [answer], the reply's entry for a call of [tool], holds.
ToolAnswer _answerTo(String tool, Object? answer) {
  try {
    final ReplyValue entry = ReplyValue(tool, answer);
    if (identical(answer, absentFromReply)) {
      throw answeredBadly(tool, answer, 'an answer');
    }
    final ReplyValue? refused = entry.optional('error');
    if (refused != null) {
      final String words =
          '`$tool`: the engine refused the call: ${refused['message'].text}';
      return ToolRefusal(InternalErrorException(words, message: words));
    }
    final ReplyValue result = entry['result'];
    final String text = result['content']
        .each((ReplyValue content) => content)
        .firstOrAbsent(tool)['text']
        .text;
    if (result['isError'].flag) {
      return ToolRefusal(
        CommandFailedException(tool, text, message: '$tool: $text'),
        byTool: true,
      );
    }
    return ToolText(text);
  } on CraftException catch (failure) {
    return ToolRefusal(failure);
  }
}

extension on List<ReplyValue> {
  /// The first content of a result, or what stands for one a result of [tool] does not hold.
  ReplyValue firstOrAbsent(String tool) =>
      isEmpty ? ReplyValue(tool, absentFromReply, 'result.content[0]') : first;
}

/// The failure of [read], a tool that answered text that should have been JSON and is not, in the
/// words of what the decoder said.
///
/// A line that is not JSON as a whole never reaches a reader of this package: the transport decodes
/// it, and fails with words of its own.
InternalErrorException notJson(FormatException error, String read) {
  final String words =
      '`$read`: the engine answered with text that is not JSON: ${error.message}';
  return InternalErrorException(words, message: words);
}
