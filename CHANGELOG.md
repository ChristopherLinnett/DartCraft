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
