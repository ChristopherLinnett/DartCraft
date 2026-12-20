// Every command of every recorded session, sent again to a real engine on a device, in the order
// the session ran it and from the empty project it began with, each answer held to the recorded
// one as `answerDifferences` (`recorded_commands.dart`) says: the recorded replies are what the
// stand-ins of the gate's tests answer the same calls with, so a reply of another kind, or a field
// that differs, fails here by its name. A session's reads are not sent, since a read leaves the
// project as it found it, but for the jobs' read, which applies a task that has ended: what a read
// answers, the fields the state layer reads of every recorded read, is held to a real engine by
// `state_engine_test.dart`. Nothing in this file asks which platform it runs on.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'generated/recorded_reads.dart';
import 'recorded_commands.dart';
import 'support.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, List<RecordedCommand>> sessions = recordedCommands(
    recordedCommandsText,
  );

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
          Object? reply;
          CraftException? refusal;
          try {
            reply = await answered(
              engine.exec(
                line.command,
                params: inContainer(line.params, container),
              ),
              '${session.key}, line ${line.line}, ${line.command}',
            );
          } on CraftException catch (refused) {
            refusal = refused;
          }
          differences.addAll(
            answerDifferences(
              line,
              reply: reply,
              refusal: refusal == null
                  ? null
                  : '${refusal.runtimeType} (${refusal.message})',
            ),
          );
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
