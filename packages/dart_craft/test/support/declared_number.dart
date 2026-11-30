// Reads a constant a native file declares, so a test holds it to the number Dart states.

/// The number the one line `<declaration> = <a product of plain numbers>` of [source] holds, or `null` unless exactly
/// one line reads so. The form is fixed so that any other way of writing the constant, a shift, a hexadecimal, a name,
/// a trailing comment or a second declaration, fails the comparison rather than being half understood; a comment
/// cannot pass for the constant, since the declaration has to begin its line.
int? declaredNumber(String source, String declaration) {
  final found = RegExp(
    '^${RegExp.escape(declaration)} = ([0-9]+(?: \\* [0-9]+)*)\$',
    multiLine: true,
  ).allMatches(source).toList();
  if (found.length != 1) return null;
  return found.single
      .group(1)!
      .split(' * ')
      .map(int.parse)
      .fold<int>(1, (product, factor) => product * factor);
}
