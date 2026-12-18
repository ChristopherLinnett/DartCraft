import 'dart:io';

import 'package:flutter/services.dart';

/// How the examples' programs and tests send the app off the screen and bring it back, through this plugin's
/// own native side. On Android that is a real trip: an activity of the plugin's own covers the main one, so the
/// platform stops it and takes its surfaces, as another app covering it does. On iOS the app cannot be sent away
/// from inside it, so the native side posts what the system posts as the app enters the background and comes
/// back, to the app's own notification center.
const _trip = MethodChannel('app_trip/trip');

/// Puts the app off the screen. Answers once the platform has been asked, which is before it has acted.
Future<void> leaveScreen() =>
    _trip.invokeMethod<Object?>(Platform.isAndroid ? 'cover' : 'leave');

/// Brings the app back. Answers once the platform has been asked, which is before it has acted.
Future<void> returnToScreen() =>
    _trip.invokeMethod<Object?>(Platform.isAndroid ? 'uncover' : 'return');

/// Tells the app what the platform tells it when memory runs short. On Android [androidLevel] is the trim level, 40
/// (`TRIM_MEMORY_BACKGROUND`) when null, what Android tells an app in the background: since API 34 the only other
/// level it tells is 20 (`TRIM_MEMORY_UI_HIDDEN`), when the app's screen is hidden. On iOS it is a memory warning.
Future<void> runShortOfMemory({int? androidLevel}) =>
    _trip.invokeMethod<Object?>(Platform.isAndroid ? 'trim' : 'memoryWarning', {
      'level': androidLevel ?? 40,
    });

/// What the app holds, as the platform counts it: on Android, in kilobytes, `totalPss`, `graphics`, `javaHeap` and
/// `nativeHeap`; on iOS `footprintKb`, the physical footprint the system holds against the app's memory limit.
Future<Map<String, Object?>> memoryNow() async => <String, Object?>{
  ...?await _trip.invokeMapMethod<String, Object?>('memory'),
};

/// Keeps the screen on for as long as the app shows, so that a measurement no hand watches is not stopped by a
/// phone that locks.
Future<void> keepScreenOn() => _trip.invokeMethod<Object?>('keepScreenOn');
