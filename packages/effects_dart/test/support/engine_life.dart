// How every stand-in transport of the tests answers the two calls of an engine's start and of its
// end: written once, so that no stand-in has a reading of `EngineTransport.recovery` or of
// `EngineTransport.shutDown` of its own.

import 'package:effects_dart/effects_dart.dart';

/// The report of a start that found nothing an export left behind.
const Recovery nothingRecovered = Recovery(
  removed: <String>[],
  untouched: <String>[],
  refused: <RecoveryNote>[],
  failed: <RecoveryNote>[],
  journal: <String>[],
);

/// What every call of a stand-in's engine fails with once it was shut down: the kind `dart_craft`'s
/// engine answers such a call with, in words of the stand-in's own.
const InternalErrorException shutDownAlready = InternalErrorException(
  'not-started: the stand-in engine was shut down',
  message: 'not-started: the stand-in engine was shut down',
);

/// What a stand-in's engine was asked of its start and of its end, and whether it has ended. A
/// stand-in holds one, and answers the two calls through [answerRecovery] and [answerShutDown].
final class EngineLife {
  /// What the engine's start is said to have recovered.
  Recovery recovered = nothingRecovered;

  /// How many times the engine was asked what its start recovered.
  int recoveries = 0;

  /// How many times the engine was asked to shut down.
  int shutDowns = 0;

  /// Whether the engine was shut down. A shut down that failed did not end it.
  bool hasEnded = false;

  /// What a shut down waits for before it ends the engine or fails, when set: how a test holds one
  /// in flight, as a real engine's is while its thread winds down.
  Future<void>? endsWhen;

  /// What a call of the engine fails with now: [shutDownAlready] once it was shut down, and `null`
  /// while it runs.
  CraftException? get refusal => hasEnded ? shutDownAlready : null;
}

/// Answers `EngineTransport.recovery` for a stand-in whose engine is [life]: with [failure] when
/// the stand-in is made to fail, with [EngineLife.refusal] once the engine was shut down, and with
/// what the start recovered otherwise.
Future<Recovery> answerRecovery(
  EngineLife life, {
  CraftException? failure,
}) async {
  life.recoveries++;
  final CraftException? error = failure ?? life.refusal;
  if (error != null) {
    throw error;
  }
  return life.recovered;
}

/// Answers `EngineTransport.shutDown` for a stand-in whose engine is [life]: it ends the engine,
/// unless the stand-in is made to fail with [failure], or the engine was shut down before, which
/// is refused as every call of an engine that has ended is. It answers once [EngineLife.endsWhen]
/// has completed, when that is set, and at once otherwise.
Future<void> answerShutDown(EngineLife life, {CraftException? failure}) async {
  life.shutDowns++;
  final Future<void>? held = life.endsWhen;
  if (held != null) {
    await held;
  }
  final CraftException? error = failure ?? life.refusal;
  if (error != null) {
    throw error;
  }
  life.hasEnded = true;
}
