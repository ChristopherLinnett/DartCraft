// What the check that hand-written code names no command or tool reads: the string literals a Dart source
// holds, and which of the engine's names a string can hold only to name the engine's own.

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// Every string literal of [source], as the text it holds: the parts of an interpolated one, one by one, and
/// literals written side by side both apart and as the one string the language joins them into.
Set<String> literalsIn(String source) {
  final _Literals literals = _Literals();
  parseString(content: source).unit.accept(literals);
  return literals.found;
}

/// Whether [name], a tool's, a command's or a method's of the method table, is one plain word: lower-case
/// letters and digits with nothing joining them.
///
/// Such a name is a word of the language too, which honest code holds for something else: a reply's key, a
/// label, a word of an app's own. A string equal to it names nothing by being so, and no reading of the text
/// tells the two apart. Every other name carries a mark no plain word has, the dot of a command id or of a
/// method, the underscore that joins a tool's words or the capital that begins a method's next word, and a
/// string equal to it can be nothing but that command, tool or method.
bool isPlainWord(String name) => _plainWord.hasMatch(name);

final RegExp _plainWord = RegExp(r'^[a-z][a-z0-9]*$');

/// Those of [names], the engine's tools, command ids and methods, that a string literal fails the check by
/// being equal to: all but the plain words ([isPlainWord]), which are left to review.
Set<String> unmistakableNames(Iterable<String> names) => <String>{
  for (final String name in names)
    if (!isPlainWord(name)) name,
};

final class _Literals extends RecursiveAstVisitor<void> {
  final Set<String> found = <String>{};

  @override
  void visitSimpleStringLiteral(SimpleStringLiteral node) {
    found.add(node.value);
    super.visitSimpleStringLiteral(node);
  }

  @override
  void visitAdjacentStrings(AdjacentStrings node) {
    final String? joined = node.stringValue;
    if (joined != null) found.add(joined);
    super.visitAdjacentStrings(node);
  }

  @override
  void visitInterpolationString(InterpolationString node) {
    found.add(node.value);
    super.visitInterpolationString(node);
  }
}
