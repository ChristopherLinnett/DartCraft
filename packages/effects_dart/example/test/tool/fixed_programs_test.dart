// The programs of one fixed measurement with the real engine, each held to its end on the host.

import 'package:app_trip/program_run.dart';

import '../../tool/measure_frames.dart' show measureFrames;
import '../../tool/measure_preview.dart' show measurePreview;

void main() {
  testFixedProgram('FX4', measureFrames, waitsOn: 'the frame of 540x960');
  testFixedProgram('FX4B', measurePreview, waitsOn: 'the composition');
}
