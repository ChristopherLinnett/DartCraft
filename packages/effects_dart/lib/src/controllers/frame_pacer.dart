// What paces a controller: one callback as the next frame begins, and nothing kept when it is
// taken back.

import 'package:flutter/scheduler.dart';

/// What gives a controller its frames: it calls back once, as the next frame begins.
///
/// A [DocumentGesture] sends at most one call a frame, and a [PlaybackController] moves its playhead
/// once a frame, and this is what says when a frame is. It is asked only while a gesture has a value
/// it has not sent yet, or a play runs, and every ask is either answered once or taken back, so
/// nothing stays scheduled when there is neither.
///
/// [scheduler] is the one an app's controllers use. A test stands its own in and calls the frames
/// itself, with no widget tree and no clock:
///
/// ```dart
/// final class ManualFrames implements FramePacer {
///   final List<void Function()> asked = <void Function()>[];
///
///   @override
///   void Function() nextFrame(void Function() onFrame) {
///     asked.add(onFrame);
///     return () => asked.remove(onFrame);
///   }
/// }
/// ```
abstract interface class FramePacer {
  /// Flutter's own scheduler, which calls back as it begins the next frame it draws, and asks for
  /// one to be drawn.
  ///
  /// It needs the scheduler's binding, which an app has from `runApp` on, and a test from
  /// `TestWidgetsFlutterBinding.ensureInitialized`.
  static const FramePacer scheduler = _SchedulerFrames();

  /// Asks for [onFrame] to be called once, as the next frame begins, and answers what takes the
  /// ask back: called before the frame, [onFrame] is never called.
  void Function() nextFrame(void Function() onFrame);
}

final class _SchedulerFrames implements FramePacer {
  const _SchedulerFrames();

  @override
  void Function() nextFrame(void Function() onFrame) {
    final SchedulerBinding binding = SchedulerBinding.instance;
    final int ask = binding.scheduleFrameCallback((Duration _) => onFrame());
    return () => binding.cancelFrameCallbackWithId(ask);
  }
}
