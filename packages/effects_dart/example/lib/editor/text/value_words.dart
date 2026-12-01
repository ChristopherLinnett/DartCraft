// What the engine answers a value is, said back as it is answered: the words it keeps where it keeps
// text, where it counts, and where it gives the parts of a colour, and what is shown of a value that
// is none of these.

/// The text the engine answers in [value], or `null` where it answers no text.
String? textOf(Object? value) => value is String ? value : null;

/// What the engine counts in [value], written as it counts it, or `null` where it answers no number.
String? numberOf(Object? value) => value is num ? '$value' : null;

/// The colour the engine answers in [value] as the digits it reads a colour from: three parts or
/// four, the fourth its alpha, each between nothing and everything. An alpha of everything is the
/// one six digits stand for, and is left out.
///
/// It is `null` where the value is no such list, and where a part lies outside that range, as a
/// colour brighter than white has one: no digits write it.
String? colourOf(Object? value) {
  if (value is! List<Object?> || value.length < 3 || value.length > 4) {
    return null;
  }
  final StringBuffer digits = StringBuffer('#');
  for (final (int at, Object? part) in value.indexed) {
    if (part is! num || !(part >= 0 && part <= 1)) return null;
    if (at == 3 && part == 1) continue;
    digits.write((part * 255).round().toRadixString(16).padLeft(2, '0'));
  }
  return '$digits';
}

/// What the engine answers, in words, for a value shown as it is answered rather than filled in.
String valueWords(Object? value) => switch (value) {
  null => 'nothing yet',
  final Object other => '$other',
};
