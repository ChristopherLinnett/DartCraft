# effects_dart

EffectCraft's motion-graphics engine for Flutter. `effects_dart` is generated from [CraftBridge](https://github.com/ChristopherLinnett/craftbridge), the Kotlin and Swift SDKs that put EffectCraft's engine inside Android and iOS apps, and it calls those SDKs: every engine command is a typed Dart call, with live preview, export, and document state an app can build a video editor on.

It is the EffectCraft plugin of [`dart_craft`](https://github.com/ChristopherLinnett/DartCraft), the universal core of the Craft apps' Flutter plugins. An app depends on `effects_dart` alone.

EffectsDart is an independent library, based on EffectCraft by the ArtCraft team (https://github.com/storytold/effectcraft).

**Status:** pre-release. Nothing is published yet.

## Working on it

```bash
flutter pub get --enforce-lockfile
dart run craft_gate:gate            # the gate: every stage
dart run craft_gate:gate format     # or the stages for what a change touches
```

The gate is `craft_gate`, DartCraft's, taken at the commit `pubspec.yaml` names. The rules every change follows are in [`AGENTS.md`](AGENTS.md).

## Licence

MIT OR Apache-2.0, at your option ([`LICENSE`](LICENSE)). See [`NOTICE`](NOTICE).
