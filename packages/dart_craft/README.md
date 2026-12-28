# dart_craft

The universal core of the Craft apps' Flutter plugins. It is the Dart side of [CraftBridge](https://github.com/ChristopherLinnett/craftbridge), the Kotlin and Swift SDKs that put the Craft apps' engines inside Android and iOS apps: `dart_craft` mirrors CraftBridge's core, and one plugin for each app is built on it. The first is `effects_dart`, for EffectCraft's motion-graphics engine.

An app depends on a plugin, such as `effects_dart`, and gets this package with it.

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

## What an app must set

`dart_craft` is a Flutter plugin for Android and iOS. An app that depends on a plugin built on it (`effects_dart`) sets
only this, and nothing else: no repository, Podfile or SwiftPM switch.

- In `android/app/build.gradle.kts`: `compileSdk = 37`, `minSdk = 29`, and in `defaultConfig`
  `ndk { abiFilters.clear(); abiFilters += listOf("arm64-v8a", "x86_64") }`, the ABIs the parent's native library is
  built for.
- The iOS deployment target 17.0 for the Runner target.
- Only an app that builds for a generic simulator (`flutter build ios --simulator`, or Xcode's "Any iOS Simulator
  Device"): `EXCLUDED_ARCHS[sdk=iphonesimulator*]=x86_64` in `ios/Flutter/Debug.xcconfig` and `Release.xcconfig`.
  `flutter run` and `flutter test` on an Apple-silicon simulator need nothing.
- The simulator does not run on an Intel Mac. Swift Package Manager is Flutter 3.50's default, and the iOS side has no
  podspec: an app that turns it off is refused.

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
nobody can catch, are never made. **On Android such a reply to a request is never whole in the Java heap:** the native
side asks the parent's engine for it in native memory and reads it from there 32 KiB at a time, so on an API 34 emulator a
reply of 16,717,843 bytes crossed with 86,352 bytes of the heap allocated, where the parent's text of the same reply
took 33,456,472. On a Xiaomi 17 Pro Max (a 256 MiB heap, in release) it crossed with 69,944 to 119,160 bytes allocated,
where the text took 33,456,488, and with 248 MiB of the heap held it still crossed, where the text ran out of memory
with 224 MiB held. **An `mcp` line's reply and a job's result are in the Android heap once:** the parent answers them only
as a `String`, so each is in the heap as that string before this package sees it, and a heap too full for that one copy
fails in the engine. On a Xiaomi 17 Pro Max (a 256 MiB heap, in release) a reply whose text the heap held ended the app
at the limit with 192 MiB of the heap held before it crossed as native memory; it now comes back with 216 MiB held, and
with 224 MiB it is a typed `InternalErrorException` and the app goes on. Which allocation runs out first decides what
an app meets: on an API 29 emulator's 48 MB heap, walking up the sizes, 12 MB
failed in the stand-in engine's own allocation of the reply, a typed `InternalErrorException` with the app going on. A failure's
words cross too, so each of its texts is cut to `maxFailureTextBytes` (64 KiB), ending with a note that says so, and
the failure keeps its kind. A frame is no reply: its pixels are memory Dart is handed, and only its address crosses,
so a frame of any size the engine can make comes back. After a hot restart, `CraftEngine.running()` finds the engines
the native side still holds. The package ships no widget and no platform view.

A call that runs for a while, such as an export, is a job:

```dart
final job = await engine.startJob('export', {'output': path});
job.progress.listen((progress) => print('${progress.done} of ${progress.total}')); // at most one report every 16 ms
final reply = await job.result; // the engine's reply, or the CraftException the job failed with
await job.cancel();             // from anywhere: a job it stops ends with a CancelledException
```

The native side runs the job, so it outlives the Dart code that started it: after a hot restart `engine.jobs()` finds
the jobs still running, each with its progress, its result and its cancel, and the jobs that ended while the code
restarted, each with its result. A job found there is found again until its result has reached something that listens,
so an app whose listing of another engine failed finds the end of every export on its next. A job's progress stream
closes when its result arrives. A cancel is handed to the call that runs the job: `CraftJob.cancel` says how the job
then ends, moment by moment.

A background task an engine runs with no call of the app's, such as an import, lands by itself: the engine applies it
to its document and says so. `engine.tasks` hears each word from the moment it is listened to, a `TaskLanded` with the
engine's record of the task, or `TasksMissed` where some may have gone untold. One rule holds wherever words wait for a
listener, on the native side and in Dart alike: the listener's first word is `TasksMissed`, at most `maxTaskBacklogWords`
words and `maxTaskBacklogBytes` bytes of records wait for it, and past either they are let go and told as one
`TasksMissed`. Dart gives the native side the bound before it listens, so the two numbers have one definition. An app
that keeps anything of the document reads it again on each `TasksMissed`, so a listener that is slow, paused or comes
back late misses no landing, and polls for nothing.

### What ends what

| What happens | Engines | Jobs | Previews | Frames held as bytes |
|---|---|---|---|---|
| `engine.shutDown()` | that engine ends | one still running fails with a `CancelledException`, or with what its engine had failed it with by then, the answers it kept are dropped, and one started later fails as `not-started` | its previews are `unavailable`, their plays over; each holds its texture until it is disposed | still read right, and still freed by the collector |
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
engine it has forgotten is refused as `not-started`, by those two calls as well. The reports it keeps for `recovery()`
are at most `maxReplyBytes` together: where a newer engine's report leaves an older one no room, the older engine's
`recovery()` is `not-started`, and its second `shutDown()` still succeeds. A `shutDown()` that throws says the engine
did not end cleanly: it has ended all the same, and nothing is left to retry.

A preview of an ended engine refuses `show` and `play` as `not-started`; its last frame, its size and its `dispose`
still answer. On iOS the `dispose` of a preview that started on the GPU feed answers as the one operation that let its
target go: the parent's end asked for it, where it was the engine's last such preview, even when the engine is shut
down meanwhile; otherwise the engine's end, where the engine was being shut down; it is done at once where another
preview still holds the target. A shut down's own result is its caller's. Every call on a preview that has been
disposed is refused with a message that begins `disposed`, but a second `dispose`, which does nothing.

One rendered frame is asked for in the form the app uses it in. Its pixels never cross the channel: the native side
answers where they are, and Dart takes that memory over.

```dart
final image = await engine.frameImage(request); // a ui.Image, to draw; dispose it when done
final frame = await engine.frameBytes(request); // FrameData: width, height, rowBytes and the premultiplied BGRA bytes
final straight = await engine.frameRgba(request); // FrameData with the pixels straight: RGBA, the colours not multiplied by the alpha
final png = await engine.framePng(request);     // a PNG file's bytes
final same = await engine.frame(request, FrameLayout.png); // any of the layouts by one call, with the size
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
final handle = preview.handle; // textureId, feed, pixelSize, status, playback, shown, stats

// The app's own widget: the texture, at the handle's size in use, over the app's own background.
Texture(textureId: handle.textureId);

await preview.show(source, seconds: 1.5);                       // one frame, when the app says
final playback = await preview.play(source, from: 0, framesPerSecond: 30); // paced natively
final playhead = playback.timeAt(Timeline.now);                  // no message per frame
await playback.stop();                                            // this play; preview.stop() is for whatever plays
await preview.dispose();
```

- **What the texture holds:** the composition with its own alpha, premultiplied, without its background colour,
  fitted inside the texture and centred, the rest transparent, on both platforms.
- **A source** (`PreviewSource`) is the engine plugin's own request as UTF-8 JSON, without any time. This package
  carries it to the native side and names no field of it; the plugin (`effects_dart`) builds it, and its engine, or the
  `PreviewRequests` of its native side, reads it.
- **Times** are composition seconds in a `double`, and every moment is microseconds on the clock of Dart's
  `Timeline.now`. `shown` is a report of what was put into the texture, never a clock: an app draws its playhead
  from `PreviewPlayback.timeAt`.
- **The size in use** (`handle.pixelSize`) is the size asked, scaled down to where the fitted composition is at its
  own pixels when the asked size is larger. A size is at most `maxPreviewSide` pixels a side and `maxPreviewPixels` in
  all (the pixels a frame the native boundary carries holds): a larger one fails with an `InvalidParamsException` that
  names the size and both limits, and nothing is allocated for it.
- **The feed** (`handle.feed`) is the one a preview starts on: `frame`, where the engine renders each frame into the
  texture at the size in use, so a smaller texture is a cheaper frame, and `gpu`, where the engine draws into the
  texture itself on the GPU with the composition's alpha, for an engine started with a GPU whose plugin gave the core
  its preview requests and, on iOS, the parent's preview into a pixel buffer. On iOS a `gpu` preview whose first present
  fails for anything but the frame itself draws that frame and every later one as frames, and `handle.feed` does not
  change: `handle.status.value.feed` names the feed that drew the last frame shown, on both platforms. An app watches
  `handle.stats` and lowers its asked size when `replaced` or `late` rise; on a `gpu` feed `renderMillis` ends when the
  engine's `present` answers, which on Android is once the frame is submitted, so the GPU's own drawing shows later in
  what Flutter composites, and on iOS once the GPU has written the frame.
- **Lost and back:** when the platform takes the app off the screen the status is `lost` with no error, and a play ends.
  The native side then draws nothing, and keeps the last request: when the platform hands the surface back it draws that
  request again by itself, with no call from Dart, and the status returns to `ready`. A play is the app's to start
  again, and the redraw never restarts it. A `gpu` feed whose surface or device the engine refuses is `lost` too, with
  the engine's typed refusal, and the next frame shown clears it: the native side tries no other surface first. The
  refusal is a `GpuException`, or an `InvalidParamsException` where an Android surface is no longer live as it is
  attached. A `GpuException`'s `reason`, a `GpuRefusal`, is one of the parent's six (`surfaceChanged`, `surfaceLost`,
  `noSurface`, `noDevice`, `surfaceRefused` and `deviceError`), and `GpuRefusal`'s docs say what an app does next for
  each. A feed whose engine gave its GPU up stays `lost` until a device and a surface are back, and is never moved to
  the frame feed by it: only an iOS preview's first present moves a preview to frames. What an app is told is the newest
  of each kind and cannot reach Dart while the app is suspended, so on its return an app may hear `lost` and `ready`
  together. A request made while the app is off the screen waits, and is drawn and answered once it is back.
- **Android** takes the surface when the activity stops, and nothing takes it again while the app is in the
  background: a memory trim reaches the app's own memory path and touches no surface, so a trip's surface is
  handed back once, with the app's return.
  **iOS** goes `lost` at `didEnterBackground` and redraws at `willEnterForeground`; the display link of a play is
  stopped when the play ends. The parent's own `BackgroundController` gives an engine's GPU up in the background and
  takes it back on the return, and lets go of the buffer a `gpu` feed drew into last; the redraw's present attaches
  a fresh one, so the preview adds no background handling of its own. A rotation fires no callback of the
  platform's: the texture changes only through the new size the app asks for, and the next frame is drawn at it.
- **A frozen app:** Android freezes the process of an app that is off the screen: a cached app's, and on some phones any
  app's within seconds of its screen going off (the acceptance Xiaomi, HyperOS on Android 17, froze it half a second to
  five seconds after). Then no call of an app's, in either direction, makes progress; no library can prevent that. A
  call in flight when the process is frozen is answered once it is thawed, because nothing in the bridge gives up on it
  by a clock, and so the next call is. A preview is `lost` by then, since the platform took its surface as the app left
  the screen, and it draws again on the app's return.
