import 'package:material_ui/material_ui.dart';

/// What the engine said of a read or of an edit, or the inspector of an edit that was not made.
class Said extends StatelessWidget {
  /// The words [words].
  const Said(this.words, {super.key});

  /// What was said.
  final String words;

  // Told as it comes, since it stands where a person who hears the screen is not.
  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        words,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );
}
