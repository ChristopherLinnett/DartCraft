# Rules for every change

These rules bind every change to this repository, whoever or whatever writes it. A Craft plugin repository built on this one, such as EffectsDart, follows them too and adds only what is its own.

## 1. What this is

`dart_craft` is the universal core of the Craft apps' Flutter plugins. It mirrors CraftBridge's core (`CraftBridge` in Swift, `:core` in Kotlin): everything that is the same whichever app's engine a plugin drives. One plugin for each Craft app is built on it, in a repository of its own: `effects_dart` in EffectsDart.

| Folder | What |
|---|---|
| `lib/` | The package. `lib/dart_craft.dart` is its one public library; everything else is under `lib/src/` |
| `android/`, `ios/dart_craft/` | The plugin's native side, Kotlin and Swift (Swift Package Manager only, no podspec) |
| `pigeons/` | The one Pigeon definition of the bridge |
| `example/` | A Flutter app, the one example pub.dev shows (`lib/main.dart`: start an engine and call it), that builds in release for both platforms and where the integration and native unit tests run. `lib/values.dart` is the small program of the package's values and typed errors, run by `example/test/values_test.dart`, and `lib/second_engine.dart` is what the integration tests run in a second Flutter engine of the process |
| `tool/craft_gate/` | The gate and the lint rules, a package of its own that is never published. Every Craft Dart repository runs it |
| `tool/gate.yaml` | This repository's generators |
| `parent.yaml` | The CraftBridge commit and version the package is built against |
| `.github/` | The hosted run of the gate's Dart stages on `main` |

A plugin depends on this core, never on another plugin. Code two plugins need lives here, never in one of them.

## 2. The parents

- **Depend on the parent libraries; never fork or copy them.** The native side of every call is CraftBridge's Kotlin and Swift SDKs, taken as dependencies at the commit `parent.yaml` pins. No file of CraftBridge's is copied into this repository: no Kotlin, Swift or Rust, no generated file, no documentation text.
- **Moving to a new CraftBridge is one command.** Its diff is generated files, the pin and the changelog, and nothing else. A change that would make an update need a hand edit is wrong: put the knowledge in a generator or in the parent.
- **Hand-written Dart never lists the engine's commands,** their keys or their words. Whatever names them is generated from the parent, so it cannot go stale.
- **Pins that disagree do not pass the gate.** Every repository's `parent.yaml` is well formed, and its one `craftbridge` section is read as text: a repository, a commit of 40 lower-case hexadecimal characters as git writes it, a version, and a `release` block only when it gives both `maven` and `swift`. A commit is taken as the file writes it, even one of digits that YAML would read as a number. `craft_gate` holds the one reader of the pin, which every command that needs the parent shares, and the one definition of where the built parent of a pin is: the folder `$CRAFTBRIDGE_PARENTS` names, and in it the one named by the first twelve characters of the commit. In a plugin repository, one whose own package depends on `dart_craft`, the pin names the same commit and version as the pin of the `dart_craft` pub resolved, found under any kind of dependency through pub's own package configuration; DartCraft's commit is written once, in `pubspec_overrides.yaml`: each DartCraft override there that takes it from git names the commit, quoted where YAML would read it as a number, since pub takes a ref only as text, and the two name it as one YAML anchor and its alias. Nothing else in the repository takes DartCraft from git: no section of any package's `pubspec.yaml`, its own `dependency_overrides` and an example's manifest included, and no override file but the root's. `dart_craft` always publishes its `parent.yaml`, so the rule holds for a hosted dependency too.
- **EffectCraft and every `storytold` repository are never modified,** and nothing is posted there. What the Dart side needs from a parent that the parent does not give is an additive change to CraftBridge, through CraftBridge's own review and gate.

## 3. Generated files

A generated file is committed and never edited by hand. A repository registers its generators in the `generators` section of its gate file, `tool/gate.yaml`, the one file it configures its gate in: each names itself, what it owns and the command that writes it. A generator owns a `folder`, named `generated`, inside the repository, whose files it writes whole; or one named `file`, outside any folder named `generated`, for a file a tool reads at one fixed place only, as Flutter reads a plugin's Swift package manifest only at `ios/<package>/Package.swift`. The gate runs the command in the repository's own root and hands it the place to write into as its last argument, the folder or the path of the one file, which is what lets one command serve a real write and a scratch comparison alike. A generator that reads files of the parent at the pinned commit says so with `needs: parent`, and the gate hands it the folder of the built parent of the pin, `$CRAFTBRIDGE_PARENTS/<the first twelve characters of the commit>`, as the argument before the last, so the place to write stays last. The gate finds that folder through the one reader of `parent.yaml`: no generator's command holds a path of the parent, and no generator works one out.

