// What the tools of this package put of the parent's among the app's assets, read by the integration
// tests: the repository never commits it, so an app may hold none of it, or what was put there for
// another parent, and each is refused with the command that puts it there.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:integration_waits/waits.dart';

import 'generated/recorded_reads.dart' show pinnedParent;

/// The app holds no such part of the pinned parent.
final class ParentAssetRefusal implements Exception {
  /// A refusal that says [message].
  const ParentAssetRefusal(this.message);

  /// What the app lacks, and the command that puts it there.
  final String message;

  @override
  String toString() => message;
}

/// The bytes of the app's asset [asset], a part of the parent that [command] puts there, with the
/// name of the parent it was put there for in the asset [stamp].
///
/// Throws a [ParentAssetRefusal] naming [command] when the app does not hold both, or holds what was
/// put there for another parent than the one the repository pins.
Future<Uint8List> parentAsset(
  String asset, {
  required String stamp,
  required String command,
}) async {
  final ByteData held;
  final String parent;
  try {
    held = await answered(rootBundle.load(asset), 'the loaded asset');
    parent = await answered(rootBundle.loadString(stamp), 'the parent stamp');
  } on FlutterError {
    throw ParentAssetRefusal('the app holds no $asset and $stamp: $command');
  }
  if (parent.trim() != pinnedParent) {
    throw ParentAssetRefusal(
      '$asset was put there for the parent ${parent.trim()}, and the repository pins '
      '$pinnedParent: $command',
    );
  }
  return bytesOf(held);
}

/// The bytes [data] holds, which need not start where its buffer does.
Uint8List bytesOf(ByteData data) =>
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
