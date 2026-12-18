// The reads of the state layer, as the tests that hold them to the engine take them: one of each
// kind of `document_reads.dart`, which `readName` names as the recordings and the integration
// test know it, and what its answer holds as the values the slices hold, so that two answers
// compare. The fields a read reads are never listed here or anywhere in the tests: the read's own
// parser is asked for them (`read_fields.dart`).

import 'package:effects_dart/src/generated/engine_tools.dart';
import 'package:effects_dart/src/state/document_reads.dart';
import 'package:effects_dart/src/state/reply_parsers.dart';

import '../../example/integration_test/engine_questions.dart';

export '../../example/integration_test/engine_questions.dart'
    show everyRead, readName;

/// One read of each kind, with ids that name nothing: the parse of a reply does not read them.
final List<DocumentRead<Object>> sampleReads = everyRead(
  comp: 1,
  layer: 91,
  depth: 1,
  properties: const <String>['transform/opacity'],
);

/// What [answer], which a read made of a reply, holds, as values that compare: the slices' own
/// values, where the answer is only the wrapper that carries them.
Object? valuesOf(Object answer) => switch (answer) {
  JobsAnswer() => <Object?>[answer.running, answer.finished],
  StateAnswer() => <Object?>[
    answer.active,
    answer.selection,
    answer.playhead,
    answer.projectEpoch,
  ],
  HistoryAnswer() => <Object?>[
    answer.states,
    answer.current,
    answer.previous,
    answer.state,
    answer.indexes,
  ],
  ProjectAnswer() => <Object?>[
    answer.project,
    answer.compositions,
    answer.projectEpoch,
  ],
  CompositionAnswer() => <Object?>[
    answer.id,
    answer.settings,
    answer.layers,
    answer.workArea,
  ],
  _ => answer,
};

/// The read of the tool [tool], which runs [command] when it is the tool that runs commands, or
/// `null` when the state layer makes no such read.
DocumentRead<Object>? readOf(String tool, [Object? command]) {
  for (final DocumentRead<Object> read in sampleReads) {
    if (read.tool == tool &&
        (tool != EngineTools.commandRun || read.arguments['id'] == command)) {
      return read;
    }
  }
  return null;
}
