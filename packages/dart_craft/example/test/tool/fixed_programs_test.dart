// The programs of one fixed measurement against the stand-in engine, each held to its end on the host.

import 'package:app_trip/program_run.dart';

import '../../tool/measure_frames.dart' show measureFrames;
import '../../tool/measure_replies.dart' show measureReplies;

void main() {
  testFixedProgram('CORE34', measureFrames, waitsOn: 'copy');
  testFixedProgram(
    'CORE7',
    measureReplies,
    answered: {'memory': '{}'},
    waitsOn: 'the reply of 1000000 bytes',
    // A row of this program is told by its first key, the end's too.
    ends: (kind, row) => {kind: kind == 'failed' ? row['error'] : row},
  );
}
