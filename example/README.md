# dart_craft example

The smallest app that uses `dart_craft`: it starts an engine, calls it, shows the answer and shows a preview of it in
a widget of its own (`lib/preview_box.dart`: the package ships none). It drives no Craft app:
its native side registers a stand-in engine (`StandInEngine.kt`, `StandInEngine.swift`) through the same registry a
Craft app's plugin uses, which is also what the integration tests and the native unit tests call. On Android the
integration tests also start a second Flutter engine in the process (`lib/second_engine.dart`, through
`MainActivity.kt`), to see that each Flutter engine has engines of its own.

Its Android and iOS settings are the ones the package's README lists, and nothing else.

The stand-in engine draws a picture known pixel by pixel (`StandInPicture`, and `lib/stand_in.dart` in Dart), which
the integration tests compare with what a texture shows, read back with Flutter's own `RenderRepaintBoundary.toImage`
(`lib/texture_check.dart`).

```bash
flutter test integration_test -d <device>       # the bridge and the preview on a device, against the stand-in engine
```

`tool/measure_preview.dart` is the example with another `main`, for measuring a preview on a phone: it is built with
`-t tool/measure_preview.dart` and does what it is told, one command at a time (its head says how).
