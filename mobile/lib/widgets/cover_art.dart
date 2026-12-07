import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// An audio file's cover art, or [placeholder] when it has none (or it's still loading).
/// The whole picture is shown, as large as fits in [size] (one that isn't square isn't cropped).
class CoverArt extends StatelessWidget {
  const CoverArt({super.key, required this.cover, required this.size, required this.radius, required this.placeholder});

  final Uint8List? cover;
  final double size;
  final double radius;
  final Widget placeholder;

  @override
  Widget build(BuildContext context) {
    final picture = cover;
    return SizedBox(
      width: size,
      height: size,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: picture == null
            ? placeholder
            : Center(
                key: ValueKey(picture),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
                  child: Image.memory(
                    picture,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    // Decode at the size shown, not the picture's full size.
                    cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                    errorBuilder: (_, _, _) => placeholder,
                  ),
                ),
              ),
      ),
    );
  }
}
