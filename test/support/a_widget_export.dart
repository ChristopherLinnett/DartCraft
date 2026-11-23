// What the package must never be: a library with a widget of its own. The test of the package's exports reads
// this one to show that it would find it.

import 'package:flutter/widgets.dart';

/// A widget a library ships.
class OwnWidget extends StatelessWidget {
  /// The widget.
  const OwnWidget({super.key});

  @override
  Widget build(BuildContext context) => const Texture(textureId: 0);
}
