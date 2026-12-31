// Why a GPU preview refused a call, in the parent's own words for it.

/// @docImport 'craft_engine.dart';
/// @docImport 'craft_exception.dart';
/// @docImport 'gpu_choice.dart';
/// @docImport 'preview.dart';
library;

/// Why the engine's GPU preview refused a call, and what an app does next: the [GpuException.reason] of a frame a
/// preview could not draw on the GPU, whether the call that asked for it failed or the preview's status carries it.
///
/// The reasons are CraftBridge's, `GpuRefusal` in both of its SDKs, which reads one for every GPU failure; the native
/// side hands each on by its name and Dart reads that name as it came. So an app decides from the reason alone, never
/// from a failure's words. The six there are now are the constants below, each with what happened and the next step.
/// A reason a later parent adds is a value too, equal to none of them, so a `switch` over the reasons keeps a default.
///
/// A preview attaches its own surface, so where the next step is another draw, a [GpuException] asks an app for nothing
/// but its frame: the `show` that was refused, made again, or the play, started again. The texture's own picture, which
/// nobody asked for, is drawn again when the preview's size or its surface changes. A GPU that refuses an iOS preview's
/// first frame gives an app no reason: the `frame` feed draws it ([PreviewHandle.feed]).
///
/// A GPU failure of a call that is no preview's carries a reason as well, [deviceError] where the parent knows no
/// other in its words.
final class GpuRefusal {
  /// The reason named [word], one of those below or one the parent added since.
  const GpuRefusal(this.word);

  /// The parent's name for the reason, as the native side sent it.
  final String word;

  /// The surface changed its size or its format, and the engine has configured it again.
  ///
  /// **Next:** draw again. The next frame goes to the new configuration, though the surface may show nothing of it, as
  /// of any frame, while it is covered or has no size.
  static const GpuRefusal surfaceChanged = GpuRefusal('surfaceChanged');

  /// The surface is gone: it was let go, or what took its frames went away. An iOS preview never answers it.
  ///
  /// **Next:** a new surface. The next frame drawn attaches the surface the preview's texture has by then; where that
  /// is refused as well, dispose of the preview and make another, whose texture is a new one.
  static const GpuRefusal surfaceLost = GpuRefusal('surfaceLost');

  /// The engine has a device and holds no surface of the preview's: none was attached, it was let go, its attach was
  /// refused, the engine's GPU came back, or another took the place of one lost as the GPU started, neither of which
  /// brings a surface with it.
  ///
  /// **Next:** attach the surface, which the next frame drawn does.
  static const GpuRefusal noSurface = GpuRefusal('noSurface');

  /// The engine has no device to show a preview on: it was started without one, found no GPU it can use, or gave its
  /// GPU up or lost it, and the surface with it. A GPU that is still starting is no such case, nor is one whose start
  /// failed while the device still works: a preview goes on there ([GpuChoice.preferred]).
  ///
  /// **Next:** draw frames instead ([CraftEngine.frameImage]); or dispose of the preview and make another, which draws
  /// frames for as long as it lives where the engine has no device as it starts ([PreviewHandle.feed]); or draw again
  /// once the engine has its GPU back. An iOS engine that gave its GPU up in the background asks for it again each time
  /// the app returns to the foreground, and at no other time, under the parent's default background policy.
  static const GpuRefusal noDevice = GpuRefusal('noDevice');

  /// The surface cannot be previewed on: none can be made of it, or it offers no format, present mode or alpha mode
  /// the preview needs, or, on iOS, the device cannot draw into the texture's buffer.
  ///
  /// **Next:** another surface, which is another preview, or frames instead ([CraftEngine.frameImage]).
  static const GpuRefusal surfaceRefused = GpuRefusal('surfaceRefused');

  /// The device reported an error while the surface was set up or a frame was drawn or shown, or, on iOS, the GPU was
  /// still at the frames before this one after the engine's five seconds.
  ///
  /// **Next:** try again: the engine and its document are kept. A device that was lost is given up before the engine's
  /// next call, and the refusals after it are [noDevice], unless another takes its place ([GpuChoice.preferred]).
  static const GpuRefusal deviceError = GpuRefusal('deviceError');

  @override
  bool operator ==(Object other) => other is GpuRefusal && other.word == word;

  @override
  int get hashCode => word.hashCode;

  @override
  String toString() => 'GpuRefusal($word)';
}
