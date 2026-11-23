# Rules for every change

EffectsDart is a Craft plugin repository built on DartCraft, and follows **DartCraft's `AGENTS.md`** word for word: https://github.com/ChristopherLinnett/DartCraft/blob/main/AGENTS.md. Read it first. This file adds only what is this repository's own.

## 1. What this is

`effects_dart` is the EffectCraft plugin of `dart_craft`. It mirrors CraftBridge's EffectCraft plugin (`CraftBridgeEffects` in Swift, `:effects` in Kotlin): the generated command facade, the engine an app holds, templates, the document's state, and the controllers an editor is built on. An app depends on this package alone and gets `dart_craft` with it.

| Folder | What |
|---|---|
| `lib/` | The package. `lib/effects_dart.dart` is its one public library; everything else is under `lib/src/` |
| `lib/src/generated/` | The typed command facade, written by `tool/generate.dart`. Never edited by hand |
| `lib/src/controllers/` | The controllers an editor is built on, and the gesture every drag of theirs is (§5). No widget, and no import of a library that holds one |
| `tool/` | The generator (`tool/generate.dart`, its parts in `tool/generator/`) and the gate file `tool/gate.yaml`, which registers it and names what the gate may let pass. Not part of the published package |
| `test/` | The tests, the generator's among them. Not part of the published package |
| `example/` | A first use of the facade, over a stand-in transport, which a test runs. The example editor takes its place when it is built |
| `parent.yaml` | The CraftBridge commit and version the package is generated from and built against |
| `pubspec_overrides.yaml` | Where `dart_craft` and `craft_gate` come from until `dart_craft` is on pub.dev: DartCraft's repository, at one commit, written once |
| `.github/` | The hosted run of the gate's Dart stages on `main`, which is DartCraft's workflow |

## 2. Its parents

- **CraftBridge,** at the commit and version `parent.yaml` pins, which are the ones the pin of the `dart_craft` pub resolved names: the gate's `pins` stage refuses a disagreement.
- **DartCraft,** at one commit, written once. `pubspec_overrides.yaml` takes `dart_craft` and `craft_gate` from DartCraft's repository and names the repository and the commit each as one YAML anchor, which the second override takes by its alias; `pubspec.yaml` names no commit, and the `pins` stage refuses a second writing of it. Moving DartCraft is that one line and `flutter pub get`, which writes `pubspec.lock`.
- Everything here that could live in `dart_craft` does: this package holds only what is EffectCraft's.

## 3. The gate

The gate is DartCraft's `craft_gate`, at the pinned commit: `dart run craft_gate:gate [stage…]`. This repository holds no gate code of its own. A check this repository needs is added to `craft_gate`, in DartCraft, and reaches this repository when the pin moves.

`tool/gate.yaml` is what this repository tells its gate: its generator, and each hint of the publish dry run and each point of pana that may pass, with its reason. Every one of them waits for `dart_craft` to be on pub.dev, and none is allowed for anything this repository can mend itself.

The `generated` stage and the tests that read the parent need the folder of built CraftBridge parents, named in `CRAFTBRIDGE_PARENTS`. Where it is not named they fail by name; the hosted run alone, which has no built parent, leaves them out and says so.

## 4. The generated facade

`engine.layer.addMask(layer: 3, shape: LayerAddMaskShape.ellipse)` is generated: `tool/generate.dart` reads the facade model (`model/facade-model.json`) and the engine surface (`model/api-surface.json`) of the CraftBridge commit `parent.yaml` pins, and writes `lib/src/generated/`, one file for each namespace. Names, grouping, order and documentation are the model's; the generator decides only how Dart spells a name it reserves, which Dart type a key type takes (`tool/generator/key_types.dart`), and what a Dart type cannot nest (an enum is named after its namespace).

