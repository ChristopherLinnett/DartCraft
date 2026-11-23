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
- `example/` is a Flutter app that builds in release for both platforms and starts a stand-in engine; the earlier values program is `example/lib/values.dart`, run by a test of the example.
