import 'dart:convert';

/// A number written as short as it can be: up to two decimals, or four for one below 1, as a part
/// of a colour is, with none left that is zero.
String shortNumber(num value) {
  final String fixed = value.toStringAsFixed(value.abs() < 1 ? 4 : 2);
  // A number too large for decimals is written with an exponent, whose zeros are its own.
  final String short = fixed.contains('.') && !fixed.contains('e')
      ? fixed.replaceFirst(RegExp(r'\.?0+$'), '')
      : fixed;
  return short == '-0' ? '0' : short;
}

/// The value of a property in a few characters, for a place that only shows it: a number and a list
/// of numbers as [shortNumber] writes them, and anything else as the engine holds it.
String valueWords(Object? value) => switch (value) {
  null => 'none',
  final num number => shortNumber(number),
  final List<Object?> parts =>
    parts
        .map((Object? part) => part is num ? shortNumber(part) : '$part')
        .join(', '),
  final String text => text,
  _ => jsonEncode(value),
};
