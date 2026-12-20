// A typed error as the parent names its refusals, for every reader that holds a typed error to the
// parent's word for it: the conformance corpus's expectations, the replay of the recordings on a
// device, and the stand-ins of the tests, whose recorded refusals are the parent's host command
// line's; and the typed error a recorded refusal is, which the stand-ins throw.

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart' show TestFailure;

import 'recorded_commands.dart' show Refusal;

/// The kind of [error], as the plug-in's callers tell failures apart and the parent names them: the
/// corpus's expectations, the parent's runners and its host command line each name a kind so.
/// Exhaustive, so a kind the core gains is named here before this builds.
String refusalKind(CraftException error) => switch (error) {
  InvalidParamsException() => 'InvalidParams',
  CommandFailedException() => 'CommandFailed',
  NotFoundException() => 'NotFound',
  UnsupportedException() => 'Unsupported',
  CancelledException() => 'Cancelled',
  IoException() => 'Io',
  GpuException() => 'Gpu',
  ReplyTooLargeException() => 'ReplyTooLarge',
  InternalErrorException() => 'Internal',
  BusyException() => 'Busy',
  ProjectReplacedException() => 'ProjectReplaced',
};

/// [error] as the parent's host command line answers a refusal: its kind ([refusalKind]) and its
/// sentence.
Refusal asRefusal(CraftException error) =>
    Refusal(refusalKind(error), error.message);

/// The typed error the SDKs refuse a call of [command] with, as [refusal] says: the kind it names,
/// made as the bridge makes one from what the native side reports (`CraftException.fromReport`),
/// in its sentence.
///
/// The native side reports a kind under the parent's name of it with its first letter lowered
/// (`EngineFailure.swift` and `EngineFailure.kt` of `dart_craft`), and the error made is held to
/// name the recorded kind again ([refusalKind]), so a kind no report of the crossing reads fails by
/// its name. The parent's host command line answers a refusal's kind and sentence and nothing more,
/// so the sentence stands for the error's detail too, and a failed command names [command], the
/// call's own: a test holds a recorded refusal by its kind and its sentence, never by a part the
/// parent did not answer.
CraftException typedRefusal(Refusal refusal, String command) {
  final String kind = refusal.kind;
  final CraftException made = CraftException.fromReport(
    kind: kind.isEmpty ? kind : '${kind[0].toLowerCase()}${kind.substring(1)}',
    message: refusal.message,
    details: <String, Object?>{'detail': refusal.message, 'command': command},
  );
  if (refusalKind(made) != kind) {
    throw TestFailure(
      'the recordings hold a refusal of the kind `$kind`, which no report of the crossing reads: '
      '${asRefusal(made)}',
    );
  }
  return made;
}
