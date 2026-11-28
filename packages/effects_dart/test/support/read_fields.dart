// The fields the state layer reads, asked of the parsers themselves. No test lists a field: a
// field is read when giving it another name in a recorded reply makes its read refuse the reply or
// make another value of it, so the parser stays the one place that names a field, and a field a
// parser comes to read is pinned the moment a recording holds it.

import 'dart:convert';
import 'dart:io';

import 'package:dart_craft/dart_craft.dart';
import 'package:effects_dart/src/generated/engine_tools.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_value.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../example/integration_test/reply_shapes.dart';
import 'read_table.dart';
import 'recorded_engine.dart';
import 'recorded_session.dart';

/// The recorded session whose scene the integration test makes on a real engine.
const String sceneSession = 'st4.scene';

/// One reply the recordings hold of a read: [where] it is, the [read] that answers it, the JSON it
/// holds, whether a recorded session holds it, which a move of the pin to another engine records
/// again, and whether it is of the session a real engine is sent again.
typedef RecordedReply = ({
  String where,
  DocumentRead<Object> read,
  Object? json,
  bool inSession,
  bool inScene,
});

/// The index of the recordings, as JSON.
Object? recordingsIndex() =>
    jsonDecode(File('$fixtures/index.json').readAsStringSync());

/// Every reply the recordings hold of a read the state layer makes: the single replies the index
/// lists and every read of a recorded session, a refusal left out.
List<RecordedReply> recordedReplies() {
  final List<RecordedReply> replies = <RecordedReply>[];
  final Object? index = recordingsIndex();
  for (final Object? entry
      in (index! as Map<String, Object?>)['replies']! as List<Object?>) {
    final Map<String, Object?> fields = entry! as Map<String, Object?>;
    final String file = fields['file']! as String;
    final String text = File('$fixtures/$file').readAsStringSync();
    switch (fields['call']) {
      case {
        'mcp': {
          'name': final String tool,
          'arguments': final Object? arguments,
        },
      }:
        final DocumentRead<Object>? read = readOf(
          tool,
          arguments is Map<String, Object?> ? arguments['id'] : null,
        );
        final bool refused = switch (jsonDecode(text)) {
          {'result': {'isError': true}} => true,
          _ => false,
        };
        if (read != null && !refused) {
          replies.add((
            where: file,
            read: read,
            json: jsonDecode(textOf(text)),
            inSession: false,
            inScene: false,
          ));
        }
      case {'exec': {'command': final String command}}:
        final DocumentRead<Object>? read = readOf(
          EngineTools.commandRun,
          command,
        );
        if (read != null) {
          replies.add((
            where: file,
            read: read,
            json: jsonDecode(text),
            inSession: false,
            inScene: false,
          ));
        }
      default:
    }
  }
  for (final Object? entry
      in (index as Map<String, Object?>)['sessions']! as List<Object?>) {
    final String name = (entry! as Map<String, Object?>)['name']! as String;
    final RecordedSession session = RecordedSession(name);
    for (final String caseName in session.cases) {
      session.open(caseName);
      for (final SessionLine line in session.lines) {
        if (!line.isRead || line.isRefusal) {
          continue;
        }
        final DocumentRead<Object>? read = readOf(
          line.tool,
          line.arguments['id'],
        );
        if (read != null) {
          replies.add((
            where: '$name.replies.jsonl, line ${line.number}',
            read: read,
            json: jsonDecode(line.text),
            inSession: true,
            inScene: name == sceneSession,
          ));
        }
      }
    }
  }
  return replies;
}

/// What [read] makes of [json], as the values the slices hold: asked first whose reply it is, as a
/// round asks, since that reads a field too.
Object? parsed(DocumentRead<Object> read, Object? json) {
  final ReplyValue reply = ReplyValue(read.tool, json);
  read.answersAnotherLayer(reply);
  return valuesOf(read.parse(reply));
}