- **This repository's generators** are Pigeon's three (`pigeon-dart`, `pigeon-kotlin`, `pigeon-swift`, each a folder named `generated`), `craftbridge-properties` (`android/generated`) and `swift-package` (the one file `ios/dart_craft/Package.swift`, which carries the pinned commit itself and so cannot be a fixed file). Each runs one of `craft_gate`'s programs (`pigeon`, `craftbridge_properties`, `swift_package`), which every Craft plugin repository registers for its own modules with no code of its own. None of the five reads a file of the built parent, so none says `needs: parent`: the two pin files are written from `parent.yaml` alone, through its one reader, and carry that reader's own two refusals to Gradle and to the Swift manifest; so the hosted run regenerates and compares every one.
- **One writer.** `dart run craft_gate:generate` runs every generator into a scratch folder and puts what it wrote in place of what it owns only once it succeeded, so a generator that fails leaves the tree as it was. Nothing else writes a generated file, and nothing the gate runs goes through a shell.
- **A generated file says so.** Its first line is `@generated by <generator>: do not edit by hand.` in the comment form of its kind: `// @generated by …` in Dart, Kotlin and Swift, `# @generated by …` in a `.properties` file. One table in the gate says which form each kind takes, and a kind not in it, JSON the day one is asked for, is refused: a notice quoted inside a JSON string is data, not the repository claiming the file. A Swift manifest carries the notice first and `// swift-tools-version:` second, which the Swift tools accept from tools-version 6.0.
- **The gate weighs every one.** The `generated` stage regenerates every generated file into a scratch folder and compares it with the tree byte for byte, so a hand edit or a stale file fails. It fails a file in a folder named `generated`, in any case, that no generator owns; any generated file git ignores, so no `.gitignore` can hide one from a commit; any generated file marked executable, or written executable by its generator, a bit a commit holds and no kind a generator writes needs; and a generator that changes any file of the tree while it is compared, each such file named, since a comparison must leave the tree as it was. A generator that owns a file and writes none fails the stage too, as it fails `generate`. The stage tells a changed file by its change time, read before the generator starts and again when it has ended: every write moves it, a rewrite of the same bytes and a change of mode included, and no program can set it back. A file system may keep change times to a clock tick of some milliseconds, as Linux does, but a file of the tree was last changed before the gate started, more than a tick before any generator starts, so a generator's change to it always shows. So the stage promises that a generator that adds, removes or changes a file of the tree while it runs fails it, naming the file. It promises nothing about a file git ignores, which is no part of the tree, or about what a process the generator leaves running writes after the generator has ended. Whatever else writes the tree while the stage runs is named as the generator's doing, and a file changed twice within one tick during the stage, by something outside the gate or by two generators of a run that has already failed, is named for the first change alone. On Windows, where Dart answers a file's creation time instead, the stage sees a file a generator adds or removes, not one it rewrites.
- **A generator that reads the parent needs the parent built.** Where `CRAFTBRIDGE_PARENTS` is not set, the `generated` stage and `generate` refuse that by name; where the folder it names holds no parent of the pinned commit, they name the commit and the command that builds it. Either way they name the generator, do not run it and fail, and every other generator is still compared, or written. The hosted run cannot reach the private parent until the parent is released, so it holds no built parent, and it alone says so, with the one setting `CRAFT_GATE_NO_PARENT`, which the hosted workflow sets and the gate reads from the environment alone, never from a file of the repository it runs over. The gate honours it only on a run that names no folder of built parents: where `CRAFTBRIDGE_PARENTS` is set the setting leaves nothing out, so whatever starts a run with it, a shell or a workflow a repository adds of its own, cannot make a run that names that folder pass what it should fail. Where it is honoured, the `generated` stage leaves out each generator that needs the parent, names each in one line, and compares every other one; `generate` leaves none out. So the hosted run does not check that what such a generator owns is what it writes, and does not run a test that reads the parent. A gate run that names the folder of built parents checks both, or fails naming the commit to build there; one that names none fails by name unless it holds the setting, which the hosted run alone does. So every round and every merge checks both. A test that reads the parent passes `runWithoutParent()` of `craft_gate` to its `skip`, which answers by the same setting and the same rule, and never reads the environment for it itself.
- **A generator registers with the gate in the change that adds it**, by its name, what it owns and its command. No two generators share or nest what they own. A place is named by its path from the repository's root, in any spelling that resolves to it there; one that climbs out of the root, lies in git's own `.git` or is reached through a symbolic link is refused, since a run replaces what a generator owns wherever such a path leads. A repository whose `tool/gate.yaml` has no `generators` section, or that has no `tool/gate.yaml`, has no generators and the stage passes; a file in a folder named `generated` there fails all the same.

