import 'package:effects_dart/effects_dart.dart';

/// Frames a test begins by hand: what paces a gesture with no widget tree and no clock.
final class ManualFrames implements FramePacer {
  /// Who asked to be called as the next frame begins, the oldest first.
  final List<void Function()> asked = <void Function()>[];

  /// How many asks were made in all, those taken back among them.
  int asks = 0;

  @override
  void Function() nextFrame(void Function() onFrame) {
    asks++;
    asked.add(onFrame);
    return () => asked.remove(onFrame);
  }

  /// Whether a frame is asked for.
  bool get isAsked => asked.isNotEmpty;

  /// Begins one frame: everyone who asked is called once, and whoever asks meanwhile waits for the
  /// next.
  void frame() {
    final List<void Function()> now = asked.toList();
    asked.clear();
    for (final void Function() callback in now) {
      callback();
    }
  }
}
