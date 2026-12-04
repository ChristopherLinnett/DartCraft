import 'package:effects_dart/effects_dart.dart';

/// A gesture over [document] that puts the playhead of its active composition at each value it is
/// given, in seconds, from [from] where that is where the document holds it: the one gesture of
/// every part that moves the playhead.
///
/// The engine makes no step of its history of where the playhead is, so the gesture's `cancel`
/// takes nothing back: the playhead stays where its last call put it.
DocumentGesture<double> playheadGesture(
  EffectsDocument document, {
  double? from,
}) => DocumentGesture<double>(
  document,
  send: (double seconds) async {
    await document.engine.time.set_(time: seconds);
    // The engine has nothing to say of putting the playhead anywhere it is asked.
    return null;
  },
  from: from,
);