## 4. One definition of everything

No copy-paste, in code, configuration or lists. When something is needed in a second place, reuse the one definition, extend it to cover both cases, or promote it to a shared place and repoint every user. What two Craft Dart repositories share lives in this one: in `dart_craft` when an app needs it at run time, in `tool/craft_gate` when only the people working on the repositories do.

## 5. Official tooling

Where the language's or the platform's own tool answers a question, use it: `dart format`, the analyzer, `pub`, `dart doc`, pana, Pigeon, `code_builder` and `dart_style`, Gradle, the Swift Package Manager, `xcodebuild`, git. Never write a parser or a text scanner for something one of them reads. A question of syntax or of an API's behaviour is settled by running the tool, not by argument.

## 6. Never crash

A call into native code never crashes the app. Everything a parent SDK can refuse a call with reaches Dart as one of this package's typed errors, with the engine's own words. Nothing that crosses the bridge is trusted to have the shape Dart expects: it is checked, and a wrong shape is a typed error too.

## 7. The public API

- Every public name is documented; the analyzer enforces it.
- The package depends on no state-management library. State is exposed through Flutter's own listenables, so an app can wrap it in whatever it uses.
- **A translation layer, never a UI library.** The packages translate between the parent's native SDKs and Dart, and return data that Flutter builds its own widgets from: a texture id and a size for the preview, values, listenables. They ship no platform view (`UiKitView`, `AndroidView`) and no widget of their own, and neither is weighed as an option, even where it would measure faster. Widgets live in an app, and a repository's example shows them.

## 8. Words

- A comment says why the code is as it is. It never tells history, and never names an issue or a pull request.
- Nothing public holds a personal detail: no name, address or account beyond the repository's own.
- A commit and a pull request carry no attribution line.
- Every asset is original or openly licensed, and listed with its author, source and licence beside it.

## 9. The gate

`dart run craft_gate:gate [stage…]` runs the gate, every stage when none is named.

| Stage | What it holds |
|---|---|
| `format` | Every Dart file is formatted as `dart format` writes it |
| `analyze` | The analyzer finds nothing, an info included, under `tool/craft_gate/lib/analysis_options.yaml` |
| `pins` | `parent.yaml` is well formed; in a plugin repository it agrees with the pin of the `dart_craft` pub resolved, and DartCraft's commit is written once |
| `generated` | Every generated file is byte for byte what the generator that owns it writes, and nothing else lies in a folder named `generated` |
| `test` | Every package's tests pass |
| `docs` | Each published package holds the analyzer's rule that every public name is documented, and `dart doc` finds no warning or unresolved reference in it |
| `publish` | `pub publish --dry-run` has no warning, and gives no hint `tool/gate.yaml` does not name, asked of a clean copy of the tree |
| `pana` | pana, at the version the lock file pins, loses no point of a published package that `tool/gate.yaml` does not name with its reason |

- A point pana loses or a hint the dry run gives passes only when `tool/gate.yaml` names it, with the reason it cannot be earned or mended yet. An allowance that matches nothing fails its stage in turn, so the file cannot leave something undone lying in it. The gate file holds three sections, `generators`, `pana` and `publish`, and a key that is none of them fails every stage that reads the file.

- `dart run craft_gate:generate` is the one writer of generated files. It runs every generator the repository registers and takes no argument: there is nothing to name, and a generated file is never written one generator at a time.
- A change runs the stages for what it touches while it is built and reviewed, and all of them before it merges.
- A stage is added in the change that adds what it checks, and is proven by a plant: break what it guards, see the stage fail naming the file, put it back exactly.
- A rule that no test or stage fails without is no rule yet. Write the check with the rule.
- Dependencies resolve as `pubspec.lock` names them. A lock file changes only in a change that means to move a version.

## 10. Nothing is published

