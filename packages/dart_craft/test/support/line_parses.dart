// The second parses of an `mcp` line that the tests hand the decode helper and `mcpJson`. Each is a top-level
// function: with a long line the second parse crosses to another isolate, and may capture nothing.

import 'dart:convert';

/// The text a line's envelope holds under `text`.
Object? textOf(Object? line) => (line! as Map<Object?, Object?>)['text'];

/// The JSON that text is, read: a `FormatException` when it is none.
Object? innerJsonOf(Object? line) => jsonDecode(textOf(line)! as String);
