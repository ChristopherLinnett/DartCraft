// What the engine answers a value is, said back as it is answered: the words it keeps where it keeps
// text, where it counts, and where it gives the parts of a colour, and what is shown of a value that
// is none of these.

/// The text the engine answers in [value], or `null` where it answers no text.
String? textOf(Object? value) => value is String ? value : null;

/// What the engine counts in [value], written as it counts it, or `null` where it answers no number.
String? numberOf(Object? value) => value is num ? '$value' : null;

/// The colour the engine answers in [value] as the digits it writes a colour with, or `null` where
/// its value is not a colour as the engine gives one: three or four numbers, each the part of a
/// colour, the last its alpha when it gives one.
String? colourOf(Object? value) {
  if (value case final List<Object?> parts when parts.length >= 3) {
    final List<String> digits = <String>[];
    for (final Object? part in parts.take(3)) {
      if (part is! num) return null;
      digits.add(_twoDigitsOf(part));
    }
    return '#${digits.join()}';
  }
  return null;
}

/// What the engine answers, in words, for a value shown as it is answered rather than filled in.
String valueWords(Object? value) => switch (value) {
  null => 'nothing yet',
  final Object other => '$other',
};

/// The part of a colour as the engine counts it, written as two digits: it gives a part either as
/// how much of it there is, between nothing and everything, or as a count of them.
String _twoDigitsOf(num part) => (part is int ? part : (part * 255).round())
    .toRadixString(16)
    .padLeft(2, '0');
