# DartCraft

DartCraft carries the Craft apps' engines into Flutter apps. It is the Dart side of [CraftBridge](https://github.com/ChristopherLinnett/craftbridge), the Kotlin and Swift SDKs that put the Craft apps' engines inside Android and iOS apps. Two packages live here, each kept fit to publish, one pub workspace, one gate:

| Package | What |
|---|---|
| [`dart_craft`](packages/dart_craft/README.md) | The universal core: every engine call the same whichever app's engine a plugin drives, as typed Dart |
| [`effects_dart`](packages/effects_dart/README.md) | The EffectCraft plugin: motion graphics — every engine command, live preview, export, and document state for building a video editor |

An app depends on a plugin, such as `effects_dart`, and gets the core with it. Each package's own README says how it is used.

**Status:** pre-release. Nothing goes to pub.dev: an app takes the packages from GitHub, as below.

## Use it from GitHub

An app takes both packages from the DartCraft repository. Its `pubspec.yaml` gets these lines, the first entry under the `dependencies:` it has already, and no others:

```yaml
dependencies:
  effects_dart:
    git:
      url: https://github.com/ChristopherLinnett/DartCraft
      path: packages/effects_dart
      ref: <commit>

dependency_overrides:
  dart_craft:
    git:
      url: https://github.com/ChristopherLinnett/DartCraft
      path: packages/dart_craft
      ref: <commit>
```

`<commit>` is the same in both places: the full id of a commit, such as the one `git ls-remote https://github.com/ChristopherLinnett/DartCraft refs/heads/main` prints, or the tag of a release. It is never a branch, which would move under the app. Pub does not compare the two: where they differ it says nothing, and only a native build fails, when they pin two CraftBridge commits. The second entry is there because `effects_dart` names `dart_craft` by its version alone, as a published package must, and pub would look for that version on pub.dev. The app needs Flutter 3.50 or later, git must be able to read the repository, and the app then sets what [`effects_dart`'s README](https://github.com/ChristopherLinnett/DartCraft/blob/main/packages/effects_dart/README.md) says an Android app and an iOS app must set.

Whether the machine needs anything more depends on the `parent.yaml` at the root of the repository at that commit:

- **With a `release` block:** nothing. Gradle and the Swift Package Manager take CraftBridge's libraries from its release.
- **Without one:** CraftBridge's libraries at the commit it pins, built once, on a Mac, by the commands below. One build makes the libraries of both platforms, so an app of one alone needs all of it too: Xcode with its iOS platform, the Android SDK with an NDK, JDK 21 and Rust. It takes about 20 minutes on an Apple M5 Max, longer on a slower Mac, and leaves a `.checkouts` folder of build state under `$CRAFTBRIDGE_PARENTS`: about 35 GB on a Mac that had built many parents. A finished parent reads nothing of that folder, so it may be deleted whenever nothing is building, and a build that finds it gone clones again. An Android app on a machine that is no Mac copies only part of the finished folder from a Mac that built one: nothing beyond the folder's `maven` folder was needed to build for Android, proved with the built parent held to that one folder alone. Put it in `$CRAFTBRIDGE_PARENTS`, in a folder named by the first twelve characters of CraftBridge's commit.

```bash
git clone https://github.com/ChristopherLinnett/DartCraft && cd DartCraft
git checkout <commit>
export CRAFTBRIDGE_PARENTS="$HOME/craftbridge-parents"
flutter pub get
dart run craft_gate:doctor        # what the machine lacks, each with its fix
dart run craft_gate:parent build  # the libraries, into $CRAFTBRIDGE_PARENTS
```

A build that stops for something the machine lacks names CraftBridge's own doctor, which gives the fix, and goes on from there when it is run again. The variable must be set in every shell that starts Flutter, Gradle or Xcode for the app (an IDE sees it only when started from such a shell); a build without it is refused in words that say so.

## The repository

- One `parent.yaml` at the root pins the CraftBridge commit and version the whole repository is built against.
- One gate checks everything: `dart run craft_gate:gate` runs ten stages over both packages — format, analyze, pins, generated files, tests, docs, publish, pana, and the native Android and iOS stages.
- One command moves the whole repository to another CraftBridge commit: `tool/update.sh <craftbridge-commit>`. Its diff is the pin, the generated files of both packages, both versions and both changelogs, the plugin's constraint on the core, which follows the core's version, and the lock file pub writes: nothing else.
- The rules for working here are in [`AGENTS.md`](AGENTS.md); each package adds only its own in its own folder.

## Working on it

Every command runs at the repository's root, over both packages:

```bash
flutter pub get --enforce-lockfile  # the one workspace: both packages, both examples and the gate
dart run craft_gate:gate            # the gate: every stage
dart run craft_gate:gate format     # or the stages for what a change touches
dart run craft_gate:generate        # rewrite every generated file; nothing else writes one
dart run craft_gate:doctor          # what the machine is missing, each with its fix
dart run craft_gate:parent build    # the parent of the pin, into $CRAFTBRIDGE_PARENTS
tool/update.sh <craftbridge-commit> # move to another CraftBridge commit: the pin, the generated files, both versions, both changelogs
tool/update.sh --release <version>  # release the pin as it stands: the pin's release block and the regenerated files that name the parent
```

The gate's `android` and `ios` stages build and test every plugin's Kotlin and Swift in each example app that builds it: `packages/dart_craft/example`, whose native side registers the stand-in engine, and `packages/effects_dart/example`, which starts EffectCraft's own. They need the built parent and each platform's toolchain: a machine that lacks a tool it can have fails the stage with the fix, an app whose test run ran no test, every test skipped or none written, fails it too, and a stage is skipped, by name, only on the hosted run and, for `ios`, on a system that is no Mac. `ios` runs its tests in the simulator `CRAFT_GATE_SIMULATOR` names, and a run that names none is shown the machine's simulators with the words that name each. `ios` boots that simulator before the first app's tests and shuts it down after the last, unless it was running already. Where it is still too busy to launch an app, and no test has run, `ios` runs that app's tests once more, and says so; every other failure stays one. The integration tests need a device and are run by hand ([`AGENTS.md`](AGENTS.md), "The native side", and each package's own `AGENTS.md`).

