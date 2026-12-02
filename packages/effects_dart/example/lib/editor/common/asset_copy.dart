import 'dart:io';

import 'package:flutter/services.dart';

/// Copies what the app carries under [asset] into [destination], over whatever the file held.
///
/// Throws what the app's bundle says of an asset it does not hold, and what the file refuses the
/// bytes with, as a [FileSystemException].
Future<void> copyAsset(String asset, File destination) async {
  final ByteData bytes = await rootBundle.load(asset);
  await destination.writeAsBytes(
    bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    flush: true,
  );
}
