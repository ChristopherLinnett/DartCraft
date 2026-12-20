// The shape of an engine's reply, and how a live reply is held to the recorded ones. A shape is
// every field path a reply holds, each with the kinds of value found there, so that two replies of
// one read are compared by what they are made of and never by their values: the ids, the paths of
// a saved file, the times and the names of a run are different in every run of an engine.
//
// This library is shared by the gate's test of the recordings (`test/state/`) and by the
// integration tests that hold the recordings to a real engine, and it imports nothing of the
// package, so that all of them can read it.

import 'dart:convert';

/// The kind of [value]: the word a shape holds for it. A whole number and a fraction are both a
/// `number`: a shape says what a reply is made of, never how the engine wrote a number of it.
String kindOf(Object? value) => switch (value) {
  null => 'null',
  bool() => 'bool',
  num() => 'number',
  String() => 'text',
  List<Object?>() => 'list',
  Map<String, Object?>() => 'object',
  _ => 'other',
};

/// The path of the field [key] of the object at [path]. An id used as a key of an object is `{id}`,
/// since the ids are different in every run, and a property tree's groups inside groups are one
/// path, since how deep a tree is read is the read's own choice: `properties.children[].value`
/// is a value at any depth.
String fieldPath(String path, String key) {
  final String name = int.tryParse(key) == null ? key : '{id}';
  if (name == 'children' && path.endsWith('children[]')) {
    return path.substring(0, path.length - 2);
  }
  return path.isEmpty ? name : '$path.$name';
}

/// The path of an item of the list at [path].
String itemPath(String path) => '$path[]';

/// Whether [path] names no field: an item of a list, or an entry of an object keyed by ids. A
/// reply may hold none of them, and so no read is held to find one.
bool isEntryPath(String path) => path.endsWith('[]') || path.endsWith('{id}');

/// The word a shape of values holds for [value], where a comparison holds what a field says and not
/// only what it is made of, as a refusal's kind and words are held: an object or a list by its
/// kind, since its fields are held one by one, and any other value as JSON writes it.
String valueWord(Object? value) => switch (value) {
  Map<String, Object?>() || List<Object?>() => kindOf(value),
  _ => jsonEncode(value),
};

/// Every field path of [json], with the words [word] gives the values the paths held: their kinds,
/// unless another word is asked for.
Map<String, Set<String>> shapeOf(
  Object? json, {
  String Function(Object? value) word = kindOf,
}) {
  final Map<String, Set<String>> shape = <String, Set<String>>{};
  void walk(Object? value, String path) {
    shape.putIfAbsent(path, () => <String>{}).add(word(value));
    switch (value) {
      case final Map<String, Object?> object:
        for (final MapEntry<String, Object?> field in object.entries) {
          walk(field.value, fieldPath(path, field.key));
        }
      case final List<Object?> list:
        for (final Object? item in list) {
          walk(item, itemPath(path));
        }
      default:
    }
  }

  walk(json, '');
  shape.remove('');
  return shape;
}

/// One field a read of the state layer reads, as the recordings hold it.
final class ReadField {
  /// A field that is [required] by its read, or only read when the reply holds it, that the
  /// recordings found as one of [kinds], and that the recording of the scene holds when [inScene].
  const ReadField({
    required this.required,
    required this.kinds,
    this.inScene = false,
  });

  /// Whether the read refuses a reply that lacks the field.
  final bool required;

  /// The kinds of value the recordings held there.
  final Set<String> kinds;

  /// Whether the recording of the scene the integration test makes holds the field, so that a
  /// real engine sent the same lines must answer it too.
  final bool inScene;
}

/// The path of the object or the entry [path] is a field of, or empty for a field of the reply
/// itself.
String parentOf(String path) {
  final int dot = path.lastIndexOf('.');
  return dot < 0 ? '' : path.substring(0, dot);
}

/// How [live], the shape of a reply a real engine gave, differs from [recorded], the fields a
/// read reads from the recordings, each as a line that names the field. Empty when the live reply
/// holds what the recordings did.
///
/// A field is looked for only where the live reply holds an object for it to be a field of: a
/// reply with no layer has no field of a layer to lack, and a layer whose matte is `null` no field
/// of a matte. A field that is read only when present may be absent. Whatever kind the field is
/// found as, `null` too, the recordings must have held it there: a number that came to be text is
/// a difference even beside a `null`, so what the recordings show of a field is what is allowed of
/// it.
List<String> shapeDifferences(
  Map<String, Set<String>> live,
  Map<String, ReadField> recorded,
) {
  final List<String> differences = <String>[];
  recorded.forEach((String path, ReadField field) {
    final String parent = parentOf(path);
    if (parent.isNotEmpty && !(live[parent]?.contains('object') ?? false)) {
      return;
    }
    final Set<String>? found = live[path];
    if (found == null) {
      if (field.required) {
        differences.add('`$path` is missing');
      }
      return;
    }
    if (!field.kinds.containsAll(found)) {
      differences.add(
        '`$path` is ${found.toList()..sort()} where the recordings hold '
        '${field.kinds.toList()..sort()}',
      );
    }
  });
  return differences;
}