- **During a long job** that reports its progress, such as an export, a frame waits behind the job, as every call of the
  engine does. On Android's `gpu` feed the preview's own calls of the engine, its attach, the check that its surface is
  still held and its present, ask not to wait: the engine answers each at the job's next progress report with a
  `BusyException` naming the job, having run nothing, as CraftBridge's Android guide says ("When a preview call waits"),
  and it fails as any refusal of the engine does. So a `PreviewController.create` asked then fails with it, and may be
  asked again once the job has ended. A frame's request comes before those calls, and where the plugin's engine answers
  it, as EffectCraft's does, it is an ordinary request, which CraftBridge gives no such turn: a frame asked during the
  job waits behind it for its request, and is drawn once the job has ended.
- **Only a frame shown makes a preview `ready`,** and it clears the status's error. A frame whose request the engine
  refused, and one a `gpu` present showed nothing of, leave the state as it was: `starting` before the first frame
  shown, and `lost` after a loss. A trip off the screen, and the engine's end, put a status of their own, with no error,
  in the error's place.
- **An app's play is over once `handle.playback` is no longer the play it holds,** the object `play` answered: it is
  `null` then, or another play that took its place, and an app that draws a playhead stops it there. `handle.status`
  tells where the preview stands, and neither that a play has ended nor why: it is told only as it changes, and an error
  it holds can be of a frame that ended no play, and stays after a stop.
