// What a person does in the editor, as the integration test of it and the proof of its restart
// (`tool/editor_restart.dart`) both do it: through its screens, with the controller each has.

import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

/// The button that opens the import sheet.
final Finder importButton = find.widgetWithText(FilledButton, 'Import media');

/// The row of the media pane that holds [name].
Finder mediaRow(String name) => find.descendant(
  of: find.byType(Card),
  matching: find.widgetWithText(ListTile, name),
);

/// What the row of the media pane that holds [name] says of it, under its name.
String mediaDetail(WidgetController editor, String name) {
  final ListTile row = editor.widget<ListTile>(mediaRow(name));
  return switch (row.subtitle) {
    Text(:final String data) => data,
    final Widget? other => throw StateError('$name says $other'),
  };
}

/// The files of the open project that the engine does not find, as it looks for them now. What the
/// media pane says is what the engine last noted, and a project that was opened is noted as it was
/// saved until the editor has its files looked for.
Future<List<Object?>> missingMedia() async {
  final EffectsDocument open = (await answered(
    EffectsDocument.running(),
    'the running documents',
  )).single;
  return switch (await answered(
    open.engine.footage.missing(),
    'the missing footage',
  )) {
    {'missing': final List<Object?> missing} => missing,
    final Object? other => throw StateError('footage.missing answered $other'),
  };
}

/// Draws until [done], and fails rather than waits for good, with [what] never came and what the
/// screen says.
Future<void> waitFor(
  WidgetController editor,
  bool Function() done,
  String what,
) => pumpUntil(
  editor,
  done,
  what,
  standsAt: () => <String?>[
    for (final Text text in editor.widgetList<Text>(find.byType(Text)))
      text.data,
  ],
);

/// Draws until [finder] finds something and what moves has come to rest: a page that slides in
/// would move from under a tap, and a sheet that slides away would take it.
Future<void> until(WidgetController editor, Finder finder) async {
  await waitFor(editor, () => finder.evaluate().isNotEmpty, '$finder');
  await settleFrames(editor, 'the rest after $finder came');
}

/// Writes [text] into the one field the screen shows, through its controller, which tells the
/// field's `onChanged` nothing: for a field whose text is read when something else is pressed.
void write(WidgetController editor, String text) =>
    editor.widget<EditableText>(find.byType(EditableText)).controller.text =
        text;

/// Types [text] into the one field the screen shows as the keyboard's edit reaches it, so the field
/// tells its `onChanged` as it does when a person types. The edit is handed to the field's own
/// `updateEditingValue`, where the platform's text input ends, which every build delivers.
/// `WidgetTester.enterText` sends it through the platform channel under the client id -1, which
/// only a debug build lets through to a field when no test text input is registered, and the
/// integration binding registers none: in a profile build the field never hears it.
void type(WidgetController editor, String text) => editor
    .state<EditableTextState>(find.byType(EditableText))
    .updateEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
    );

/// Makes the project called [name], and waits until it is open.
Future<void> makeProject(WidgetController editor, String name) async {
  await until(editor, find.text('New project'));
  await editor.tap(find.text('New project'));
  await until(editor, find.byType(EditableText));
  write(editor, name);
  await editor.tap(find.text('Create'));
  await until(editor, find.text('No media in this project yet'));
}

/// Opens the project called [name], and waits until it has been read.
Future<void> openProject(WidgetController editor, String name) async {
  await until(editor, find.widgetWithText(ListTile, name));
  await editor.tap(find.widgetWithText(ListTile, name));
  await until(editor, importButton);
  await waitFor(
    editor,
    () => find
        .descendant(
          of: find.byType(Card),
          matching: find.byType(CircularProgressIndicator),
        )
        .evaluate()
        .isEmpty,
    'the project\'s items',
  );
}

/// Takes the sample called [name] from the import sheet, and answers as soon as it is imported.
Future<void> takeSample(WidgetController editor, String name) async {
  await until(editor, importButton);
  await editor.tap(importButton);
  final Finder offer = find.descendant(
    of: find.byType(BottomSheet),
    matching: find.widgetWithText(ListTile, name),
  );
  await until(editor, offer);
  await editor.tap(offer);
  await waitFor(
    editor,
    () => find.text('Imported $name').evaluate().isNotEmpty,
    'the import of $name',
  );
}

/// Imports the sample called [name], and waits until the project's media holds it.
Future<void> importSample(WidgetController editor, String name) async {
  await takeSample(editor, name);
  await until(editor, mediaRow(name));
}

/// Imports the file at [path] through the sheet's own field, whatever comes of it.
Future<void> importPath(WidgetController editor, String path) async {
  await editor.tap(importButton);
  await until(editor, find.byType(EditableText));
  write(editor, path);
  // The sheet scrolls, as it must where a keyboard takes the room.
  await editor.ensureVisible(find.text('Import file'));
  await settleFrames(editor, 'the sheet, scrolled for the keyboard');
  await editor.tap(find.text('Import file'));
}

/// Whether the project has changes to save, as its Save button says.
bool canSave(WidgetController editor) =>
    editor
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.save))
        .onPressed !=
    null;

/// Saves the project, and waits until it shows as saved.
Future<void> save(WidgetController editor) async {
  await waitFor(editor, () => canSave(editor), 'a change to save');
  await editor.tap(find.byTooltip('Save'));
  await waitFor(editor, () => !canSave(editor), 'the project as saved');
}

/// Presses the page's back button.
Future<void> goBack(WidgetController editor) =>
    editor.tap(find.byType(BackButton));
