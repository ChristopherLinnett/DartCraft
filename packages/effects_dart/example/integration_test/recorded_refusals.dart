// What the SDKs refuse a call with where the engine's own command line refuses it in given words, as
// the recordings hold it: what the stand-ins of the engine throw, on the host and on a device alike.
// A stand-in writes the engine's own words for a refusal, which its tests hold to the engine, and
// leaves the kind and the sentence the SDKs make of them to the recordings, so none is written in
// Dart. It reads the recordings as a device is given them (`generated/recorded_reads.dart`).

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'generated/recorded_reads.dart';
import 'recorded_commands.dart';
import 'refusal_kind.dart';

/// The typed error the SDKs refuse a call of [command] with, where the engine's own command line
/// refuses it in [words]: the kind and the sentence the parent's host command line gave the call of
/// [command] a recorded session holds the engine refusing in those words ([typedRefusal]). A call
/// refused in words no session recorded for [command] fails by them, to be recorded first.
CraftException recordedRefusal(String command, String words) => typedRefusal(
  _refusalsByWords[(command, words)] ??
      (throw TestFailure(
        'no recorded session holds `$command` refused in the engine\'s words "$words": '
        'record a call refused so, so the parent says how the SDKs refuse it',
      )),
  command,
);

/// Matches the typed error the SDKs refuse a call of [command] with where the engine refuses it in
/// [words] ([recordedRefusal]): of the kind, as [refusalKind] names one, and in the sentence the
/// recordings hold. What a test holds a stand-in's refusal by, so that it writes no kind and no
/// sentence of the SDKs: [words] are the engine's own, which name the recorded call.
Matcher recordedAs(String command, String words) {
  final CraftException recorded = recordedRefusal(command, words);
  return isA<CraftException>()
      .having(refusalKind, 'kind', refusalKind(recorded))
      .having(
        (CraftException refused) => refused.message,
        'message',
        recorded.message,
      );
}

/// Every refusal the recorded sessions hold, by the command refused and the engine's own words for
/// it.
final Map<(String, String), Refusal> _refusalsByWords = refusalsByWords(
  recordedCommands(recordedCommandsText),
);

/// Every refusal of [sessions], the recorded sessions' commands, by the command refused and the
/// engine's own words for it: two in the same words of one command must be the same refusal, or
/// the words would not say which a stand-in means, which fails naming both.
Map<(String, String), Refusal> refusalsByWords(
  Map<String, List<RecordedCommand>> sessions,
) {
  final Map<(String, String), Refusal> refusals = <(String, String), Refusal>{};
  for (final List<RecordedCommand> session in sessions.values) {
    for (final RecordedCommand line in session) {
      final Refusal? refusal = line.refusal;
      if (refusal == null) continue;
      final Refusal? before = refusals[(line.command, line.text)];
      if (before != null &&
          (before.kind != refusal.kind || before.message != refusal.message)) {
        throw TestFailure(
          'the recordings hold two refusals of `${line.command}` in the engine\'s words '
          '"${line.text}": $before and $refusal',
        );
      }
      refusals[(line.command, line.text)] = refusal;
    }
  }
  return refusals;
}
