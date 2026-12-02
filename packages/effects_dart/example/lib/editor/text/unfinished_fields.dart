// What a pane gathers its fields into that can hold something typed and not written yet, so that
// it can finish one before the project is left. Each field gives itself while it stands in the pane
// and takes itself off as it goes; the pane asks them all through what it gathered, in its place
// on the session's list of what leaving asks.

import 'package:flutter/widgets.dart';

/// The fields of one pane that can hold a draft of the person's, as the pane gathered them.
final class UnfinishedFields {
  final List<Future<bool> Function()> _fields = <Future<bool> Function()>[];

  /// Asks [finish] — a field finishing what it holds, answering whether it stands finished —
  /// whenever the pane is asked to finish what its fields hold, until the call it gives back is
  /// made and takes it off.
  VoidCallback add(Future<bool> Function() finish) {
    _fields.add(finish);
    return () => _fields.remove(finish);
  }

  /// Finishes every field's own, one after another, and answers `false` at the first whose finish
  /// does not: what one field could not write stays the person's, and they have not left the
  /// project to leave it behind.
  Future<bool> finishAll() async {
    for (final Future<bool> Function() finish
        in List<Future<bool> Function()>.of(_fields)) {
      if (!await finish()) return false;
    }
    return true;
  }
}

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
  final UnfinishedFields fields;

  /// The fields of the pane above [context], or none where no pane above gathers any.
  static UnfinishedFields? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<UnfinishedFieldsScope>()
      ?.fields;

  @override
  bool updateShouldNotify(UnfinishedFieldsScope oldWidget) =>
      !identical(fields, oldWidget.fields);
}
