// What the integration tests of the example share: how long a test waits, how it waits for a
// listenable, and the folders an engine is started in.

import 'dart:async';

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
