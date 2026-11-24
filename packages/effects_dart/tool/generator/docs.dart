/// How the engine's own sentences become a Dart doc comment: one rule for
/// what a doc comment cannot hold as it stands, and the lines it is written in.
library;

/// The lines of the doc comment that holds [text], each as written after `///`.
///
/// Text is escaped by [escapeDoc] and split at its line breaks, and an empty
/// line is a blank doc line, so a break in the engine's text never ends the
/// comment. No line carries trailing white space, which `dart format` leaves
/// alone and a diff would show.
List<String> docLines(String text) => <String>[
  for (final String line in escapedLines(text))
    line.isEmpty ? '///' : '/// $line',
];

/// The lines of [text] escaped by [escapeDoc], without trailing white space,
/// for a caller that puts a label before the first.
List<String> escapedLines(String text) => <String>[
  for (final String line in escapeDoc(text).split(_lineBreak)) line.trimRight(),
];

final RegExp _lineBreak = RegExp(r'\r\n|\n|\r');

/// [text] as the body of a Dart doc comment, changed only where one cannot
/// hold it: outside a code span, `[` and `]` would make a reference that
/// `dart doc` and the analyzer then fail to resolve, `<` would be read as
/// HTML, and a backslash would escape what follows it. Each takes a backslash
/// before it, which Markdown reads as the character itself.
///
/// A code span, the text between a run of backticks and the next run of as
/// many, is left as written: its text is shown literally and makes no
/// reference. A run with no closing run is plain text.
String escapeDoc(String text) {
  final StringBuffer out = StringBuffer();
  int at = 0;
  while (at < text.length) {
    final int open = text.indexOf('`', at);
    if (open < 0) {
      out.write(_escapeOutsideSpan(text.substring(at)));
      break;
    }
    final int width = _runLength(text, open);
    final int close = _closingRun(text, open + width, width);
    if (close < 0) {
      out.write(_escapeOutsideSpan(text.substring(at, open + width)));
      at = open + width;
      continue;
    }
    out
      ..write(_escapeOutsideSpan(text.substring(at, open)))
      ..write(text.substring(open, close + width));
    at = close + width;
  }
  return out.toString();
}

/// How many backticks run on from [start], which holds one.
int _runLength(String text, int start) {
  int end = start;
  while (end < text.length && text[end] == '`') {
    end++;
  }
  return end - start;
}

/// Where the next run of exactly [width] backticks begins at or after [from],
/// or -1 when there is none.
int _closingRun(String text, int from, int width) {
  int at = text.indexOf('`', from);
  while (at >= 0) {
    final int run = _runLength(text, at);
    if (run == width) return at;
    at = text.indexOf('`', at + run);
  }
  return -1;
}

String _escapeOutsideSpan(String text) => text.replaceAllMapped(
  RegExp(r'[\\\[\]<]'),
  (Match match) => '\\${match[0]}',
);
