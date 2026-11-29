// How an export's job ended, said once for everything that follows an export.

import 'package:dart_craft/dart_craft.dart';

import 'own_words.dart';
import 'state/jobs_values.dart';

/// How an export ended that its job's result failed with [failure]: a [CancelledException] is a
/// cancel, and anything else a failure, typed as a [CraftException] whatever it was.
(ExportPhase, CraftException?) exportEnding(Object failure) =>
    failure is CancelledException
    ? (ExportPhase.cancelled, null)
    : (
        ExportPhase.failed,
        failure is CraftException
            ? failure
            : failedUntyped('an export', failure),
      );