A generated file is committed, never edited by hand: `dart run craft_gate:generate` writes whatever the `generators` section of `tool/gate.yaml` registers, and the gate's `generated` stage regenerates every one of them and compares it with the tree byte for byte, so an edit by hand fails it. The gate is the package in [`tool/craft_gate`](tool/craft_gate). The rules every change follows, and how a generator is registered, are in [`AGENTS.md`](AGENTS.md).

The built CraftBridge parents live in the folder `$CRAFTBRIDGE_PARENTS` names, one for each commit, named by the first twelve characters of the commit. `dart run craft_gate:parent build` makes the one `parent.yaml` pins: it clones CraftBridge into `.checkouts/` under that folder, a clone of its own and the only checkout it ever checks a commit out in, builds there with the parent's own scripts, one build at a time, and renames the finished folder into place, read-only; a parent that is built already is left as it is. A build that is killed leaves its lock behind, and the next run says how to see whether it is still at work and what to remove. `dart run craft_gate:parent build <commit> --checkout <folder>` builds in a checkout of your own instead, as it stands: it is refused unless it stands at the commit with no change to a tracked file. `dart run craft_gate:doctor` names whatever the machine lacks for working here, each with its exact fix, and changes nothing. The commands these two print for you to run hold your folders' paths in double quotes, where a shell reads a `$`, a backquote, a double quote and a backslash as something else: keep those four out of the names of the folders you give them.

`tool/update.sh <craftbridge-commit>` moves the whole repository to another commit of CraftBridge's `main` by calling `dart run craft_gate:update`, the same command where there is no `bash`. It builds that parent if its folder is absent and has the parent's own program say what changed in its API surface, both before anything is written; then it writes `parent.yaml`, rewrites every generated file of both packages, writes each package's changelog entry, raises each package's version (`0.1.0` becomes `0.2.0`), the core's last, with the plugin's constraint on the core following it, and runs the gate last, on the tree it leaves, so a move needs what the gate needs: on a Mac `CRAFT_GATE_SIMULATOR` names the simulator the `ios` stage runs its tests in, and a run that names none is refused with the gate's own words before anything is built or written. The other tools the native stages need, the Android SDK, JDK 21, swift-format and SwiftLint, are found only when the gate runs: the move then stands whole in the tree, to gate again with `dart run craft_gate:gate` once the machine has them (`dart run craft_gate:doctor` names each beforehand). It ends 0 when the move stands, or when the commit is the pin and nothing changed; 2 when the surface change is breaking, so the next release is a major version; 1 when it refused or a step failed, naming it and what to run once its cause is mended, with the move left in the tree. Commit each move before the next: a move that stopped before its end, or whose recordings or generators failed, is finished by running it again once the cause is mended, never committed as it stands, where it would pass for a move that was made (one stopped during the gate is whole, and is gated by hand); and one that stands uncommitted refuses any other.

`tool/update.sh --release <version>` releases the pin as it stands, moving nothing. Run it in this order: first the parent's own release, a GitHub release of CraftBridge at the tag of its version (a release here is refused by name until git can read that tag), then this command, its result committed, and then this repository's own GitHub release at the tag of its version. Nothing goes to pub.dev: an app takes both packages from this repository by git, with the lines under "Use it from GitHub" at the top of this README. It writes `parent.yaml`'s `release` block, the two places a released parent comes from: `maven`, where its Kotlin libraries are, with `pattern`, how their files lie there where it is no Maven repository, and `swift`, its Swift package. They are the parent's and come with its release, so nothing here chooses one: the first release reads them from the file the parent's release says them in, `craftbridge-release.json`, an asset of it, and is refused by name, with the tree as it was, where that file is not there or is of another commit or version than the pin; a later release takes them from the block. `--maven central` or `--maven <repository-url>`, and `--swift <swift-package-url>`, override either place. The release regenerates the files of both packages that name the parent in released form: the Gradle script takes the modules from the `maven` place and each Swift manifest takes the exact version from the `swift` url, so none reads `CRAFTBRIDGE_PARENTS` nor asks for a built parent. The version must be the one the pin gives, since a release is of the pinned commit at the version that commit gives, and a release that stands already changes nothing and says so, ending 0. Then the gate runs, every stage, as it does last for a move. While pub.dev holds no `dart_craft` at the version its manifest gives, the lines of `tool/gate.yaml` that say `unpublished: dart_craft` let it the points its absence costs the plugin, and a release edits nothing there: the `publish` stage keeps every package fit for pub.dev as it stands. A repository that stands released moves to a later released parent by `tool/update.sh <craftbridge-commit>`, the first form again: the `release` block stays, the commit must give a later version whose tag the block's Swift package holds, and the diff is what a move's is, with the pin files in the released form. A move and a release are each a commit of their own: neither runs over one of the other, or a move over a move, that is not committed.
