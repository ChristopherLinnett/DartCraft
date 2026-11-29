import 'dart:io';

import 'package:flutter/services.dart';

import '../common/last_name.dart';
import '../common/media_source.dart';

/// The sample media the example app carries in its assets, one file of each kind, so the editor
/// has media to import on a device that has no file picker.
final class BundledSamples implements MediaSource {
  /// The samples.
  const BundledSamples();

  /// The asset of each sample, with what it is.
  static const Map<String, MediaKind> assets = <String, MediaKind>{
    'assets/media/sample_video.mp4': MediaKind.video,
    'assets/media/sample_image.png': MediaKind.image,
    'assets/media/sample_audio.wav': MediaKind.audio,
  };

  @override
  Future<List<MediaOffer>> offers() async => <MediaOffer>[
    for (final MapEntry<String, MediaKind> sample in assets.entries)
      MediaOffer(
        name: lastNameOf(sample.key),
        kind: sample.value,
        copyTo: (File destination) async {
          final ByteData bytes = await rootBundle.load(sample.key);
          await destination.writeAsBytes(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
            flush: true,
          );
        },
      ),
  ];
}
