// Whether an engine is asked to find a GPU when it starts.

/// What an app asks for when it starts an engine, about the graphics device.
enum GpuChoice {
  /// Ask the platform's backend for a device, and render on the CPU when there is none.
  ///
  /// The GPU starts beside the engine, which takes a phone seconds: at every start on Android, and on iOS at the first
  /// after the app was installed. The engine answers meanwhile, so an app starts it and shows its first preview at once:
  /// until the GPU has started frames and previews are drawn on the CPU, a preview on its `gpu` feed too, and then the
  /// engine moves to the GPU between two calls. Only a job that reports its progress, such as an export, waits for the
  /// GPU before it begins, so that what it writes does not depend on how early it was asked: it reports nothing until
  /// then, and a cancel stops it. Where the app leaves the foreground meanwhile, and the engine gives its GPU up for
  /// the background as an iOS one does, the job renders on the CPU.
  ///
  /// The engine's own `info` says under `gpu` where it draws: that the GPU is starting, then the adapter's name, or
  /// why the engine stays on the CPU. An app that reads it to tell whether the phone has a GPU asks again while the
  /// GPU is starting. An Android emulator whose GPU is software starts it before the engine's first answer instead.
  preferred,

  /// Render on the CPU without asking.
  cpuOnly,
}
