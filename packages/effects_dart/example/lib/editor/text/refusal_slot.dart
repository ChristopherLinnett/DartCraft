// The refusal of a read, in a slot of its own beside the answer that read last gave.
//
// One slot is for what a read answered and one for the refusal of the read that failed, and both
// are there whether they have anything to say or not. A line that came and went with the read's
// luck would move everything below it, and a field moved out of its place is a field begun again:
// what was typed into it, the focus it held, and the state it held them in are gone with the place.

import 'package:material_ui/material_ui.dart';

/// The refusal [words], in the place kept for it, or nothing at all where the read answered.
class RefusalSlot extends StatelessWidget {
  /// The slot saying [words], or empty where [words] is null.
  const RefusalSlot({super.key, required this.words});

  /// What the read that failed was answered with, in its own words, or null where nothing failed.
  final String? words;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: words == null
        ? const SizedBox(height: 0)
        : Text(
            words!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
  );
}
