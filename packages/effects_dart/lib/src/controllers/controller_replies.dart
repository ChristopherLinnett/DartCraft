// What the controllers share that an app does not see: how a batch's reply is read, and how a
// controller refuses a call that was given the wrong arguments.

import 'package:dart_craft/dart_craft.dart';

import '../generated/engine_command_ids.dart';
import '../own_words.dart';
import '../reply_shape.dart';
import '../state/reply_value.dart';

/// What step [step] of a batch answered, counted from 0, in [reply], the reply of the engine's
/// batch command: the engine answers each step's own reply, in order.
///
/// Throws an [InternalErrorException] naming the command and the field when the reply holds no
/// such result.
ReplyValue batchResult(Object? reply, int step) {
  final List<ReplyValue> results = ReplyValue(
    EngineCommandIds.engineBatch,
    reply,
  )['results'].each((ReplyValue result) => result);
  return step < results.length
      ? results[step]
      : throw answeredBadly(
          EngineCommandIds.engineBatch,
          absentFromReply,
          'a result of each step',
          field: 'results[$step]',
        );
}

/// [names] as a sentence lists them: `a`, `a and b`, `a, b and c`.
String listed(List<String> names) => names.length < 2
    ? names.join()
    : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

/// Refuses a call of [method] unless it was given exactly one of the arguments [given] names, of
/// which it takes one: those of [given] that are not `null` are the ones it was given.
///
/// Throws an [InvalidParamsException] that names the method, the arguments and those given.
void requireExactlyOne(String method, Map<String, Object?> given) {
  final List<String> present = _present(given);
  if (present.length != 1) {
    throw argumentRefusal(
      '$method takes exactly one of ${listed(given.keys.toList())}, and was given '
      '${present.isEmpty ? 'none' : listed(present)}',
    );
  }
}

/// Refuses a call of [method] that was [given] none of the arguments of which it takes at least
/// one.
///
/// Throws an [InvalidParamsException] that names the method and the arguments.
void requireAtLeastOne(String method, Map<String, Object?> given) {
  if (_present(given).isEmpty) {
    throw argumentRefusal(
      '$method takes at least one of ${listed(given.keys.toList())}, and was given none',
    );
  }
}

List<String> _present(Map<String, Object?> given) => <String>[
  for (final MapEntry<String, Object?> argument in given.entries)
    if (argument.value != null) argument.key,
];
