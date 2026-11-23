# dart_craft

The universal core of the Craft apps' Flutter plugins. It is the Dart side of [CraftBridge](https://github.com/ChristopherLinnett/craftbridge), the Kotlin and Swift SDKs that put the Craft apps' engines inside Android and iOS apps: `dart_craft` mirrors CraftBridge's core, and one plugin for each app is built on it. The first is `effects_dart`, for EffectCraft's motion-graphics engine.

An app depends on a plugin, such as `effects_dart`, and gets this package with it.

**Status:** pre-release. Nothing is published yet.

## Working on it

```bash
flutter pub get --enforce-lockfile
dart run craft_gate:gate            # the gate: every stage
dart run craft_gate:gate format     # or the stages for what a change touches
```

The gate is the package in [`tool/craft_gate`](tool/craft_gate), which every Craft Dart repository runs. The rules every change follows are in [`AGENTS.md`](AGENTS.md).

## Licence

MIT OR Apache-2.0, at your option ([`LICENSE`](LICENSE)). See [`NOTICE`](NOTICE).
