// Whether an engine is asked to find a GPU when it starts.

/// What an app asks for when it starts an engine, about the graphics device.
enum GpuChoice {
  /// Ask the platform's backend for a device, and render on the CPU only when there is none.
  preferred,

  /// Render on the CPU without asking.
  cpuOnly,
}
