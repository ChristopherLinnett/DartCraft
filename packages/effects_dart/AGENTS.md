# Rules for every change

EffectsDart is a Craft plugin repository built on DartCraft, and follows **DartCraft's `AGENTS.md`** word for word: https://github.com/ChristopherLinnett/DartCraft/blob/main/AGENTS.md. Read it first. This file adds only what is this repository's own.

## 1. What this is

`effects_dart` is the EffectCraft plugin of `dart_craft`. It mirrors CraftBridge's EffectCraft plugin (`CraftBridgeEffects` in Swift, `:effects` in Kotlin): the generated command facade, the engine an app holds, templates, the document's state, and the controllers an editor is built on. An app depends on this package alone and gets `dart_craft` with it.

| Folder | What |
|---|---|
| `lib/` | The package. `lib/effects_dart.dart` is its one public library; everything else is under `lib/src/` |
| `parent.yaml` | The CraftBridge commit the package is generated from and built against |
| `pubspec_overrides.yaml` | Where `dart_craft` comes from until it is on pub.dev: its repository, at one commit |
| `.github/` | The hosted run of the gate's Dart stages on `main`, which is DartCraft's workflow |

## 2. Its parents

- **CraftBridge,** at the commit `parent.yaml` pins. `dart_craft`'s own pin of CraftBridge must be the same commit.
- **DartCraft,** at one commit, named where pub reads it: the `dart_craft` override in `pubspec_overrides.yaml` and the `craft_gate` dev-dependency in `pubspec.yaml`. The two name the same commit.
- Everything here that could live in `dart_craft` does: this package holds only what is EffectCraft's.

## 3. The gate

The gate is DartCraft's `craft_gate`, at the pinned commit: `dart run craft_gate:gate [stage…]`. This repository holds no gate code of its own. A check this repository needs is added to `craft_gate`, in DartCraft, and reaches this repository when the pin moves.
