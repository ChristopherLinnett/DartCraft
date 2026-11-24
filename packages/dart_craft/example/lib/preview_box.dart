// The example app's own widget for a preview. `dart_craft` ships none: it hands out a texture id and a size, and
// an app lays Flutter's `Texture` out as it likes.

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/widgets.dart';

/// Shows a preview's texture pixel for pixel: at the handle's size in use, over whatever this app paints behind
/// it. The texture holds the composition with its own alpha and without its background, so the colour behind it
/// is the app's to choose.
class PreviewBox extends StatelessWidget {
  /// A box for the preview [handle] stands for, over [behind] when the app paints something there.
  const PreviewBox({required this.handle, this.behind, super.key});

  /// The preview as `dart_craft` hands it out.
  final PreviewHandle handle;

  /// What the app paints behind the texture, or nothing.
  final Widget? behind;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Size>(
    valueListenable: handle.pixelSize,
    builder: (context, pixels, _) {
      final ratio = MediaQuery.devicePixelRatioOf(context);
      return SizedBox(
        width: pixels.width / ratio,
        height: pixels.height / ratio,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ?behind,
            // A pixel of the texture is a pixel of the screen, so nothing needs filtering.
            Texture(
              textureId: handle.textureId,
              filterQuality: FilterQuality.none,
            ),
          ],
        ),
      );
    },
  );
}