- **A stop names its play:** `stop()` on the play `play` answered, once it has started or before, ends that one and no
  other, however late it comes; `preview.stop()` ends whatever plays, whoever asked it.
- **A refused frame ends a play:** when the engine refuses a frame of a play that was under way, the play ends and
  `handle.status` carries the typed error the engine refused with, keeping its state; a listener of the status hears it,
  and the frame that clears it, however close together they come. A `show` the engine refuses fails by itself and leaves
  the status as it was.
  Neither holds for a loss of the feed: a GPU or buffer failure (on iOS a GPU preview's `CraftError.Gpu`, after its
  first present) makes the status `lost` with that error, a show's or a play's frame alike.
  The picture drawn again at a new size or on the app's return has no call either: when the engine refuses it and
  the surface is not what failed, the refusal is the status's error in the same way, and the picture is not asked
  for again until the size or the surface changes again. A play under way goes on after a refusal of either, whether it
  lost the preview or not: of refusals, only that of its own frame ends it.
- **After a hot restart** the first preview the new Dart isolate makes ends every preview of the isolate before.

A Craft plugin writes its native side as a registration and nothing else: under its app's noun it registers a starter that
starts the parent's own engine and answers it through the core's adapter, which holds what the platforms differ in
(frames, the recovery report, and a job that is cancelled with the task that awaits it). In Kotlin the adapter is
`Engine.asBridgeEngine()`; in Swift the plugin hands the engine's six generic calls (`requestJSON`, `mcp`, `frameJSON`,
`jobJSON`, `recovery`, `shutDown`) and the two of its preview into a pixel buffer
(`previewShownJSON(params:into:turn:)`, `endPreview(turn:)`, which the core asks in order, behind a long job) to a
`ParentEngineDoor`, whose `asBridgeEngine()` answers the engine, and
`EngineGpu.parentChoice` is the parent's own name for the GPU choice. So a plugin holds no conversion, no error mapping,
no JSON and no engine logic.