/// How [live], the reply a real engine gave a call, differs in what it is made of from [recorded],
/// the reply the recordings hold for the same call, which a stand-in answers it with, as lines that
/// each name what differs: the reply itself first, when it is of another kind (a number against
/// `null`, an object against text), since a shape holds the fields of a reply and not the reply;
/// then each field one of them holds and the other does not, and each field found as other kinds.
/// Empty when the two are of one kind and made of the same fields, each of the same kinds, whatever
/// their values.
///
/// With [word] [valueWord], each field is held to what it says too, so two values differ where
/// their fields do, to the letter.
List<String> shapeMismatches(
  Object? recorded,
  Object? live, {
  String Function(Object? value) word = kindOf,
}) {
  List<String> sorted(Set<String> kinds) => kinds.toList()..sort();
  final List<String> mismatches = <String>[
    if (word(live) != word(recorded))
      'the reply is ${word(live)} where the recording holds ${word(recorded)}',
  ];
  final Map<String, Set<String>> recordedShape = shapeOf(recorded, word: word);
  final Map<String, Set<String>> liveShape = shapeOf(live, word: word);
  for (final String path in <String>{
    ...recordedShape.keys,
    ...liveShape.keys,
  }.toList()..sort()) {
    final Set<String>? was = recordedShape[path];
    final Set<String>? found = liveShape[path];
    if (found == null) {
      mismatches.add('`$path` is missing');
    } else if (was == null) {
      mismatches.add('`$path` is not in the recording');
    } else if (was.length != found.length || !was.containsAll(found)) {
      mismatches.add(
        '`$path` is ${sorted(found)} where the recording holds ${sorted(was)}',
      );
    }
  }
  return mismatches;
}

/// The fields of [recorded] the recording of the scene holds and [seen], every path the replies of
/// a real engine sent the same lines held, does not: what that engine never answered, so that
/// nothing above could have held it.
List<String> sceneFieldsNotSeen(
  Set<String> seen,
  Map<String, ReadField> recorded,
) => <String>[
  for (final MapEntry<String, ReadField> field in recorded.entries)
    if (field.value.inScene && !seen.contains(field.key)) field.key,
];

/// The word a line of the recorded reads ends in for a field the recording of the scene holds.
const String sceneWord = 'scene';

/// The fields each read reads, by the name of the read, as the text of `recorded_reads.dart` holds
/// them: a line for each field, `<read> <path> <required|optional> <kind>|<kind> <scene|other>`.
Map<String, Map<String, ReadField>> parseReadFields(String text) {
  final Map<String, Map<String, ReadField>> reads =
      <String, Map<String, ReadField>>{};
  for (final String line in text.split('\n')) {
    if (line.trim().isEmpty) {
      continue;
    }
    final List<String> parts = line.split(' ');
    if (parts.length != 5) {
      throw FormatException(
        'a line of the recorded reads is not five words',
        line,
      );
    }
    reads.putIfAbsent(
      parts[0],
      () => <String, ReadField>{},
    )[parts[1]] = ReadField(
      required: parts[2] == 'required',
      kinds: parts[3].split('|').toSet(),
      inScene: parts[4] == sceneWord,
    );
  }
  return reads;
}

/// [reads] as the text [parseReadFields] reads, in a fixed order.
String renderReadFields(Map<String, Map<String, ReadField>> reads) {
  final StringBuffer text = StringBuffer();
  for (final String read in reads.keys.toList()..sort()) {
    final Map<String, ReadField> fields = reads[read]!;
    for (final String path in fields.keys.toList()..sort()) {
      final ReadField field = fields[path]!;
      text.writeln(
        '$read $path ${field.required ? 'required' : 'optional'} '
        '${(field.kinds.toList()..sort()).join('|')} '
        '${field.inScene ? sceneWord : 'other'}',
      );
    }
  }
  return text.toString();
}
