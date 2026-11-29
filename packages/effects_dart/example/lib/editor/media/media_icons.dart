import 'package:material_ui/material_ui.dart';

import '../common/media_source.dart';

/// The icon of a kind of media, and of a file whose kind only the engine can tell.
IconData iconOfMediaKind(MediaKind? kind) => switch (kind) {
  MediaKind.video => Icons.movie,
  MediaKind.image => Icons.image,
  MediaKind.audio => Icons.audiotrack,
  null => Icons.insert_drive_file,
};