On both platforms Dart is handed the engine's own reply text, and the engine is handed the parameters Dart wrote, each as
the text it is: the parent's Swift door carries JSON as text, as its Kotlin one does, and the adapter reads and writes
none. So a number the engine wrote `2.0` is a `double` in Dart, an object's keys come in the engine's order, and a whole
number above 2 to the power 53 keeps every digit, up to the largest a Dart `int` holds. Text that is not JSON, a trailing
comma among it, is refused by the engine with `InvalidParams`, on both platforms; `encodeJson` writes none.

A Craft plugin makes its engine previewable natively, by the adapter its starter answers, on both platforms. Which one
is the plugin author's choice:

| The plugin's engine | The starter answers |
|---|---|
| answers `previewRequest` in its method table, the method that answers a frame's request and the content's pixel size, as EffectCraft's does | `asPreviewingBridgeEngine()`: the core asks the engine for each frame's request and passes it on as it is, so the plugin writes none. The preview's source is the method's own parameters, such as the composition, to which the core adds the `time`, `width` and `height` of the frame |
| answers no such method | `asBridgeEngine(previewRequests)`, with a `PreviewRequests` of the plugin's own: `previewParams`, which builds one frame's request from a source and a time and answers the content's pixel size |
| is not to be previewed | `asBridgeEngine()`: a preview of it is refused by name |

