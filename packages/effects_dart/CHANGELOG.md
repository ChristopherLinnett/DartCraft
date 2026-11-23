# Changelog

## 0.1.0

Pre-release. Nothing is published yet.

- The package, its gate and its rules.
- `EffectsEngine`, the engine's door over an `EngineTransport`: `exec`, `run`, `props`, `get`, `set`, `timings`, `replay` and `mcp`, with `ItemReference` and `RunStep`.
- The typed command facade, generated from CraftBridge's facade model: `engine.layer.addMask(...)` for each of the 727 callable commands, in `lib/src/generated/`, with `EngineTools` and `EngineCommandIds` constants, by `tool/generate.dart` (`dart run craft_gate:generate`). A number key takes an `int` or a `double`.
- An example of the facade over a stand-in transport, `example/example.dart`.
- The published package holds the library and its example: `tool/` and `test/` are left out of it.
- `dart_craft`'s public library is exported with this one, so an app adds `effects_dart` alone.
- Generated from and built against CraftBridge `add9ae4f3aa6`, which also writes the facade model the Dart facade is generated from. Its engine and its Kotlin and Swift SDKs are unchanged from `0fa303b371ca`.
