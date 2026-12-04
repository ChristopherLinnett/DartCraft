// Where a pane's gathering of its fields that can hold something typed and not written yet stands:
// the shared list of the finishes a leave asks, one floor under the session's asking of the parts —
// the pane asks what it gathered in the session's place and hands the answer up. Each field gives
// itself while it stands in the pane and takes itself off as it goes.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../common/leave_finishes.dart';

/// Gives [fields] and [leaving] to every field under it to take up: a field of a pane that
/// gathers them finds them here, and one under no such pane finds none and finishes as it ever
/// did, on its own.
final class UnfinishedFieldsScope extends InheritedWidget {
  /// Gathers its fields under this place in the tree.
  const UnfinishedFieldsScope({
    super.key,
    required this.fields,
    required this.leaving,
    required super.child,
  });

  /// What the pane above gathered its fields into.
  final LeaveFinishes fields;

  /// Whether a leaving of the project is on its way, as the shell of the workspace says it.
  /// A field under this scope takes no typing while it stands: what the keyboard hands it
  /// while the leaving is weighing the fields is put back, since what arrives after the
  /// weighing would stand dropped when the leaving goes on.
  final ValueListenable<bool> leaving;

  /// The fields of the pane above [context], or none where no pane above gathers any.
  static LeaveFinishes? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<UnfinishedFieldsScope>()
      ?.fields;

  /// The saying of the leaving for the pane above [context], or none where no pane above
  /// gathers its fields.
  static ValueListenable<bool>? leavingOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<UnfinishedFieldsScope>()
      ?.leaving;

  @override
  bool updateShouldNotify(UnfinishedFieldsScope oldWidget) =>
      !identical(fields, oldWidget.fields) ||
      !identical(leaving, oldWidget.leaving);
}
