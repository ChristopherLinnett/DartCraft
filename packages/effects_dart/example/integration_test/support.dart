// What the integration tests of the example share: how long a test waits, how it waits for a
// listenable, the folders an engine is started in, the files an export left in a folder, and the
// composition of one solid that a test renders, exports or measures.

import 'dart:async';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter/foundation.dart';

/// How long a test waits for what an engine is sure to answer before it fails
/// instead: nothing here is allowed to wait for good.
const Duration patience = Duration(seconds: 30);

/// Completes when [listenable] next tells its listeners, and fails rather than
/// waits for good when it does not, within [within].
Future<void> nextChangeOf(Listenable listenable, {Duration within = patience}) {
  final Completer<void> told = Completer<void>();
  void listener() {
    if (!told.isCompleted) told.complete();
  }

  listenable.addListener(listener);
  return told.future
      .timeout(within)
      .whenComplete(() => listenable.removeListener(listener));
}

/// Folders inside [container], laid out as an app that names its own does.
Folders foldersIn(String container, {String? config}) => Folders(
  container: container,
  config: config ?? '$container/config',
  cache: '$container/cache',
  models: '$container/models',
  staged: '$container/staged',
  fonts: const <String>[],
);

/// The names of what [folder] holds, a folder as well as a file, in their order.
List<String> namesIn(Directory folder) => <String>[
  for (final FileSystemEntity entity in folder.listSync())
    entity.uri.pathSegments.lastWhere((String part) => part.isNotEmpty),
]..sort();

/// The names of what [folder] holds, a folder as well as a file, that start with [prefix].
List<String> filesStarting(Directory folder, String prefix) => <String>[
  for (final String name in namesIn(folder))
    if (name.startsWith(prefix)) name,
];

/// The frames a composition of [seconds] seconds has at the 30 frames a second [makeSolidComposition]
/// makes it with.
int framesOf(int seconds) => seconds * 30;

/// Makes a composition named [name] in [engine], of [seconds] seconds at 30 frames a second and
/// [width] by [height] pixels, with one solid of [color] in it, of [solidWidth] by [solidHeight]
/// pixels when they are given and of the composition's size when not, and answers the composition.
Future<ItemReference> makeSolidComposition(
  EffectsEngine engine,
  int seconds, {
  String name = 'Export',
  int width = 640,
  int height = 360,
  CraftColor color = const RgbColor(0.2, 0.4, 0.6),
  int? solidWidth,
  int? solidHeight,
}) async {
  final Object? made = await engine.comp.new_(
    name: name,
    width: width,
    height: height,
    frameRate: 30,
    duration: seconds,
  );
  await engine.layer.newSolid(
    name: 'Fill',
    color: color,
    width: solidWidth,
    height: solidHeight,
  );
  return ItemReference.id(
    ((made! as Map<String, Object?>)['comp']! as num).toInt(),
  );
}