No package is published to pub.dev, no tag is pushed and no GitHub release is made until the owner decides it. `pub publish` is run with `--dry-run`, and only through the gate. The repository stays private until the owner makes it public.

## 11. How work runs

- Work is issues on the GitHub Project, with blocked-by links as the dependency tree. An issue states the action to take and how it is accepted. A decision is recorded as the issue it leads to, never as a file here.
- Each change is built in its own worktree, on a branch cut from `origin/main`, and merges to `main` by squash as soon as its review clears. Its pull request closes its issue.
- A change is its issue's whole acceptance, with a proof for each line.

## 12. The native side

- **One definition of the bridge:** `pigeons/bridge.dart`. Every method is `@async` on the serial background task queue, and engine JSON crosses as `Uint8List`, never `String`, `Map` or `List` (`test/pigeon_definition_test.dart` reads the definition through Pigeon's own parser and fails otherwise).
- **Threads.** Each parent engine has one thread, which resumes every call, so a body never encodes a reply before leaving it. Kotlin: every body runs inside `onIo`, the one `withContext(Dispatchers.IO)`, and the Kotlin unit tests hold every method of the bridge to it, failing when the bridge gains a method they do not cover. On a device the integration tests ask the stand-in engine which threads the bridge used it from, and what dispatched each call that can suspend, since a thread's name does not tell the IO dispatcher from the default one: a timed test does not show a missing hop on a phone, which produces the bytes of a 10 MB reply in about ten milliseconds. On iOS they read where `recovery` ran, the one call of an engine that shows a Swift body's thread. Swift: the host's methods are nonisolated `async` and never block; `CraftBridgeHost` is a class of its own, because the plugin class conforms to Flutter's main-actor protocol.
- **Engines.** A Craft plugin registers its engine's starter under its app's noun (`EngineRegistry.register`) when it attaches. The registry is the process's, idempotent and never emptied on detach. The core holds each started engine under a handle, ends a Flutter engine's engines when it detaches, and names no Craft app. On iOS the core's module exposes no engine type and the parent's request call is package-level, so a plugin adapts its engine to the core's `BridgeEngine` protocol; Android has the same shape (and `Engine.asBridgeEngine()` for the parent's own).
- **Failures** cross as a report of three parts (kind word, the parent's own sentence, the failure's parts) that `CraftException.fromReport` reads. The one Kotlin `when` and the one Swift `switch` that make it have no default, so a kind the parent adds does not compile until Dart has a type for it, and `test/parent_error_kinds_test.dart` reads the parent's boundary at the pin, in the built parent the pin's reader finds: it is skipped only on the run that says it has none (`runWithoutParent`), and fails naming the fix on any other run without one.
- **Writing.** `encodeJson` in `lib/src/json_values.dart` is the one writer of the JSON that crosses to an engine, and the one check of it. It writes a whole number whole, whether an `int` or a `double` holds it, as the parent's Kotlin and Swift writers do: an engine reads an id, a count or an index as an integer, and `3.0` is none to it. Nothing that sends JSON to an engine writes it with `jsonEncode`.
- **Decoding.** `lib/src/json_decoding.dart` is the one helper and holds both limits, one for a reply and one for an `mcp` line; `CraftEngine.request` holds a reply to the first and `CraftEngine.mcpJson` a line's reply to the second.
- **Tests.** The stand-in engine (`example/android/app/src/main/kotlin/…/StandInEngine.kt`, `example/ios/Runner/StandInEngine.swift`) registers through the same registry. In `example/` (with `CRAFTBRIDGE_PARENTS`, `JAVA_HOME` of JDK 21 and `ANDROID_HOME` set, and one build at a time):
  - Kotlin unit tests: `cd example/android && ./gradlew :app:testDebugUnitTest`
  - Swift tests: `flutter build ios --simulator --debug --no-codesign`, then `cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner -destination 'platform=iOS Simulator,id=<simulator>' -only-testing:RunnerTests CODE_SIGNING_ALLOWED=NO`
  - Integration tests: `flutter test integration_test -d <device>` (on Android they start a second Flutter engine in the process, through the example's own native side)
  - Release builds: `flutter build apk --release` and `flutter build ios --release --no-codesign`
- **The parent's own engine.** The core alone cannot start one: the only constructor of the boundary's `Engine` is `start_effects_engine`, in the EffectCraft module. Tests of the parent's own engine belong to the effects plugin.
