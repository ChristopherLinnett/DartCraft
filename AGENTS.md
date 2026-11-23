# Rules for every change

These rules bind every change to this repository, whoever or whatever writes it. A Craft plugin repository built on this one, such as EffectsDart, follows them too and adds only what is its own.

## 1. What this is

`dart_craft` is the universal core of the Craft apps' Flutter plugins. It mirrors CraftBridge's core (`CraftBridge` in Swift, `:core` in Kotlin): everything that is the same whichever app's engine a plugin drives. One plugin for each Craft app is built on it, in a repository of its own: `effects_dart` in EffectsDart.

| Folder | What |
|---|---|
| `lib/` | The package. `lib/dart_craft.dart` is its one public library; everything else is under `lib/src/` |
| `tool/craft_gate/` | The gate and the lint rules, a package of its own that is never published. Every Craft Dart repository runs it |
| `parent.yaml` | The CraftBridge commit the package is built against |
| `.github/` | The hosted run of the gate's Dart stages on `main` |

A plugin depends on this core, never on another plugin. Code two plugins need lives here, never in one of them.

## 2. The parents

- **Depend on the parent libraries; never fork or copy them.** The native side of every call is CraftBridge's Kotlin and Swift SDKs, taken as dependencies at the commit `parent.yaml` pins. No file of CraftBridge's is copied into this repository: no Kotlin, Swift or Rust, no generated file, no documentation text.
- **Moving to a new CraftBridge is one command.** Its diff is generated files, the pin and the changelog, and nothing else. A change that would make an update need a hand edit is wrong: put the knowledge in a generator or in the parent.
- **Hand-written Dart never lists the engine's commands,** their keys or their words. Whatever names them is generated from the parent, so it cannot go stale.
- **EffectCraft and every `storytold` repository are never modified,** and nothing is posted there. What the Dart side needs from a parent that the parent does not give is an additive change to CraftBridge, through CraftBridge's own review and gate.

## 3. Generated files

A generated file is committed and never edited by hand. Only its generator writes it, into a folder named `generated`, and its first line says which generator wrote it. The gate regenerates every such file and compares it byte for byte with the tree, so a hand edit or a stale file fails. A generator registers with the gate in the change that adds it.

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
| `test` | Every package's tests pass |
| `publish` | `pub publish --dry-run` has no warning for a published package, asked of a clean copy of the tree |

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
