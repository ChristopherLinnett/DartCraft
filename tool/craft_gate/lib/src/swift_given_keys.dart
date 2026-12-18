/// The keys a Swift function hands `given(` in a dictionary literal, as the
/// Swift compiler's own parse of the file gives them: `xcrun swiftc
/// -dump-parse`, which parses one file by its syntax alone, needs no module
/// the file imports and writes nothing. The reading below is of that tree,
/// which the compiler prints one node to a line, indented two spaces below
/// its parent; no Swift source is read here.
library;

import 'dart:io';

import 'shell.dart';

/// What [givenKeysIn] answers: the keys, and why they are not known.
typedef GivenKeys = ({Set<String>? keys, String? problem});

/// The string keys of the dictionary literal that the function [function] of
/// [file] hands to its one call of `given(`, read from the compiler's parse
/// run in [directory]; arguments after the dictionary, such as `over:`, are
/// no key of it. Where the keys cannot be told, the words that say why:
/// the compiler does not run or fails, the file declares no function of that
/// name or more than one, the function calls `given(` not exactly once, or
/// the call's first argument is not a dictionary literal of string keys.
Future<GivenKeys> givenKeysIn(
  Shell shell,
  File file,
  String function,
  Directory directory,
) async {
  final RunResult dump;
  try {
    dump = await shell.capture('xcrun', [
      'swiftc',
      '-dump-parse',
      file.path,
    ], directory: directory);
  } on ProcessException catch (error) {
    return _unknown('xcrun swiftc did not start: ${error.message}');
  }
  if (dump.exitCode != 0) {
    return _unknown(
      'xcrun swiftc -dump-parse of ${file.path} ended with ${dump.exitCode}: '
      '${dump.stderr}',
    );
  }
  return keysOfGiven(dump.stdout, function);
}

GivenKeys _unknown(String problem) => (keys: null, problem: problem);

/// The keys [givenKeysIn] reads from [dump], what `swiftc -dump-parse`
/// printed of one file.
GivenKeys keysOfGiven(String dump, String function) {
  final root = _Node('', []);
  final open = <(int, _Node)>[(-1, root)];
  for (final line in dump.split('\n')) {
    final text = line.trimLeft();
    // A line that is no node continues the text of the one before it.
    if (!text.startsWith('(')) continue;
    final depth = line.length - text.length;
    while (open.last.$1 >= depth) {
      open.removeLast();
    }
    final node = _Node(text, []);
    open.last.$2.children.add(node);
    open.add((depth, node));
  }

  final declared = [
    for (final node in root.descendants)
      if (node.kind == 'func_decl' && node.functionBase == function) node,
  ];
  if (declared.length != 1) {
    return _unknown(
      'the parent\'s Swift declares ${declared.length} functions named '
      '`$function`, and the keys are read of exactly one',
    );
  }
  final calls = [
    for (final node in declared.single.descendants)
      if (node.kind == 'call_expr' && node.calls('given')) node,
  ];
  if (calls.length != 1) {
    return _unknown(
      '`$function` calls `given(` ${calls.length} times, and the keys are '
      'read of exactly one call',
    );
  }
  final arguments = calls.single.children
      .where((node) => node.kind == 'argument_list')
      .expand((list) => list.children)
      .toList();
  final dictionary = arguments.firstOrNull?.children.singleOrNull;
  if (dictionary == null || dictionary.kind != 'dictionary_expr') {
    return _unknown(
      'the first argument of the `given(` of `$function` is not a dictionary '
      'literal',
    );
  }
  final keys = <String>{};
  for (final pair in dictionary.children) {
    final key = pair.kind == 'tuple_expr' ? pair.children.firstOrNull : null;
    final value = key?.kind == 'string_literal_expr' ? key!.stringValue : null;
    if (value == null) {
      return _unknown(
        'a key of the dictionary `$function` hands `given(` is no plain '
        'string literal: ${pair.text}',
      );
    }
    keys.add(value);
  }
  return (keys: keys, problem: null);
}

/// One node of the compiler's tree, the text of its line, and what is
/// indented below it.
final class _Node {
  _Node(this.text, this.children);

  final String text;
  final List<_Node> children;

  /// What kind of node it is: the word after the opening bracket, and after
  /// the `label=` the compiler puts before it on a child it names
  /// (`processed_init=call_expr`, `expression=`, `result=`, `conditions=`).
  String get kind {
    final word = text.substring(1).split(RegExp(r'[ )]')).first;
    return word.substring(word.lastIndexOf('=') + 1);
  }

  /// This node's descendants, in the order the file holds them. The compiler
  /// prints the initializer of a `let` twice, as its `original_init` and as
  /// its `processed_init`; only the second is read, so a call in it is met
  /// once.
  Iterable<_Node> get descendants sync* {
    for (final child in children) {
      if (child.text.startsWith('(original_init=')) continue;
      yield child;
      yield* child.descendants;
    }
  }

  /// The name a function declaration gives itself without its argument
  /// labels: the compiler prints `frame(comp:at:)` for `frame`.
  String? get functionBase {
    return RegExp(r'\] "([^"(]*)[^"]*"').firstMatch(text)?.group(1);
  }

  /// Whether this call's callee is the plain name [name].
  bool calls(String name) {
    final callee = children.firstOrNull;
    return callee != null &&
        callee.kind == 'unresolved_decl_ref_expr' &&
        callee.text.contains(' name="$name" ');
  }

  /// The value of a string literal node, null where the compiler writes it
  /// with an escape: a key with one is no name this reads.
  String? get stringValue {
    return RegExp(r' value="([^"\\]*)" ').firstMatch(text)?.group(1);
  }
}
