// The recorded sessions' commands as a device sends them again, a refusal as the parent's host
// command line answers one, and what is wrong with a real engine's answer to one of them.
// `recorded_commands_test.dart` sends them; the gate's tests hold the judgement of an answer over
// answers they make (`test/state/replay_answers_test.dart`), and `tool/record_sessions.dart` reads
// a refusal from the parent's host command line. It imports nothing of the package, so that all
// three can read it, the last on the plain Dart VM.

import 'dart:convert';

import 'conformance/corpus_files.dart' show containerMarker;
import 'reply_shapes.dart';

/// A refusal as the parent's host command line answers a call it refuses, which is how the SDKs
/// refuse it: [kind], the name of the refusal's row of the parent's mapping table, as the parent
/// names the kinds of its refusals, and [message], the sentence the SDKs give it.
final class Refusal {
  /// The refusal of the kind [kind], in the sentence [message].
  const Refusal(this.kind, this.message);

  /// The key the parent's host command line answers a refusal under, alone in its answer.
  static const String answerKey = 'refused';

  /// [json] read as a refusal, an object of a `kind` and a `message`, each text, and nothing else;
  /// or `null` for anything else.
  static Refusal? fromJson(Object? json) => switch (json) {
    {'kind': final String kind, 'message': final String message} &&
            final Map<String, Object?> object
        when object.length == 2 =>
      Refusal(kind, message),
    _ => null,
  };

  /// [answer], one answer of the parent's host command line, read as the refusal it is: an object
  /// that holds a refusal ([fromJson]) under [answerKey] alone; or `null` for any other answer,
  /// which is a reply.
  static Refusal? answeredIn(Object? answer) => switch (answer) {
    {answerKey: final Object? refused} && final Map<String, Object?> object
        when object.length == 1 =>
      fromJson(refused),
    _ => null,
  };

  /// The kind of the refusal, as the parent names it.
  final String kind;

  /// The sentence the SDKs give the refusal.
  final String message;

  /// The refusal as the parent's host command line writes it under [answerKey].
  Map<String, Object?> toJson() => <String, Object?>{
    'kind': kind,
    'message': message,
  };

  @override
  String toString() => '$kind ($message)';
}

/// One line of a recorded session that runs a command: where it is, what it sent, and, but for the
/// jobs' read, what the engine answered, [text]: its reply, or its own words for a line it refused,
/// with [refusal], how the SDKs refuse that line.
typedef RecordedCommand = ({
  int line,
  String command,
  Map<String, Object?> params,
  bool read,
  Refusal? refusal,
  String text,
});

/// The lines of [text], as the generated `recordedCommandsText` writes them, by the session each is
/// of, in their order.
Map<String, List<RecordedCommand>> recordedCommands(String text) {
  final Map<String, List<RecordedCommand>> sessions =
      <String, List<RecordedCommand>>{};
  for (final String written in const LineSplitter().convert(text)) {
    final (String session, RecordedCommand command) = switch (jsonDecode(
      written,
    )) {
      {
        'session': final String session,
        'line': final int line,
        'command': final String command,
        'params': final Map<String, Object?> params,
        'read': true,
      } =>
        (
          session,
          (
            line: line,
            command: command,
            params: params,
            read: true,
            refusal: null,
            text: '',
          ),
        ),
      {
        'session': final String session,
        'line': final int line,
        'command': final String command,
        'params': final Map<String, Object?> params,
        'read': false,
        Refusal.answerKey: final Object? refused,
        'text': final String words,
      }
          when Refusal.fromJson(refused) != null =>
        (
          session,
          (
            line: line,
            command: command,
            params: params,
            read: false,
            refusal: Refusal.fromJson(refused),
            text: words,
          ),
        ),
      {
        'session': final String session,
        'line': final int line,
        'command': final String command,
        'params': final Map<String, Object?> params,
        'read': false,
        'text': final String answered,
      } =>
        (
          session,
          (
            line: line,
            command: command,
            params: params,
            read: false,
            refusal: null,
            text: answered,
          ),
        ),
      _ => throw FormatException(
        'a recorded command is not as written',
        written,
      ),
    };
    sessions.putIfAbsent(session, () => <RecordedCommand>[]).add(command);
  }
  return sessions;
}

/// [params] with [containerMarker] written as [container]'s path, as the recorder wrote the folder
/// it ran in before it sent the line.
Map<String, Object?> inContainer(
  Map<String, Object?> params,
  String container,
) {
  final String quoted = jsonEncode(container);
  return jsonDecode(
    jsonEncode(params)
        .replaceAll(containerMarker, quoted.substring(1, quoted.length - 1)),
  ) as Map<String, Object?>;
}

/// [line] as a run whose folder is [container] sends it and is answered it: its parameters, and
/// the sentence of its refusal, with [containerMarker] written as that folder's path
/// ([inContainer]), as the recorder wrote the folder it ran in back as the marker.
RecordedCommand inContainerOf(RecordedCommand line, String container) => (
  line: line.line,
  command: line.command,
  params: inContainer(line.params, container),
  read: line.read,
  refusal: switch (line.refusal) {
    final Refusal refusal => Refusal.fromJson(
      inContainer(refusal.toJson(), container),
    ),
    null => null,
  },
  text: line.text,
);

/// What is wrong with a real engine's answer to [line], each as a sentence that names the line,
/// the command and what differs: [reply], what the engine answered, or [refusal], the failure it
/// threw instead, as the parent's host command line answers one, `null` when it threw none.
///
/// Every line must be answered as the recording answered it or refused as the recording refused
/// it, the jobs' read among them, which a session runs as a command and which must succeed. An
/// answer is held to the recorded one by [shapeMismatches], the reply itself and every field of
/// it; but for the jobs' read, whose fields are a moment's: which tasks run, and how far each has
/// got. A refusal is held to the recorded one, the kind and the sentence the stand-ins throw it
/// with, field by field and to the letter, by the same comparison over the two values
/// ([valueWord]).
List<String> answerDifferences(
  RecordedCommand line, {
  required Object? reply,
  required Refusal? refusal,
}) {
  final String where = 'line ${line.line}, ${line.command}';
  final Refusal? recorded = line.refusal;
  if (refusal != null) {
    return <String>[
      if (line.read)
        '$where: the read was refused as $refusal'
      else if (recorded == null)
        '$where: refused as $refusal, and answered in the recording'
      else
        for (final String mismatch in shapeMismatches(
          recorded.toJson(),
          refusal.toJson(),
          word: valueWord,
        ))
          '$where: refused, and $mismatch',
    ];
  }
  if (line.read) {
    return const <String>[];
  }
  if (recorded != null) {
    return <String>[
      '$where: answered, and refused in the recording as $recorded',
    ];
  }
  return <String>[
    for (final String mismatch in shapeMismatches(jsonDecode(line.text), reply))
      '$where: $mismatch',
  ];
}
