# effects_dart

EffectCraft's motion-graphics engine for Flutter, on Android and iOS. `effects_dart` is generated from [CraftBridge](https://github.com/ChristopherLinnett/craftbridge)'s Kotlin and Swift SDKs and calls them: every engine command is a typed Dart call, with live preview, export, and document state an app can build a video editor on.

It is the EffectCraft plugin of [`dart_craft`](https://github.com/ChristopherLinnett/DartCraft), the universal core of the Craft apps' Flutter plugins. An app depends on `effects_dart` and gets the core with it: [Use it from GitHub](https://github.com/ChristopherLinnett/DartCraft#use-it-from-github), in the repository's README, has the lines it writes and what a machine needs to build it.

An editor's timeline and inspector are built on two controllers over the document's state. `TimelineController` moves, trims, splits and reorders layers; `InspectorController` sets a layer's property values, adds, moves and removes keyframes, adds, reorders and removes effects, and writes expressions. Each call that changes the document is one undo step, a whole drag too: a drag is a `DocumentGesture`, which sends at most one call a frame and gives the value to show meanwhile as a listenable. `ExportController` starts an export of a composition in a format and shows it as a value, `status`: starting, running with the engine's progress, then done, failed or cancelled. How it ended is what `start` answers too, the engine's refusal in it and never thrown, and `cancel` stops it. A cancelled export leaves no part of a file; what stands at the output of an export that has ended, a file that was there before it among it, and at which moment, is told once in `EffectsEngine.export`'s docs, and the controller itself deletes nothing. A file at the output after any ending is one an app that does not want it removes. A controller is data and calls, never a widget: the package ships none, and an app builds its own.

A typed call leaves out a parameter that is `null`. To send JSON `null`, where the engine takes one (a property that names a layer set to no layer), pass `jsonNull`: `engine.prop.set_(layer: const ItemReference.number(28), path: 'effects/#1/takeMatteFromLayer', value: jsonNull)`. `InspectorController.setValue` takes `null` for it.

Each command also has a typed step, which carries the keys its call would send and makes no call: `LayerCommands.newTextStep(text: 'Hello')`. `engine.run` and the engine's batch command, `engine.engine.batch`, which makes its steps one undo step, take a list of them.

EffectsDart is an independent library, based on EffectCraft by the ArtCraft team (https://github.com/storytold/effectcraft).

## What an Android app must set

`effects_dart` is a Flutter plugin for Android. An app adds it to its `pubspec.yaml` and sets this in `android/app/build.gradle.kts`, in place of the levels the file has, and nothing else: no repository, no dependency, no settings entry and no keep rule of its own.

```kotlin
android {
    compileSdk = 37

    defaultConfig {
        minSdk = 29
        ndk {
            abiFilters.clear()
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
    }
}
```

- `compileSdk = 37` and `minSdk = 29` (Android 10) are the levels CraftBridge's Kotlin SDK is built for.
- The two ABI filters are the ABIs CraftBridge's native library is built for. Without them an app is packed for ABIs that hold no engine.
- A release build that shrinks with R8 needs nothing more: CraftBridge's libraries bring their own keep rules.

The example app in [`example/`](example) is a new Flutter app set up exactly so, and a test holds each line above to its build file.

## What an iOS app must set

`effects_dart` is a Flutter plugin for iOS too, built with the Swift Package Manager alone: it has no podspec, so an app that turns the Swift Package Manager off is refused, and an app has no `Podfile`. An app adds the plugin to its `pubspec.yaml` and sets this in `ios/Runner.xcodeproj/project.pbxproj`, in each place the file sets it, and nothing else but what is said below: no repository, no package and no Podfile.

```text
IPHONEOS_DEPLOYMENT_TARGET = 17.0;
```

- `17.0` is the iOS level CraftBridge's Swift SDK is built for, and the plugin's own deployment target.
- An app that builds for a generic simulator (`flutter build ios --simulator`, or Xcode's "Any iOS Simulator Device") also sets this in `ios/Flutter/Debug.xcconfig` and `ios/Flutter/Release.xcconfig`, because CraftBridge's native library has no Intel simulator slice; `flutter run` and `flutter test` on an Apple-silicon simulator need nothing:

```text
EXCLUDED_ARCHS[sdk=iphonesimulator*]=x86_64
```

The example app in [`example/`](example) is a new Flutter app set up exactly so, and a test holds each line above to its files. The simulator does not run on an Intel Mac. To build the example itself from a copy that `dart pub unpack` made, first rename its folder from `effects_dart-<version>` to `effects_dart`: in a folder named with its version, Flutter does not resolve the example of a plugin with a Swift package (`unable to override package`). An app that depends on the package is not affected.

## Using it

From nothing to a movie, as an app that has just added the package can paste and run it (`example/lib/first_film.dart`; `firstFilm()` is called once Flutter is up, from a button or an `initState`):

```dart
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';

/// Makes a film of two seconds, a word that falls through the frame, and
/// answers the movie it exports.
Future<File> firstFilm() async {
  final EffectsDocument document = await EffectsDocument.start();
  try {
    final EffectsEngine engine = document.engine;
    // What is made is what the calls after it act on when they name nothing.
    await engine.comp.new_(
      name: 'First film',
      width: 720,
      height: 1280,
      frameRate: 30,
      duration: 2,
    );
    await engine.layer.newText(text: 'DartCraft', size: 120, justify: 'center');
    // A value set at a time is a keyframe there, and the engine moves the
    // layer from one to the next.
    for (final (double time, double y) in <(double, double)>[
      (0, 240),
      (1.5, 1080),
    ]) {
      await engine.set(
        layer: const ItemReference.place(1),
        path: 'transform/position',
        value: Vec2(360, y),
        time: time,
      );
    }
    final String output = '${Directory.systemTemp.path}/first_film.mp4';
    final EngineJob export = await engine.export(
      output: output,
      format: RenderQueueAddFormat.h264,
    );
    await export.result;
    return File(output);
  } finally {
    await document.dispose();
  }
}
```

An app starts a document, which starts its engine, calls the engine through the document, and disposes of the document, which ends the engine too. It asks first for a document already running, since a hot restart takes the app's Dart away and leaves its engine, and a start would put a second engine beside it. The example app does it so (`example/lib/main.dart`), walking the engine through its tour of the typed commands (`tour`, in `example/lib/tour.dart`, which says each step it read back through `_say`):

```dart
final List<EffectsDocument> found = await EffectsDocument.running();
final EffectsDocument document = found.isNotEmpty
    ? found.first
    : await EffectsDocument.start();
try {
  await tour(document.engine, _say);
  await document.refresh();
} finally {
  await document.dispose();
}
```

The document is the one way to its engine. Every call made through `document.engine` that can change the document is followed by a read, so the document's state stays what the engine last answered, and `refresh` waits for that read. `dart_craft`'s `CraftEngine`, which this package exports, reaches the same native engines with no document in front of them, so what is done through it is not read until `refresh`: an app calls its engine through `document.engine` alone. State is slices, each a `ValueListenable` of Flutter's own that an app's widgets listen to, read only while it is listened to:

```dart
ValueListenableBuilder<CompositionsState?>(
  valueListenable: document.compositions,
  builder: (_, CompositionsState? state, _) =>
      ListTile(title: Text(describeCompositions(state))),
),
```

The history and the jobs are slices too. `document.history` lists the engine's undo states with their labels, which one the document is in, and `canUndo` and `canRedo`, which a toolbar's buttons enable by; `document.undo()` and `document.redo()` take a step and answer its label, and `document.goTo(step)` takes the document to a state the slice lists, as a history panel's click does. `document.jobs` holds the engine's background tasks, such as an import that lands with no call from the app, and the exports started with `document.engine.export(output: path, format: RenderQueueAddFormat.h264)`, each from its start through its progress to its end, a cancelled one too; the export's own undo step shows in the history once it ends. A layer's property tree says which time its values are at: `time` of the value, the playhead of the layer's own composition.

A frame of a composition is a call of the engine, in four forms: `engine.frameBytes(...)` answers a `FrameData`, rows of four-byte pixels an app reads as data, blue, green, red and alpha, each colour multiplied by its alpha; `engine.frameRgba(...)` the same rows straight, red, green, blue and alpha, the colours as the composition has them; `engine.framePng(...)` the bytes of a PNG file to save or share, as the engine encodes it; and `engine.frameImage(...)` a `ui.Image` an app draws with its own widgets and disposes of. All take the composition (`comp`, the active one when left out), the time in seconds (`time`) or a frame number (`frame`), the size as a longest side in pixels (`maxSide`) or a fraction of it (`scale`), and `transparent`, which keeps the composition's own alpha instead of compositing it over its background. A frame the six arguments do not name, such as a template's with its controls filled, is `engine.frame({'template': …, 'values': …, 'frame': {'time': 0}}, FrameLayout.png)`: the parameters as JSON, and the layout as `FrameData` says. A frame of a composition changes nothing in the document, so a document reads no round after one. A template's frame does: the engine makes the template's instance in the project, as `engine.templates.open` does, and leaves it there, so the document reads again after it, and an app that wants several frames of a template opens it once and asks for frames of its `comp`. An export is `engine.export(comp: …, output: path, format: RenderQueueAddFormat.h264)`, a job with its `progress`, its `result` and its `cancel`; `output` lies inside the folders the engine was started in: with the default ones the app's temporary folder does, `Directory.systemTemp.path`, and the app moves the finished movie from there to where it keeps it. Its `format` is the word the render queue knows, the same generated values `engine.renderQueue.add` takes, and what the engine refuses it with is the failure of the job's `result`. A cancelled export leaves no part of a file; what stands at the output of an export that has ended, a file that was there before it among it, and at which moment, is told once in `EffectsEngine.export`'s docs, as is what the exports of two engines share, and the package deletes nothing of its own. An export that must run on while the app is in the background needs something of the app's own to hold it, on Android as on iOS: "An export that outlives the foreground", below, has the steps. Every composition time is a `double` in seconds.

A preview of a composition is `engine.startPreview(pixelSize: …)`, the composition drawn live into a Flutter texture. It answers `dart_craft`'s `PreviewController`, whose `handle` holds the texture's id, its size in use, its status and what it showed, as listenables; the app lays out Flutter's own `Texture` over a background it paints itself, and calls `dispose` when the preview goes. The texture holds the composition without its background colour, which an export and a frame do have: an app that wants that colour behind its preview paints it there, as the `settings` slice gives it. `preview.showComp(comp: …, seconds: …)` draws one frame, and `preview.playComp(figures, comp: …)` plays on the native side's clock, at the frame rate of `figures`, the value of the composition's `settings` slice; a play with `loop: true` wraps at that composition's duration unless `until` names another end, and one that is no loop goes on until it is stopped or stays at `until`. The `stop()` of the play it answers stops that play alone, and `preview.stop()` whatever plays. Both draw the active composition when `comp` is left out, and both take composition times as a `double` in seconds. A preview changes nothing in the document, so a document reads no round after one, and an edit shows in the next frame that is drawn. An app that wants the same picture as data, or as an image to paint, asks for a frame. An engine over a transport of an app's own previews only when that transport is a `PreviewingTransport` too.

An app that plays that preview, with a play button and a scrub bar, takes a `PlaybackController(document, preview, composition: id)`, or leaves `composition` out for the active one. Its calls are `play(from: …, rate: …, until: …, loop: …)`, `pause()`, `seek(seconds)` and, on each event of a drag, `scrub(seconds)`, and a view listens to its `playhead`, a composition time in seconds, and to `isPlaying`. The play runs on the preview's own clock, and the playhead follows that clock on the app's frames with no message for each. An app that keeps to the work area gives the `start` and the `end` of the composition's `workArea` slice as `from` and `until`. What ends a play, and where the playhead then stands, is written in the class's documentation. An export of the same engine does not: the play and its playhead go on, on Android as on iOS, the preview keeps its last picture until the export has ended, and it then draws the frame the play has come to. A `pause()` is answered during the export. A `seek` or a `scrub` moves the playhead at once and its picture comes once the export has ended, the last one asked for alone, so a bar dragged meanwhile needs nothing of its own; a button that awaits a `seek` waits as long. Exports that wait one behind another are one to a preview: it draws again once the last has ended. The preview stays the app's to make and to dispose of.

An engine has its own thread and its own document: an app may start one for each document, in the folders the platform gives the app or in folders it names, and a start after a shut down is a new engine. A start does not wait for the GPU: the engine answers, draws frames and shows previews at once, on the CPU until its GPU has started, and an export waits for the GPU before it begins (`GpuChoice.preferred`, whose docs tell the whole). `dispose` ends the document and its engine, and so does `document.engine.shutDown()`; whichever comes first ends the document's state at once, and a `dispose` after either asks the engine for nothing more. A widget that holds a document disposes of it in its own `dispose`, as the example's screen does. An app that keeps no state starts an engine alone, with `EffectsEngine.start()`, and ends it with `shutDown`: no document sees that engine, unless the app asks `EffectsDocument.running()`, whose document then holds it. A restart of the app's Dart, as a hot restart is, leaves its engines running: `EffectsDocument.running()` answers one document per engine this Flutter engine started and still runs, in the order they started, each its engine's one holder as the document that started it was, so `dispose` ends both; called again it answers the same documents. An export that ran across the restart is in the found document's `jobs` slice at once, with its progress and its end. The engine answers no other call until that export ends, so every other slice fills in with the round that follows it, the export's history step among what it reads.

Every engine command is a method of its namespace, with a named parameter for each key, as the example's tour of them shows (`example/lib/tour.dart`):

```dart
await engine.layer.addMask(layer: layer, shape: LayerAddMaskShape.ellipse);
```

Every call is a future, and every failure is a `CraftException` of the kind that says what to do about it:

```dart
try {
  await engine.layer.addMask(layer: const ItemReference.number(absentLayer));
} on NotFoundException catch (refusal) {
  say('make the layer first: ${refusal.message}');
}
```

A start where the package registers no engine, on macOS say, is such a failure too: an `UnsupportedException` that names the platform. So is a call through a document that has ended, which never waits, but for the two the parent's own engine answers after its end: `recovery` tells back what the start did, and a second `shutDown` succeeds and ends nothing. An app's own tests run the same calls with no engine, over a transport of their own: `EffectsDocument(transport)` and `EffectsEngine(transport)`; such a document's `dispose` leaves the transport's engine to the test. The package ships no widget and no platform view.

A template is a Craft document that names its editable controls. `engine.templates.open` makes a live instance of one in the engine, from a file in one of the folders the engine was started in (an app that ships a template among its assets copies it out first), and answers a `TemplateInstance`: `comp`, the composition it plays in, which everything downstream names, and `warnings`, the fonts the device lacks. A text, number or colour control is set with `set`, as the engine sets a control, and a media control with `setMedia`, which takes the path of the file to put in it and is one step of the engine's history; `controls()` reads each control back with its value and the path of its property, which `engine.get` and `engine.set` take with `comp` and the instance's layer, which the engine's `essential.instance` answers, to read it whole or animate it. Every call on the instance names it by the identity the engine gave it, its `instance`. The example opens the parent's Birthday Card and fills both of its controls, each call through a wait that names what it waits for (`openCard`, in the example's `integration_test/card.dart`, which the repository holds and this package's archive leaves out):

```dart
final TemplateInstance card = await answered(
  engine.templates.open(
    template.path,
    values: <String, Object?>{'Name': name},
  ),
  'the opened template',
);
await answered(card.setMedia('Photo', photo), 'the media set');
```

`engine.templates.render` renders a template to files and answers a job, as `export` does: its `progress`, its `result` and its `cancel`. It makes a fresh instance of its own, so it names no composition (`renderCard`, in the same file):

```dart
final EngineJob job = await answered(
  engine.templates.render(
    template.path,
    values: <String, Object?>{'Name': name, 'Photo': photo},
    output: output,
  ),
  'the render',
);
```

What the engine refuses is the error of its kind, in the engine's words: a control the template lacks is a `NotFoundException`, a value that does not suit its control a `CommandFailedException` (an `InvalidParamsException` when `open` is given anything but a file path for a media control), and a media file that does not import is the engine's own refusal of `template.setMedia`, in its words. A render's refusals are the failure of the job's `result`. What stands at a render's output once it has ended, a file that was there before it among it, is what `EffectsEngine.export`'s docs say of an export's: an app that wants to keep a file renders to a new name. Both calls change an engine's document, and a document shows it: the template's compositions and the instance's wrapper appear in `compositions` and the wrapper becomes the active one, the open's undo steps show in `history`, and a render is an export in `jobs`. The Birthday Card is the parent's own, made by CraftBridge's `tools/birthday-card.sh`; `dart run tool/birthday_card.dart <folder>` puts it in the example's git-ignored `assets/templates/` with the engine commit it is for, which the integration tests read, refusing a template of another engine, and the published package leaves out.

## An export that outlives the foreground

An app that leaves the foreground is soon stopped, and an export with it. An export of minutes goes on only under something of the system that holds the app for it, which the app asks for as its user starts the export and ends as the export does. This package asks for nothing of the kind, on either platform; the example does, in one way for both ([`background_export.dart`](example/lib/editor/export/background_export.dart) and the native files it names).

**On iOS** the engine asks the system for the seconds it grants any app that leaves, and cancels an export that has not ended when they run out, so that it leaves nothing behind. On iOS 26 and later an app can have more: a continued processing task (`BGContinuedProcessingTask`), whose progress the system shows, and which lets the export go on. The app:

1. permits the task's identifier in its `Info.plist` (`BGTaskSchedulerPermittedIdentifiers`), registers its launch handler before it has finished launching, and asks for the task from the user's tap;
2. puts the task's expiration handler on it before it starts the export, since the system may take the task back at any moment;
3. starts the export held by the task, with `systemHeld: true`, and only where the system gave the task: without one the export would have nothing to run under once the app has left.

```dart
document.engine.export(
  output: '${out.path}/held.png',
  format: RenderQueueAddFormat.png,
  systemHeld: true,
),
```

4. reports the job's progress to the task as it comes, since the system takes back a task whose progress stands still for about half a minute;
5. when the system takes its task back, whether for that or because the person stopped it, cancels the export, and then says that the hold is gone, so that the engine's own seconds cover the export as it deletes what it wrote:

```dart
try {
  await job.cancel();
} finally {
  await job.systemHeldNoLonger();
}
```

6. ends the task when the job has answered, as a success where the export is whole.

`EngineJob.systemHeld` says of a job that already runs that a task holds it from there on. `engine.templates.render`, `engine.job` and `ExportController.start` take `systemHeld` as `export` does. `ExportController.job` is the job of the export the controller runs: the app takes it as it starts the export, so that the words it says later are that export's, whichever the controller runs by then. The words outlive the Dart that said them: where the app's native side ends its task at a hot restart, the app says `systemHeldNoLonger()` of the jobs it finds. A phone's exports in the background are drawn on the CPU, which is slower. Before iOS 26, and where the system refuses the task, the export is started without the word, and the engine's seconds are all it has.

**On Android** the engine keeps nothing running by itself and cancels nothing when the app leaves: a foreground service of the app's own holds its process, and with it the export, from the start to the end, with a wake lock beside it for as long. The words of the system's hold change nothing there, so an app says them on both platforms alike. CraftBridge's [`docs/background-exports.md`](https://github.com/ChristopherLinnett/craftbridge/blob/main/docs/background-exports.md) has the native code of both.

## Working on it

This package lives in the [DartCraft repository](https://github.com/ChristopherLinnett/DartCraft), under `packages/effects_dart`, beside the core it is built on. That repository's README and `AGENTS.md` say how it is worked on. The package is built on Flutter, so its tests run with `flutter test`, which the gate does; the tests of the native side and of a running engine run in the example app, on a device (commands in [the package's `AGENTS.md`](https://github.com/ChristopherLinnett/DartCraft/blob/main/packages/effects_dart/AGENTS.md), "The native side"), and the rules this package adds to the repository's are in that file.

## Licence

MIT OR Apache-2.0, at your option ([`LICENSE`](LICENSE)). See [`NOTICE`](NOTICE).
