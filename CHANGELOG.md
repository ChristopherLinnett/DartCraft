# Changelog

## 0.1.0

Pre-release. Nothing is published yet.

- The package, its gate and its rules.
- The values every call carries: the one check that a value is JSON, `Vec2`, `Vec3` and `CraftColor`, `Progress`, `Folders` and the GPU choice; and a sealed `CraftException` with one type for each kind of refusal the parent SDK can answer with.
- Built against CraftBridge `add9ae4f3aa6`, which also writes the facade model a Dart facade is generated from. Its engine and its Kotlin and Swift SDKs are unchanged from `0fa303b371ca`.
- The gate's `docs` and `pana` stages, a tighter `publish`, and
  `tool/gate.yaml`, which names what the gate may let pass, with each reason.
- The gate's `pins` stage refuses pins that disagree: `parent.yaml` is well
  formed, agrees with the pin of the `dart_craft` pub resolved, and
  DartCraft's commit is written once, as one anchor in
  `pubspec_overrides.yaml`.
- A generator that reads the parent at the pinned commit says `needs: parent`
  in `tool/gate.yaml`, and the gate hands it the folder of the built parent.
  The hosted run, which has none, says so with one setting and leaves such a
  generator out by name.
- The bridge: one Pigeon definition written as Dart, Kotlin and Swift by registered generators, every engine call one host method carrying UTF-8 JSON as `Uint8List` on one serial background task queue, and the Dart decode rule with its two limits (`replyInlineLimit` 100,000 bytes for a reply, `mcpLineInlineLimit` 22,000 for an `mcp` line).
- `dart_craft` is a Flutter plugin for Android (`compileSdk` 37, `minSdk` 29) and iOS 17 (Swift Package Manager only). The parent's Kotlin and Swift libraries are taken at the pinned commit through `android/parent.gradle.kts`, the generated `android/generated/craftbridge.properties` and the generated `ios/dart_craft/Package.swift`.
- `encodeJson`, the one writer of the JSON that crosses to an engine: a whole number is written whole (`3.0` as `3`) whether an `int` or a `double` holds it, as the parent's Kotlin and Swift writers write it, because an engine reads an id, a count or an index as an integer.
- `CraftEngine`: start an engine by a Craft app's noun, `request`, `mcp`, `mcpJson` (an MCP message as JSON both ways, its reply held to the line limit), `recovery` and `shutDown`, `running` to find the engines again after a hot restart. A registry of engine starters keyed by the noun on both platforms, never emptied on detach, with each engine held natively under a handle and ended when its Flutter engine detaches.
- `parent.yaml` names the parent's version.
- `craft_gate` gains the generators `craftbridge_properties`, `swift_package` and `pigeon`.
- The gate's `android` and `ios` stages: the plugin's Kotlin compiles against the parent at the pin and its JVM unit tests pass; its Swift is formatted and linted by the parent's own swift-format and SwiftLint configurations, read in the built parent and never copied, builds against the parent, and its tests pass in the simulator `CRAFT_GATE_SIMULATOR` names. Each is skipped by name on the run that has no built parent, the hosted one, and `ios` on a system that is no Mac; a tool the machine can have and lacks fails the stage with the fix. The plugin's Swift is written as the parent's configuration writes it.
- The gate's `format` stage hands `dart format` the Dart files the tree lists, so a file git ignores, such as Flutter's copy of the tree in a build folder, never fails it; and before each `flutter pub get` it runs, the gate takes out the copies of the repository's plugins Flutter left in its build folders (only ones git ignores, never through a link), so no run leaves a copy within a copy.
- The gate holds a symbolic link of the tree as a link: its listing of a repository's files names one whatever it leads to, the clean copy `publish` and `pana` judge holds it with the same target, one in a place a generator owns fails the `generated` stage, and one that leads out of the repository fails `publish` and `pana`.
- `example/` is a Flutter app that builds in release for both platforms and starts a stand-in engine; the earlier values program is `example/lib/values.dart`, run by a test of the example.
- Jobs: `CraftEngine.startJob` starts a long call as a `CraftJob` with a `progress` stream, a `result` and `cancel`, and `CraftEngine.jobs()` finds, after a hot restart, the jobs still running and those that ended meanwhile: the native side keeps a job's answer until Dart has it. A cancel that reaches a job while it runs ends it without an answer on both platforms: as cancelled, or with what its engine had already failed it with. Progress crosses on the job stream of the one Pigeon event class, sent on the main thread only, at most one event for each job every 16 ms; a job's result is the answer of the one call that runs it, and its stream closes when the result arrives.
- Frames: `CraftEngine.frameImage`, `frameBytes` and `framePng` answer one rendered frame as a `ui.Image`, as `FrameData` (its premultiplied BGRA bytes, a view of native memory the collector frees) or as a PNG file's bytes. No pixel crosses the channel, and nothing releases a frame: the native side copies it once into `malloc`ed memory that is Dart's from then on.
- The native `BridgeEngine` a Craft plugin adapts its engine to gains `job` and `frame` on both platforms, each with a default that refuses as `unsupported`, so a plugin written without them still builds; and on iOS the core's own `EngineFrame` and `EngineFrameFormat`.
- `dart run craft_gate:parent build`: the built parent of the pinned CraftBridge commit, made by the parent's own build scripts in a checkout the command owns, renamed into place read-only under `$CRAFTBRIDGE_PARENTS`.
- `dart run craft_gate:doctor`: every prerequisite checked, each one missing printed with its exact fix. Xcode, swift-format and SwiftLint, which the gate's `ios` stage needs, are among them, and the stage says the same fix.
- The preview, as data on both platforms: `PreviewController` and `PreviewHandle` (a texture id for Flutter's own `Texture`, the feed, the size in use, the status, the newest frame shown and the statistics, as listenables), `show`, a natively paced `play` with `PreviewPlayback.timeAt` for the app's own playhead, `stop`, `currentShown`, `setPixelSize` and `dispose`. A `PreviewSource` is the engine plugin's own request, which the package carries and never reads; composition times are seconds in a `double` and moments are microseconds on the clock of `Timeline.now`. The package ships no widget and no platform view, and a test fails if it exports one.
- The frame feed: the engine's own frame, with the composition's alpha, premultiplied, fitted and centred with transparent bars. On Android it is written into a `SurfaceProducer` through a hardware canvas, rendered outside the surface's lock and guarded so that a frame overtaken by a cleanup, a new size or a dispose never lands; on iOS it is copied into a buffer of the preview's own `CVPixelBufferPool`, which never grows past four buffers, behind a `FlutterTexture`. A play is paced on a thread of its own on both. The GPU feed has its seam and no implementation yet: every handle reports `frame`.
- A play that ends because the engine refuses a later frame is told to Dart: `handle.status` stays `ready` with the typed error, until the next frame drawn, and the status with the error is sent even when that frame comes before the main thread could send it.
- A Craft plugin makes its engine previewable by implementing `PreviewRequests` beside the bridge's engine; its frames are the engine's own `frame`.
- `example/` shows a preview of the stand-in engine in its own widget; `example/tool/measure_preview.dart` is what measures one on a phone.
