// Reads of a doc comment the tests agree on, each by the tool that owns the reading: what a reader is shown
// of it, by the Markdown package `dart doc` renders with, and what the analyzer takes for a reference in it.

import 'dart:convert';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:markdown/markdown.dart' as md;

/// The words a reader is shown for the doc comment text [escaped], as the Markdown package reads it.
///
/// A code span is shown without its backticks and white space runs as one space, so the words are given
/// without either; [wordsOf] gives the engine's own words the same way, for the two to be compared.
String wordsShown(String escaped) => _plain(
  md.Document(extensionSet: md.ExtensionSet.gitHubFlavored)
      .parse(escaped)
      .map((md.Node node) => node.textContent)
      .join(' '),
);

/// The engine's [text] as [wordsShown] gives the words of a doc comment that shows it unchanged.
String wordsOf(String text) => _plain(asMarkdownGives(text));

/// [text] as the Markdown package gives the text of what it read: as HTML writes it, which
/// `dart:convert` writes the same.
String asMarkdownGives(String text) =>
    const HtmlEscape(HtmlEscapeMode(escapeLtGt: true, escapeQuot: true))
        .convert(text);

String _plain(String words) =>
    words.replaceAll('`', '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// The references the analyzer finds in the doc comment of a class that holds [lines].
List<String> referencesIn(List<String> lines) {
  final CompilationUnit unit = parseString(
    content: '${lines.join('\n')}\nclass C {}\n',
  ).unit;
  final Comment comment =
      (unit.declarations.single as ClassDeclaration).documentationComment!;
  return <String>[
    for (final CommentReference reference in comment.references)
      reference.expression.toSource(),
  ];
}
