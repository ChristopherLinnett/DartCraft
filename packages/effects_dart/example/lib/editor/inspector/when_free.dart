import 'package:material_ui/material_ui.dart';

import '../common/edit_turn.dart';
import 'held_slice.dart';

/// Builds what is pressed to change the project, and builds it again, with nothing around it, as it
/// comes to be of use or not: an edit is asked for only while the turn to make one is free, and
/// while what the edit is made of is as the engine answered it last.
class WhenFree extends StatelessWidget {
  /// What [builder] makes of whether it may be pressed, by the turn [edits] and by [read], the slice
  /// the edit is made of, if it is made of any.
  const WhenFree({
    super.key,
    required this.edits,
    this.read,
    required this.builder,
    this.child,
  });

  /// The turn to change the project.
  final EditTurn edits;

  /// What the edit is made of, or `null`.
  final HeldSlice<Object>? read;

  /// Builds what is pressed.
  final Widget Function(BuildContext context, bool mayPress, Widget? child)
  builder;

  /// What [builder] is handed, which is not built again.
  final Widget? child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(<Listenable?>[edits, read?.failure]),
    builder: (BuildContext context, Widget? child) =>
        builder(context, edits.value && read?.failure.value == null, child),
    child: child,
  );
}
