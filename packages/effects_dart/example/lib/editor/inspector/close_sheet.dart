import 'package:material_ui/material_ui.dart';

/// Whether the sheet [context] is in is open: one that was dismissed is there until it has slid away.
bool sheetIsOpen(BuildContext context) =>
    context.mounted && (ModalRoute.of(context)?.isCurrent ?? false);

/// Closes the sheet [context] is in, unless it was dismissed: a pop would then take the page under
/// it.
void closeSheet(BuildContext context) {
  if (sheetIsOpen(context)) Navigator.of(context).pop();
}
