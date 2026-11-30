// How a control of a template is filled: by the type the engine gives it, and never by its name.
// Every control the engine answers a type for is filled the way that type says, in one call that is
// one step of the engine's undo history; one it answers another type for is shown as one this editor
// has no way of filling, with that type.

import 'package:effects_dart/effects_dart.dart';

/// The type the engine gives a control whose value is written as text.
const String textControlType = 'text';

/// The type the engine gives a control whose value is a colour.
const String colourControlType = 'color';

/// The type the engine gives a control whose value is a number.
const String numberControlType = 'number';

/// The type the engine gives a control whose value is a file the engine has read.
const String mediaControlType = 'media';

/// What the pane asks a person for to fill a control of each type, in the field it offers: what the
/// engine answers it holds, put right, or the file's path where its value is a file.
const String textFieldLabel = 'Its text';

/// [textFieldLabel], for a control whose value is a colour.
const String colourFieldLabel = 'Its colour';

/// [textFieldLabel], for a control whose value is a number.
const String numberFieldLabel = 'Its number';

/// [textFieldLabel], for a control whose value is a file: the path to put in it.
const String mediaFieldLabel = 'The file to put in it';

/// The words that say a control has no way of filling here; the type the engine gives it follows
/// them, or the word for its having none.
const String cannotFillStart =
    'nothing here can fill it: the engine gives it the type ';

/// Opens the template at [path] in the project [document] holds open, giving it no values: each
/// control is left as the template made it and filled from the pane afterwards.
///
/// Throws what the engine refuses the open with, as a [CraftException]: a file that is no template,
/// one outside the folders the engine reads, or one the engine cannot read.
Future<TemplateInstance> openTemplate(EffectsDocument document, String path) =>
    document.engine.templates.open(path);

/// Writes [value] as what [control] holds, in one call of the engine's own control setting, so that
/// one finished fill is one step of the engine's undo history.
///
/// Throws what the engine refuses with, as a [CraftException]: a value the control will not take,
/// named in the engine's words, or an instance the engine no longer holds.
Future<void> fillControl(
  TemplateInstance instance,
  TemplateControl control,
  Object? value,
) => instance.set(control.name, value);

/// Gives [control] the file at [path], which the engine imports into the project and then puts in the
/// control, as one pair of its own calls.
///
/// Throws what the engine refuses with, as a [CraftException], in its own words for a file it will
/// not read or that is no footage, and for an instance it no longer holds.
Future<void> fillMediaControl(
  TemplateInstance instance,
  TemplateControl control,
  String path,
) => instance.setMedia(control.name, path);

/// The controls the engine answers for [instance], or what it answers instead: where it no longer
/// holds the composition the instance was opened in, its own refusal is what is shown.
Future<List<TemplateControl>> readControls(TemplateInstance instance) =>
    instance.controls();

/// The colour to send for [text]: as the engine writes a colour, when [text] is the digits it writes
/// one with, and as it was written otherwise, so that a colour that is none is answered by the engine
/// in its own words and not by this editor in its place.
Object colourFromText(String text) =>
    _isColourDigits(text) ? HexColor(text) : text;

/// The number to send for [text]: as the engine counts it, when [text] is a number, and as it was
/// written otherwise, so that a number that is none is answered by the engine in its own words.
Object numberFromText(String text) => num.tryParse(text.trim()) ?? text;

/// Why [control] is left unfilled here, with the type the engine gives it.
String cannotFillWords(TemplateControl control) => wordsOfType(control.type);

/// The words that say a control the engine answers the type [type] is one this pane has no way of
/// filling: the same words the card of an instance shows, for a type asked of them directly.
String wordsOfType(String? type) => '$cannotFillStart${type ?? 'none'}';

/// Whether [text] is a colour spelled as the engine spells one: a hash and six or eight digits.
bool _isColourDigits(String text) {
  if (text.length != 7 && text.length != 9) return false;
  if (text.codeUnitAt(0) != 0x23) return false;
  for (final int unit in text.codeUnits.skip(1)) {
    final bool digit = unit >= 0x30 && unit <= 0x39;
    final bool letter = (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x66;
    if (!digit && !letter) return false;
  }
  return true;
}
