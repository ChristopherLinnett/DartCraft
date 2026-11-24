# dart_craft

The universal core of the Craft apps' Flutter plugins. It is the Dart side of [CraftBridge](https://github.com/ChristopherLinnett/craftbridge), the Kotlin and Swift SDKs that put the Craft apps' engines inside Android and iOS apps: `dart_craft` mirrors CraftBridge's core, and one plugin for each app is built on it. The first is `effects_dart`, for EffectCraft's motion-graphics engine.

An app depends on a plugin, such as `effects_dart`, and gets this package with it.

**Status:** pre-release. Nothing is published yet.

## What an app must set

`dart_craft` is a Flutter plugin for Android and iOS. An app that depends on a plugin built on it (`effects_dart`) sets
only this, and nothing else: no repository, Podfile, SwiftPM switch or variable.

- In `android/app/build.gradle.kts`: `compileSdk = 37`, `minSdk = 29`, and in `defaultConfig`
  `ndk { abiFilters.clear(); abiFilters += listOf("arm64-v8a", "x86_64") }`, the ABIs the parent's native library is
  built for.
- The iOS deployment target 17.0 for the Runner target.
- Only an app that builds for a generic simulator (`flutter build ios --simulator`, or Xcode's "Any iOS Simulator
  Device"): `EXCLUDED_ARCHS[sdk=iphonesimulator*]=x86_64` in `ios/Flutter/Debug.xcconfig` and `Release.xcconfig`.
  `flutter run` and `flutter test` on an Apple-silicon simulator need nothing.
- The simulator does not run on an Intel Mac. Swift Package Manager is Flutter 3.50's default, and the iOS side has no
  podspec: an app that turns it off is refused.

Before the parent has a release, the plugin finds the Kotlin and Swift libraries of the pinned CraftBridge commit in a
folder named by the environment variable `CRAFTBRIDGE_PARENTS`, which must be set in the shell that starts Gradle and
Xcode (an IDE sees it only when started from such a shell); a build without it is refused with these words.

## Using it

```dart
final engine = await CraftEngine.start('effects'); // the noun of the Craft app, which its plugin registers
final reply = await engine.request('exec', {'command': 'comp.new'}); // any method of the engine
```

Every call is a future of JSON values, and every failure is a `CraftException`. Parameters are written by
`encodeJson`, the one writer of what crosses: a whole number is written whole (`3.0` as `3`) whether an `int` or a
`double` holds it, because an engine reads an id, a count or an index as an integer. A reply larger than
`replyInlineLimit` bytes is decoded on another isolate (`decodeJson` is the one helper, and an `mcp` line has its own,
lower limit, which `mcpJson` holds a line's reply to). **A reply of more than `maxReplyBytes` (16 MiB, 16,777,216 bytes)
is refused natively, before any of it is copied,** with a `ReplyTooLargeException` holding the reply's `size` and the
`limit`. **The engine has done the work by then:** a command that changed the document has changed it, and only its
answer did not cross, so an app asks for what it needs in smaller parts and does not repeat the call. The engine and
the app go on, and the next call answers. The limit holds for a request's reply, an `mcp` reply, a job's result and a
recovery report alike. It was set when every reply crossed by the channel, held in memory several times over on its
way to Dart: on an Android emulator whose heap may grow to 192 MB replies through 48 MB came back and a 56 MB one ended
the app, with an `OutOfMemoryError` no plugin code can catch; an iPhone 12 Pro, walking up the sizes, carried 384 MB,
and the next, 448 MB, never answered. **A reply above 1 MiB (`nativeReplyBytes`) crosses as native memory, as a frame does,** so the
channel's own copies of it, which on Android sit in a heap that may have little room and end the app with an error
nobody can catch, are never made. On a Xiaomi 17 Pro Max (a 256 MiB heap, in release) a reply at the limit ended the app
with 192 MiB of the heap held; it now comes back with 216 MiB held, and with 224 MiB it is a typed
`InternalErrorException` and the app goes on. **One copy remains in the Android heap:** the parent's engine answers its
reply as a `String`, so the reply is in the heap once, as that string, before this package sees it, and a heap too full
for that one copy fails in the engine; the parent would have to answer bytes or native memory to remove it. Which
allocation runs out first decides what an app meets: on an API 29 emulator's 48 MB heap, walking up the sizes, 12 MB
failed in the stand-in engine's own allocation of the reply, a typed `InternalErrorException` with the app going on. A failure's
words cross too, so each of its texts is cut to `maxFailureTextBytes` (64 KiB), ending with a note that says so, and
the failure keeps its kind. A frame is no reply: its pixels are memory Dart is handed, and only its address crosses,
so a frame of any size the engine can make comes back. `example/tool/measure_replies.dart` walks the sizes on a device
and prints one line for each. After a hot restart, `CraftEngine.running()` finds the engines the native side still holds. The package ships no widget and no
platform view.

A call that runs for a while, such as an export, is a job:

```dart
final job = await engine.startJob('export', {'output': path});
job.progress.listen((progress) => print('${progress.done} of ${progress.total}')); // at most one report every 16 ms
final reply = await job.result; // the engine's reply, or the CraftException the job failed with
await job.cancel();             // from anywhere: a job it stops ends with a CancelledException
```

The native side runs the job, so it outlives the Dart code that started it: after a hot restart `engine.jobs()` finds
the jobs still running, each with its progress, its result and its cancel, and the jobs that ended while the code
restarted, each with its result. A job's progress stream closes when its result arrives. A cancel that reaches a job
before it has ended always ends it without an answer, on both platforms: as cancelled, or with what its engine had
already failed it with.

### What ends what

| What happens | Engines | Jobs | Previews | Frames held as bytes |
|---|---|---|---|---|
| `engine.shutDown()` | that engine ends | one still running fails with a `CancelledException`, the answers it kept are dropped, and one started later fails as `not-started` | its previews are `unavailable`, their plays over; each holds its texture until it is disposed | still read right, and still freed by the collector |
| a hot restart of Dart | all run on, found again by `CraftEngine.running()` | run on, found again by `engine.jobs()`, with their results | the first preview the new isolate makes ends every one of the isolate before | freed, each block once, as the old isolate group shuts down |
| `preview.dispose()` | none | none | that preview, its texture and its play | none |
| the Flutter engine detaches (an Android activity finishes, or an iOS app destroys a Flutter engine's context or lets it go, the process living on) | every engine it started ends, and no other Flutter engine's; the next one's plugin finds none | end with them | end with it | freed by their finalizers when its Dart's isolate group ends |

After the end a call is answered or refused by a typed error, never a crash. The one call that waits is `shutDown()`,
for the engine to stop: it finishes the calls it had already accepted, and an export among them stops at its next
progress report. An engine whose call never returns never answers it, as the parent's own `shutDown` does not. The
bridge sets no time limit, since an answer before the stop would say the engine's folders are free while it still runs;
an app that must go on puts a `timeout` on the future, and a later `shutDown()` answers once the engine has stopped.

Every call on an ended engine, and a job started on one, is an `InternalErrorException` whose message begins
`not-started`, the refusal a handle that never started gets. Two calls answer as the parent's own SDKs do: a second
`shutDown()` succeeds once the engine has stopped and does nothing, so an app that shuts down in a widget's `dispose`
and in an app-level teardown meets no error, and `recovery()` after the end answers what it answered before. The native
side remembers that much of the sixty-four engines it ended last, and nothing once the Flutter engine has detached; an
engine it has forgotten is refused as `not-started`, by those two calls as well. A `shutDown()` that throws says the
engine did not end cleanly: it has ended all the same, and nothing is left to retry.

A preview of an ended engine refuses `show` and `play` as `not-started`; its last frame, its size and its `dispose`
still answer. Every call on a preview that has been disposed is refused with a message that begins `disposed`, but a
second `dispose`, which does nothing.

One rendered frame is asked for in the form the app uses it in. Its pixels never cross the channel: the native side
answers where they are, and Dart takes that memory over.

```dart
final image = await engine.frameImage(request); // a ui.Image, to draw; dispose it when done
final frame = await engine.frameBytes(request); // FrameData: width, height, rowBytes and the premultiplied BGRA bytes
final png = await engine.framePng(request);     // a PNG file's bytes
```

`request` is the frame's request as the Craft app's plugin words it; nothing here names a field of it. The bytes are a
view of native memory, freed when the collector takes them: there is no call that frees them sooner, because none
would be safe. `FrameData` says what that costs, in figures measured on two phones (33 MB for a frame of 2160 by 3840
for as long as it is held, and after that until the collector next runs, which an idle app waits for), and how an app
bounds it. An image is read back (`toByteData`) only after it has been drawn once.
### The preview

A preview is data: a texture id, sizes and listenables. The app builds its own widget from them, with Flutter's own
`Texture`, and paints whatever it wants behind it.

```dart
final preview = await PreviewController.create(engine, pixelSize: boxSize * devicePixelRatio);
final handle = preview.handle; // textureId, feed, pixelSize, status, shown, stats

// The app's own widget: the texture, at the handle's size in use, over the app's own background.
Texture(textureId: handle.textureId);

await preview.show(source, seconds: 1.5);                       // one frame, when the app says
final playback = await preview.play(source, from: 0, framesPerSecond: 30); // paced natively
final playhead = playback.timeAt(Timeline.now);                  // no message per frame
await preview.stop();
await preview.dispose();
```

- **What the texture holds:** the composition with its own alpha, premultiplied, without its background colour,
  fitted inside the texture and centred, the rest transparent, on both platforms.
- **A source** (`PreviewSource`) is the engine plugin's own request as UTF-8 JSON, without any time. This package
  carries it to the native side and never reads it; the plugin (`effects_dart`) builds it.
- **Times** are composition seconds in a `double`, and every moment is microseconds on the clock of Dart's
  `Timeline.now`. `shown` is a report of what was put into the texture, never a clock: an app draws its playhead
  from `PreviewPlayback.timeAt`.
- **The size in use** (`handle.pixelSize`) is the size asked, scaled down to where the fitted composition is at its
  own pixels when the asked size is larger. Any size may be asked.
- **The feed** (`handle.feed`) is `frame`, where the engine renders each frame into the texture at the size in
  use, so a smaller texture is a cheaper frame, and `gpu` on Android, where the engine draws into the texture
  itself with the composition's alpha, for an engine started with a GPU whose plugin gave the core its preview
  requests. An app watches `handle.stats` and lowers its asked size when `replaced` or `late` rise; on a `gpu`
  feed `renderMillis` ends when the engine's `present` answers, which is once the frame is submitted, so the GPU's own
  drawing shows later in what Flutter composites.
- **Lost and back:** when the platform takes the app off the screen the status is `lost` and a play ends. The last
  request is drawn again by itself when the app returns, and a play is the app's to start again. A `gpu` feed whose
  surface or device goes without notice, or whose engine does not answer a frame within 30 seconds, is `lost` too,
  with a typed error, and the next frame drawn clears it.
- **A refused frame ends a play:** when the engine refuses a frame of a play that was under way, the play ends and
  `handle.status` stays `ready` with the typed error the engine refused with; the next frame drawn clears it, and a
  listener of the status hears both however close together they come. `PreviewPlayback` is the play's clock and says
  nothing of its end: the status does. A `show` the engine refuses fails by itself and leaves the status as it was.
  The picture drawn again at a new size or on the app's return has no call either: when the engine refuses it and
  the surface is not what failed, the refusal is the error of a `ready` status in the same way, and the picture is
  not asked for again until the size or the surface changes again.
- **After a hot restart** the first preview the new Dart isolate makes ends every preview of the isolate before.

A Craft plugin writes its native side as a registration and nothing else: under its app's noun it registers a starter that
starts the parent's own engine and answers it through the core's adapter, which holds what the platforms differ in (JSON
text against the parent's values, frames, the recovery report, and a job that is cancelled with the task that awaits it).
In Kotlin the adapter is `Engine.asBridgeEngine()`; in Swift the plugin hands the engine's six generic calls (`request`,
`mcp`, `frame`, a job, `recovery`, `shutDown`) to a `ParentEngineDoor`, whose `asBridgeEngine()` answers the engine, and
`EngineGpu.parentChoice` is the parent's own name for the GPU choice. So a plugin holds no conversion, no error mapping,
no JSON and no engine logic.

On Android Dart is handed the engine's own reply text. On iOS the reply of a call (`request`, a job's answer) is the
engine's values, written again, because the parent's Swift door carries a `JSONValue`, whose every number is a `Double` and whose object is a `Dictionary`. Four
things differ on iOS until that door carries JSON as text (craftbridge#450) and this adapter passes the text through
(DartCraft#46):

- A whole number the engine wrote with a point (`2.0`) reaches Dart as the `int` `2`, where Android gives the `double`
  `2.0`. An engine writes colours, property values, times, opacity, durations and frame rates so. Read a number of a
  reply as a `num`.
- The engine writes an object's keys sorted, and Android hands them on so. On iOS they come in an order that changes with
  every process. Read a reply by its keys.
- A whole number beyond 2 to the power 53 loses the digits a `Double` cannot hold.
- A trailing comma in a call's parameters, which `encodeJson` never writes, is read where Android refuses it.

A line of the MCP transport (`mcp`, `mcpJson`) is handed on as the engine wrote it on both platforms, and so differs in none
of these.

A Craft plugin makes its engine previewable natively: its starter hands the adapter its `PreviewRequests`
(`previewParams`, which builds one frame's request from a source and a time and answers the content's pixel size), with
`asBridgeEngine(previewRequests)` on both platforms. On Android that engine has the GPU feed, and a wrapper of it
written with Kotlin's `by` keeps it. Nothing else is registered.

## Working on it

```bash
flutter pub get --enforce-lockfile
dart run craft_gate:gate            # the gate: every stage
dart run craft_gate:gate format     # or the stages for what a change touches
dart run craft_gate:generate        # rewrite every generated file; nothing else writes one
dart run craft_gate:doctor          # what the machine is missing, each with its fix
dart run craft_gate:parent build    # the parent of the pin, into $CRAFTBRIDGE_PARENTS
tool/update.sh <craftbridge-commit> # move to another CraftBridge commit: the pin, the generated files, the version, the changelog
tool/update.sh --release <version>  # release the pin as it stands: the pin's release block and the regenerated files that name the parent
```

The gate's `android` and `ios` stages build and test the plugin's Kotlin and Swift in the example app, whose native
side registers the stand-in engine. They need the built parent and each platform's toolchain: a machine that lacks a
tool it can have fails the stage with the fix, and a stage is skipped, by name, only on the hosted run and, for `ios`,
on a system that is no Mac. `ios` runs its tests in the simulator `CRAFT_GATE_SIMULATOR` names, and a run that names
none is shown the machine's simulators with the words that name each. The integration tests need a device and are run
by hand ([`AGENTS.md`](AGENTS.md), "The native side"). `example/tool/measure_frames.dart` is the example built to measure what
a frame costs a phone in memory and time, and `example/tool/hot_restart.dart` the example run to restart its Dart for
real while jobs run, previews play and byte frames are held, and `example/tool/activity_finish.dart` the one run to
finish an Android activity while the process lives.

A generated file is committed, never edited by hand: `dart run craft_gate:generate` writes whatever the `generators` section of the repository's `tool/gate.yaml` registers, and the gate's `generated` stage regenerates every one of them and compares it with the tree byte for byte, so an edit by hand fails it. The gate is the package in [`tool/craft_gate`](tool/craft_gate), which every Craft Dart repository runs. The rules every change follows, and how a generator is registered, are in [`AGENTS.md`](AGENTS.md).

The built CraftBridge parents live in the folder `$CRAFTBRIDGE_PARENTS` names, one for each commit, named by the first twelve characters of the commit. `dart run craft_gate:parent build` makes the one `parent.yaml` pins: it clones CraftBridge into `.checkouts/` under that folder, a clone of its own and the only checkout it ever checks a commit out in, builds there with the parent's own scripts, one build at a time, and renames the finished folder into place, read-only; a parent that is built already is left as it is. A build that is killed leaves its lock behind, and the next run says how to see whether it is still at work and what to remove. `dart run craft_gate:parent build <commit> --checkout <folder>` builds in a checkout of your own instead, as it stands: it is refused unless it stands at the commit with no change to a tracked file. `dart run craft_gate:doctor` names whatever the machine lacks for working here, each with its exact fix, and changes nothing. The commands these two print for you to run hold your folders' paths in double quotes, where a shell reads a `$`, a backquote, a double quote and a backslash as something else: keep those four out of the names of the folders you give them.

`tool/update.sh <craftbridge-commit>` moves the repository to another commit of CraftBridge's `main` by calling `dart run craft_gate:update`, the same command where there is no `bash`. It builds that parent if its folder is absent and has the parent's own program say what changed in its API surface, both before anything is written; then it writes `parent.yaml`, rewrites every generated file, writes the changelog's entry, raises the package's version (`0.1.0` becomes `0.2.0`) and runs the gate last, on the tree it leaves, so a move needs what the gate needs: on a Mac `CRAFT_GATE_SIMULATOR` names the simulator the `ios` stage runs its tests in, and a run that names none is refused with the gate's own words before anything is built or written. The other tools the native stages need, the Android SDK, JDK 21, swift-format and SwiftLint, are found only when the gate runs: the move then stands whole in the tree, to gate again with `dart run craft_gate:gate` once the machine has them (`dart run craft_gate:doctor` names each beforehand). It ends 0 when the move stands, or when the commit is the pin and nothing changed; 2 when the surface change is breaking, so the next release is a major version; 1 when it refused or a step failed, naming it, with the move left in the tree. Commit each move before the next: a move that stopped before its end is finished by running it again, never committed as it stands, where it would pass for a move that was made (one stopped during the gate is whole, and is gated by hand); and one that stands uncommitted refuses any other.

`tool/update.sh --release <version>` releases the pin as it stands, moving nothing. Run it in this order: first the parent's own release, which puts its artifacts at its two places, a Maven repository and a Swift package it tags with the version (a release here is refused by name until git can read that tag), then release and publish `dart_craft`, then release each plugin. It writes `parent.yaml`'s `release` block, `maven` and `swift`, the two places a released parent comes from. They are the parent's and come with its release, so nothing here chooses one: `dart_craft`'s first release names them, with `--maven central` or `--maven <repository-url>` and `--swift <swift-package-url>`, and is refused by name, with the tree as it was, for each one it does not name; a later release takes them from the block. The release regenerates the two files that name the parent in released form: the Gradle script takes the modules from the `maven` place and the Swift manifest takes the exact version from the `swift` url, which must end in `SwiftEffects`, so neither reads `CRAFTBRIDGE_PARENTS` nor asks for a built parent. The version must be the one the pin gives, since a release is of the pinned commit at the version that commit gives, and a release that stands already changes nothing and says so, ending 0. In a plugin repository the release also takes out the `dart_craft` override, keeping the `craft_gate` one, makes the constraint on `dart_craft` `^<version>`, and takes its two places from the released `dart_craft`; a `dart_craft` that is not released yet is refused by name, with the tree as it was. Then the gate runs, every stage, as it does last for a move; in a plugin's first release it names the lines of `tool/gate.yaml` that `dart_craft` being on pub.dev has made stale, to take out in the same commit. A repository that stands released takes no move: revert the commit that released it first.

## Licence

MIT OR Apache-2.0, at your option ([`LICENSE`](LICENSE)). See [`NOTICE`](NOTICE).