- **Regenerate with `dart run craft_gate:generate`,** which is the only writer of the folder, and never edit a file in it: the gate's `generated` stage compares every file byte for byte. A new CraftBridge is a new `parent.yaml` commit and a regeneration, and the diff is the generated files, the pin and the changelog.
- **The gate hands the generator the built parent.** Its entry in `tool/gate.yaml` says `needs: parent`, so the gate finds the folder of the built parent of the pin and passes it before the place to write. The generator reads `model/facade-model.json` and `model/api-surface.json` there, and reads neither `parent.yaml` nor the environment: an unset `CRAFTBRIDGE_PARENTS` and a parent that is not built are the gate's to refuse, and a folder that holds no model is the generator's.
- **A test that reads the parent** passes `runWithoutParent()` of `craft_gate` to its `skip`, and asks for the folder inside its body, through the gate's one reader of the pin.
- **The engine's tools and the command ids are generated constants** (`EngineTools`, `EngineCommandIds`), and `FacadeCounts` holds what was written. Hand-written Dart never writes a tool name or a command id as a string, and the facade's typed methods are how it calls a command. There are two exceptions to the second. A round of the document's state is one `mcp` line: it names the tools it calls, and `jobs.list`, the one command it runs through a tool, by those constants (`lib/src/state/document_reads.dart`). And a step of the engine's own batch command is data no typed method writes: a controller names the step's command by its constant and writes the step's keys beside the call (§5). `test/generated_facade_test.dart` fails on a string under `lib/`, outside the generated folder, that can be nothing else: one equal to a command id, which holds a dot, or to a tool of several words, which holds an underscore.
- **A tool whose name is one plain word is named through its constant too, and review holds it,** because no test can. Such a name (`EngineTools.undo`, `EngineTools.history`) is also the word a reply's key or an app's own text is spelled as, so a string equal to it names nothing by being so. The test tells these apart by the name's shape (`isPlainWord` in `test/support/hand_written_names.dart`), never by a list of them. Under `lib/src/state/` and `lib/src/controllers/` a test holds the plain words as well (`test/state/engine_names_test.dart`): neither reads a reply by a key spelled as one.
- **The generator refuses, naming what it found,** a schema version, key type or SDK type it does not know; two names Dart would merge; a command or a namespace below another named as a type a key can take, such as `bool`, whichever keys its own namespace has today, and an enum value named as a type every enum type is written with: inside its class the name would stand in for the type; a name that is not a member's or a type's as the model writes one (letters and digits, a member's first a lower-case letter, a type's a capital); and a model whose methods are not the surface's callable commands.
- **A number key takes a `num`,** so a call passes an `int` where the engine counts and a `double` where it measures. The engine reads a count, an index or an id only as a whole number written with no decimal point.
- **`tool/` and `test/` each hold a `.pubignore` that names everything in them,** so an app that adds the package gets what the generator wrote and never the generator or a test. `test/published_package_test.dart` holds the two files.

## 5. The controllers

`TimelineController` and `InspectorController` turn what an editor's view is told into calls of the document's engine, and `DocumentGesture` is the one drag both are built on. `DocumentController` holds what they share.

- **A controller is data and calls, never a widget.** Nothing under `lib/src/controllers/`, nor any source it reaches by a relative import, imports a library of Flutter but its foundation and its scheduler, and nothing the package exports from the folder is a widget, a widget's state or element, or a render object. `test/controllers/no_widget_test.dart` holds both. What a view shows comes from the document's slices and from a gesture's `pending`.
- **Run a command before a method calls it.** What a command takes, answers and refuses, what one undo takes back and what the slices read afterwards are learned from the engine's own command line at the pinned commit (`effectcraft-cli`, built with the parent), never from its source or its description alone. The engine takes keys it does not act on with no refusal: a `merge` that is not text folds nothing, a place written with a decimal point is read as no place, and `comp` names the composition a command acts in for most commands and is ignored by a few.
- **Every call that changes the document is one undo step,** and one that changes nothing makes none, as the engine has it. A drag's calls carry one text key as `merge`, from `DocumentGesture.undoStepKey`, which the engine folds into one step. Where one step takes several commands the controller sends the engine's batch command, a list of `RunStep`s with the name of the step: a split and the removal of a keyframe open their composition first, because the engine splits at the active composition's playhead and selects keyframes in the active composition alone, and leave it the active one, an undo too: the engine answers which composition is active only to a command that refuses when none is, so no batch can make the one before active again.
- **A gesture** sends at most one call a frame, and none while its call before is unanswered; it is one `burst` of the document from its making to its end; it ends that burst however it ends (`end`, `cancel`, `dispose`, the dispose of its controller or of its document, a call the engine refuses); it asks for a frame only while a value waits to be sent; what it shows is its own `pending`, which is `null` again only once a round has read every slice, the ones another burst held back among them; and a `cancel` takes the gesture's own undo step back, which it tells by the engine's history read before its first call and again at the cancel, and by the calls the document's door counted meanwhile: it undoes nothing when the gesture made no step, or when another call was made beside it. `test/controllers/document_gesture_test.dart` holds each.
- **What the engine refuses is thrown,** as the typed error the transport gave, from the call's future. A controller answers what the engine answered, read by the type it must have, and never a value of its own making.
- **The tests' replies are the engine's.** `test/fixtures/ct.timeline.*` and `ct.inspector.*` are two sessions of the engine's command line: `<name>.steps.jsonl` is the recipe, the lines `effectcraft-cli mcp --empty` was sent, and `<name>.replies.jsonl` what it answered, line for line. The stand-in (`test/support/recorded_session.dart`) answers a command only with the next one the session recorded, with the same parameters, and a round with what was read at that point. A new operation is recorded by adding its lines to the recipe and running it again; `test/state/fixtures_test.dart` holds each file to the index beside it.