/// [json] with the field at [path] given another name wherever it is, as an engine that renamed
/// the field would write the reply.
Object? renamedAt(Object? json, String path) {
  Object? rename(Object? value, String at) => switch (value) {
    final Map<String, Object?> object => <String, Object?>{
      for (final MapEntry<String, Object?> field in object.entries)
        if (fieldPath(at, field.key) == path)
          '${field.key}Renamed': rename(field.value, fieldPath(at, field.key))
        else
          field.key: rename(field.value, fieldPath(at, field.key)),
    },
    final List<Object?> list => <Object?>[
      for (final Object? item in list) rename(item, itemPath(at)),
    ],
    _ => value,
  };
  return rename(json, '');
}

/// The fields [read] reads of [json], each by its path: the ones whose renaming makes the read
/// refuse the reply are required, and the ones whose renaming makes another value of it are read
/// when present. What the read does not read is not in the answer.
Map<String, ReadField> fieldsRead(DocumentRead<Object> read, Object? json) {
  final Object? whole = parsed(read, json);
  final Map<String, ReadField> fields = <String, ReadField>{};
  shapeOf(json).forEach((String path, Set<String> kinds) {
    if (isEntryPath(path)) {
      return;
    }
    final Object? changed = renamedAt(json, path);
    try {
      if (!equals(whole).matches(parsed(read, changed), <Object?, Object?>{})) {
        fields[path] = ReadField(required: false, kinds: kinds);
      }
    } on CraftException {
      fields[path] = ReadField(required: true, kinds: kinds);
    }
  });
  return fields;
}

/// The fields each read reads, by the read's name, of every recorded reply, or of those [only]
/// takes: what every recording of a read holds, together, each marked when the recording of the
/// scene holds it. A reply whose shape another reply of the read had is not asked again.
Map<String, Map<String, ReadField>> recordedReads({
  bool Function(RecordedReply reply)? only,
}) {
  final Map<String, Map<String, ReadField>> reads =
      <String, Map<String, ReadField>>{};
  final Set<String> seen = <String>{};
  final Map<String, Set<String>> inScene = <String, Set<String>>{};
  for (final RecordedReply reply in recordedReplies().where(
    only ?? (RecordedReply _) => true,
  )) {
    final String name = readName(reply.read);
    final Map<String, Set<String>> shape = shapeOf(reply.json);
    if (reply.inScene) {
      inScene.putIfAbsent(name, () => <String>{}).addAll(shape.keys);
    }
    final String key =
        '$name ${(shape.entries.map((MapEntry<String, Set<String>> e) => '${e.key}:${e.value.toList()..sort()}').toList()..sort()).join(',')}';
    if (!seen.add(key)) {
      continue;
    }
    final Map<String, ReadField> into = reads.putIfAbsent(
      name,
      () => <String, ReadField>{},
    );
    fieldsRead(reply.read, reply.json).forEach((String path, ReadField found) {
      final ReadField? before = into[path];
      into[path] = ReadField(
        required: (before?.required ?? false) || found.required,
        kinds: <String>{...?before?.kinds, ...found.kinds},
      );
    });
  }
  return <String, Map<String, ReadField>>{
    for (final MapEntry<String, Map<String, ReadField>> read in reads.entries)
      read.key: <String, ReadField>{
        for (final MapEntry<String, ReadField> field in read.value.entries)
          field.key: ReadField(
            required: field.value.required,
            kinds: field.value.kinds,
            inScene: inScene[read.key]?.contains(field.key) ?? false,
          ),
      },
  };
}

/// The field [read] names when it refuses [json], as the refusal writes it (`items[0].id`), or
/// `null` when it refuses it by no field, or does not refuse it.
String? namedByRefusal(DocumentRead<Object> read, Object? json) {
  try {
    parsed(read, json);
  } on InternalErrorException catch (refusal) {
    return RegExp(
      '^`${read.tool}`: the engine replied with nothing for `(.+?)` where ',
    ).firstMatch(refusal.message)?.group(1);
  }
  return null;
}

/// [named], a field as a refusal writes it, as the path a shape holds it by: `items[2].id` is
/// `items[].id`, and a key that is an id is `{id}`.
String generalised(String named) {
  String path = '';
  for (final Match step in RegExp(r'[^.\[\]]+|\[\d+\]').allMatches(named)) {
    final String text = step[0]!;
    path = text.startsWith('[') ? itemPath(path) : fieldPath(path, text);
  }
  return path;
}
