# effects_dart

EffectCraft's motion-graphics engine for Flutter. `effects_dart` is generated from [CraftBridge](https://github.com/ChristopherLinnett/craftbridge), the Kotlin and Swift SDKs that put EffectCraft's engine inside Android and iOS apps, and it calls those SDKs: every engine command is a typed Dart call, with live preview, export, and document state an app can build a video editor on.

It is the EffectCraft plugin of [`dart_craft`](https://github.com/ChristopherLinnett/DartCraft), the universal core of the Craft apps' Flutter plugins. An app depends on `effects_dart` alone.

An editor's timeline and inspector are built on two controllers over the document's state. `TimelineController` moves, trims, splits and reorders layers; `InspectorController` sets a layer's property values, adds, moves and removes keyframes, adds, reorders and removes effects, and writes expressions. Each call that changes the document is one undo step, a whole drag too: a drag is a `DocumentGesture`, which sends at most one call a frame and gives the value to show meanwhile as a listenable. A controller is data and calls, never a widget: the package ships none, and an app builds its own.

EffectsDart is an independent library, based on EffectCraft by the ArtCraft team (https://github.com/storytold/effectcraft).

**Status:** pre-release. Nothing is published yet.

## Working on it

```bash
flutter pub get --enforce-lockfile
dart run craft_gate:gate            # the gate: every stage
dart run craft_gate:gate format     # or the stages for what a change touches
dart run craft_gate:generate        # writes the generated command facade, lib/src/generated/
```

The gate is `craft_gate`, DartCraft's, taken at the commit `pubspec_overrides.yaml` names. Its `generated` stage and the tests that read CraftBridge need the folder of built CraftBridge parents, named in `CRAFTBRIDGE_PARENTS`. The rules every change follows are in [`AGENTS.md`](AGENTS.md).

## Licence

MIT OR Apache-2.0, at your option ([`LICENSE`](LICENSE)). See [`NOTICE`](NOTICE).