A previewed engine has the GPU feed: on Android with the engine itself, each preview in a preview slot of its own, and
a wrapper of it written with Kotlin's `by` keeps it; on iOS through the two preview calls the plugin hands its door.
Nothing else is registered.

**The example** is `example/`: the smallest app that starts an engine, calls it and shows a preview of it.
`example/README.md` is where a developer starts from.

## Testing on a host, with no engine

`package:dart_craft/testing.dart` is a library for tests: a stand-in for the native side, `StandInHost`, so that a test
of a plugin built on `dart_craft`, or of an app, starts an engine against it, says what each call answers and reads what
crossed, with no device and no engine. A host test takes ten lines:

```dart
import 'package:dart_craft/dart_craft.dart';
import 'package:dart_craft/testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an export is asked for by the file it writes', () async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final host = StandInHost()
      ..install(binding.defaultBinaryMessenger.setMockMessageHandler)
      ..onStart((start) => 7)
      ..onRequest((request) => '{"frames":240}');
    final engine = await CraftEngine.start('myapp');
    expect(await engine.request('export', {'out': 'a.mp4'}), {'frames': 240});
    expect(host.requests.single.params, '{"out":"a.mp4"}');
  });
}
```

- **Scripting.** `onStart`, `onRunning`, `onRequest`, `onMcp`, `onRecovery`, `onShutDown`, `onJob`, `onCancel`,
  `onJobs`, `onHeldJob` and `onFrame` each take a closure that is handed the call and answers it, at once or from a
  future. A reply is the engine's own JSON text. A `CraftException` the closure throws is the refusal the call fails
  with, such as `throw const NotFoundException('layer 3', message: 'not found: layer 3')`. `reportProgress` reports how
  far a job has got, and `reportTask` tells a word of an engine's background tasks. A call with no script answers
  nothing, as in an app with no native side. The calls of a preview are scripted the same way: `onPreviewCreate` answers
  the texture made, `onPreviewShow` the frame a show draws, `onPreviewPlay` when a play started, `onPreviewSize` the
  size in use, and `onPreviewStop`, `onPreviewShown` and `onPreviewEnd` when their call is answered. `reportPreview`
  tells what the native side tells unasked: where the preview stands, a later frame of a play, the counts, the size in
  use.
- **Reading.** `starts`, `requests`, `mcpLines`, `jobs`, `frames`, `cancels`, `recoveries` and `shutDowns` hold every call
  of their kind, in order: its parameters as the JSON text that crossed, its handle, its job. `previewCreates`,
  `previewShows`, `previewPlays`, `previewStops`, `previewShownCalls`, `previewSizes` and `previewEnds` hold those of
  previews.
- **What a real host does that it does not** is told by `StandInHost` and by each of its members: above all, it refuses
  no call of an engine of its own accord (one that was shut down goes on answering its script), it answers calls on the
  test's own isolate, and it draws no pixels and tells nothing of a preview by itself. A frame a show draws reaches
  `handle.shown` with the show's answer, and any other with a report of it, or with the answer of a `stop` or a
  `currentShown`. The status and the counts come with a report alone. Every way such a report ends, told, dropped or
  refused, is written once, in the doc of `reportPreview`.

The library depends on no test framework, so an app that depends on this package resolves none for it: a test hands the
host the setter of its own binding's messenger. Install one host for each test, in `setUp` and before the test starts an
engine. An app that depends on a plugin alone names `dart_craft` among its `dev_dependencies` to import the library, as
`dart_craft: any` where it takes the packages from GitHub, whose lines say which one that is.

## Working on it

This package lives in the [DartCraft repository](https://github.com/ChristopherLinnett/DartCraft), under `packages/dart_craft`, beside the plugin packages built on it. Its gate, its generators and the one command that moves it to another CraftBridge commit are the repository's, told in the repository's README and `AGENTS.md`.

## Licence

MIT OR Apache-2.0, at your option ([`LICENSE`](LICENSE)). See [`NOTICE`](NOTICE).
