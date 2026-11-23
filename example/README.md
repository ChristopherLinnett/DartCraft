# dart_craft example

The smallest app that uses `dart_craft`: it starts an engine, calls it and shows the answer. It drives no Craft app:
its native side registers a stand-in engine (`StandInEngine.kt`, `StandInEngine.swift`) through the same registry a
Craft app's plugin uses, which is also what the integration tests and the native unit tests call. On Android the
integration tests also start a second Flutter engine in the process (`lib/second_engine.dart`, through
`MainActivity.kt`), to see that each Flutter engine has engines of its own.

Its Android and iOS settings are the ones the package's README lists, and nothing else.

```bash
flutter test integration_test -d <device>       # the bridge on a device, against the stand-in engine
```
