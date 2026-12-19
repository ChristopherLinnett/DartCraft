// Every command of every recorded session, sent again to a real engine on a device, in the order
// the session ran it and from the empty project it began with: the reply to each is made of the
// fields the recorded reply holds, each of the kinds it holds there (`shapeMismatches`), and each
// line the engine refused in the recording is refused here, and no other. The recorded replies are
// what the stand-ins of the gate's tests answer the same calls with, so a field that differs fails
// here by its name. Which kind of failure a refusal is, and in which words, is the parent's to
// say, from the engine's own failure, which the recordings of the engine's command line hold only
// as that line's words: so a refusal is held to be one, and not to be of the kind and in the words
// the stand-ins throw it with. A session's reads are not sent, since a read leaves the project as
// it found it, but for the jobs' read, which applies a task that has ended: what a read answers,
// the fields the state layer reads of every recorded read, is held to a real engine by
// `state_engine_test.dart`. Nothing in this file asks which platform it runs on.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'conformance/corpus_files.dart' show containerMarker;
import 'generated/recorded_reads.dart';
import 'reply_shapes.dart';
import 'support.dart';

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

/// The lines of [recordedCommandsText], by the session each is of, in their order.
Map<String, List<RecordedCommand>> recordedCommands() {
  final Map<String, List<RecordedCommand>> sessions =
      <String, List<RecordedCommand>>{};
  for (final String text in const LineSplitter().convert(
    recordedCommandsText,
  )) {
    final (String session, RecordedCommand command) = switch (jsonDecode(
      text,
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
      _ => throw FormatException('a recorded command is not as written', text),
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, List<RecordedCommand>> sessions = recordedCommands();

  boundedTest(
    'the recordings hold sessions, each with commands to send again',
    () {
      expect(sessions, isNotEmpty);
      for (final MapEntry<String, List<RecordedCommand>> session
          in sessions.entries) {
        expect(
          session.value.where((RecordedCommand line) => !line.read),
          isNotEmpty,
          reason: session.key,
        );
      }
    },
  );

  for (final MapEntry<String, List<RecordedCommand>> session
      in sessions.entries) {
    boundedTest(
      'the commands of the recorded session ${session.key}, sent again to a '
      'real engine, are answered with the fields of the recorded replies, and '
      'refused where the recording refused them',
      () async {
        final Directory scratch = Directory.systemTemp.createTempSync(
          'recorded-',
        );
        addTearDown(() => scratch.deleteSync(recursive: true));
        final String container = '${scratch.path}/container';
        final EffectsEngine engine = await made(
          EffectsEngine.start(folders: foldersIn(container)),
          'the started engine',
          end: (held) => held.shutDown(),
        );
        // The folder the session was recorded in held the picture its lines import.
        File('$container/$recordedPicture')
          ..createSync(recursive: true)
          ..writeAsBytesSync(await pngOf(const ui.Color(0xFF3366CC)));
        final List<String> differences = <String>[];
        for (final RecordedCommand line in session.value) {
          final String where = 'line ${line.line}, ${line.command}';
          Object? reply;
          CraftException? refusal;
          try {
            reply = await answered(
              engine.exec(
                line.command,
                params: inContainer(line.params, container),
              ),
              '${session.key}, $where',
            );
          } on CraftException catch (refused) {
            refusal = refused;
          }
          if (line.read) {
            continue;
          }
          if (refusal != null) {
            if (!line.refused) {
              differences.add(
                '$where: refused as ${refusal.runtimeType} '
                '(${refusal.message}), and answered in the recording',
              );
            }
          } else if (line.refused) {
            differences.add(
              '$where: answered, and refused in the recording as ${line.text}',
            );
          } else {
            for (final String field in shapeMismatches(
              shapeOf(jsonDecode(line.text)),
              shapeOf(reply),
            )) {
              differences.add('$where: $field');
            }
          }
        }
        expect(
          differences,
          isEmpty,
          reason:
              'what a real engine answered ${session.key}\'s commands with, where it '
              'differs from the recording',
        );
      },
    );
  }
}
