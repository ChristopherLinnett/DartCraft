// Where a pane's gathering of its fields that can hold something typed and not written yet stands:
// the shared list of the finishes a leave asks, one floor under the session's asking of the parts —
// the pane asks what it gathered in the session's place and hands the answer up. Each field gives
// itself while it stands in the pane and takes itself off as it goes.

import 'package:flutter/widgets.dart';

import '../common/leave_finishes.dart';

/// Gives [fields] to every field under it to give itself to: a field of a pane that gathers them
/// finds them here, and one under no such pane finds none and finishes as it ever did, on its own.
final class UnfinishedFieldsScope extends InheritedWidget {
  /// Gathers its fields under this place in the tree.
  const UnfinishedFieldsScope({
    super.key,
    required this.fields,
    required super.child,
  });

  /// What the pane above gathered its fields into.
  final LeaveFinishes fields;

  /// The fields of the pane above [context], or none where no pane above gathers any.
  static LeaveFinishes? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<UnfinishedFieldsScope>()
      ?.fields;

  @override
  bool updateShouldNotify(UnfinishedFieldsScope oldWidget) =>
      !identical(fields, oldWidget.fields);
}
