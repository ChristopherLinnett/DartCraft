// The recorded sessions' commands as a device sends them again, and what is wrong with a real
// engine's answer to one of them. `recorded_commands_test.dart` sends them; the gate's tests hold
// the judgement of an answer over answers they make (`test/state/replay_answers_test.dart`). It
// imports nothing of the package, so that both can read it.

import 'dart:convert';

import 'conformance/corpus_files.dart' show containerMarker;
import 'reply_shapes.dart';

/// One line of a recorded session that runs a command: where it is, what it sent, and, but for the
/// jobs' read, what the engine answered.
typedef RecordedCommand = ({
  int line,
  String command,
  Map<String, Object?> params,
  bool read,
  bool refused,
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
            refused: false,
            text: '',
          ),
        ),
      {
        'session': final String session,
        'line': final int line,
        'command': final String command,
        'params': final Map<String, Object?> params,
        'read': false,
        'refused': final bool refused,
        'text': final String answered,
      } =>
        (
          session,
          (
            line: line,
            command: command,
            params: params,
            read: false,
            refused: refused,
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

/// What is wrong with a real engine's answer to [line], each as a sentence that names the line,
/// the command and what differs: [reply], what the engine answered, or [refusal], the kind and the
/// words of the failure it threw instead, `null` when it threw none.
///
/// Every line must be answered as the recording answered it or refused as the recording refused
/// it, the jobs' read among them, which a session runs as a command and which must succeed. An
/// answer is held to the recorded one by [shapeMismatches], the reply itself and every field of
/// it; but for the jobs' read, whose fields are a moment's: which tasks run, and how far each has
/// got. A refusal is held to be one, not to be of the kind and in the words the stand-ins throw it
/// with, which are the parent's to say from the engine's own failure.
List<String> answerDifferences(
  RecordedCommand line, {
  required Object? reply,
  required String? refusal,
}) {
  final String where = 'line ${line.line}, ${line.command}';
  if (refusal != null) {
    return <String>[
      if (line.read)
        '$where: the read was refused as $refusal'
      else if (!line.refused)
        '$where: refused as $refusal, and answered in the recording',
    ];
  }
  if (line.read) {
    return const <String>[];
  }
  if (line.refused) {
    return <String>[
      '$where: answered, and refused in the recording as ${line.text}',
    ];
  }
  return <String>[
    for (final String mismatch in shapeMismatches(jsonDecode(line.text), reply))
      '$where: $mismatch',
  ];
}
