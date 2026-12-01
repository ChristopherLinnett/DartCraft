// How a control of a template is filled: by the type the engine gives it, and never by its name.
// One the engine gives another type, and one whose value is not of the shape its type has, is shown
// as one this editor has no way of filling, with that type and that value.

import 'package:effects_dart/effects_dart.dart';

import '../common/failure_words.dart';
import 'value_words.dart';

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

/// Why [control] is left unfilled here, with the type the engine gives it.
String cannotFillWords(TemplateControl control) =>
    '$cannotFillStart${control.type ?? 'none'}';

/// The field a control is filled in.
final class ControlField {
  const ControlField._(
    this.label,
    this.holds,
    this._value, {
    this.multiline = false,
  });

  /// The field of [control], or `null` where there is no way of filling it here.
  static ControlField? of(TemplateControl control) {
    final Object? value = control.value;
    // What is sent is what was written, where it is nothing the type has another form for: whether
    // the control takes it is the engine's to say, in its own words.
    return switch (control.type) {
      textControlType => switch (textOf(value)) {
        // A field of one line takes every line break out of what it is given, and the engine keeps
        // every one a text control holds.
        final String text => ControlField._(
          textFieldLabel,
          text,
          (String written) => written,
          multiline: true,
        ),
        null => null,
      },
      colourControlType => switch (colourOf(value)) {
        final String colour => ControlField._(
          colourFieldLabel,
          colour,
          HexColor.new,
        ),
        null => null,
      },
      numberControlType => switch (numberOf(value)) {
        final String number => ControlField._(
          numberFieldLabel,
          number,
          _numberIn,
        ),
        null => null,
      },
      // What the engine answers a media control holds is the item it made of the file, which it
      // counts rather than spells: the field shows that answer, and asks for the file's path.
      mediaControlType => ControlField._(
        mediaFieldLabel,
        textOf(value) ?? valueWords(value),
        null,
      ),
      _ => null,
    };
  }

  /// What the field is called.
  final String label;

  /// What the engine answers the control holds, as the field shows it.
  final String holds;

  /// Whether the field takes more than one line.
  final bool multiline;

  /// What is sent for what was written, or `null` where what was written is a file's path.
  final Object Function(String written)? _value;

  /// Fills [control] of [instance] with what was [written]: in one call of the engine's own control
  /// setting, which is one step of its undo history, and a file by the two that
  /// [TemplateInstance.setMedia] makes.
  ///
  /// Throws what the engine refuses with, as a [CraftException]. A media file that imported and a
  /// control that then refused it is told together: the import is a step of the engine's undo
  /// history of its own, and nothing takes it back.
  Future<void> fill(
    TemplateInstance instance,
    TemplateControl control,
    String written,
  ) => switch (_value) {
    null => _mediaInto(instance, control, written),
    final Object Function(String) value => instance.set(
      control.name,
      value(written),
    ),
  };

  /// Fills the media control [control] of [instance] with the file at [written], and tells a
  /// refusal that came after the import — the control's own words beside the import that stands,
  /// so what was committed is not hidden by what was refused. A refusal of the import itself says
  /// nothing stands, and is left as the engine said it.
  Future<void> _mediaInto(
    TemplateInstance instance,
    TemplateControl control,
    String written,
  ) async {
    try {
      await instance.setMedia(control.name, written);
    } on CraftException catch (refusal) {
      if (refusal is CommandFailedException &&
          refusal.command == EngineCommandIds.fileImport) {
        rethrow;
      }
      throw _ImportStands(refusal);
    }
  }
}

/// A media control's refusal of what was written after its file had imported: the engine keeps the
/// import as a step of the undo history of its own, so the refusal is told beside what stands.
final class _ImportStands implements Exception {
  /// The control's refusal, in [refusal].
  const _ImportStands(this.refusal);

  /// What the control answered the fill with.
  final CraftException refusal;

  @override
  String toString() =>
      '${wordsOf(refusal)}. The file is imported in the project as a step of '
      'its own and stands there until it is undone.';
}

/// The number [written] spells, or what was written where it spells none JSON has.
Object _numberIn(String written) => switch (num.tryParse(written.trim())) {
  final num number when number.isFinite => number,
  _ => written,
};
