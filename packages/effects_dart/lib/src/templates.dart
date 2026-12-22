// Templates: the engine's `template.open` and `template.render`, which are methods of its method
// table and no commands, so they extend the generated `templates` namespace rather than the
// engine, and an opened template's controls, which are set through the commands of the
// `essential` namespace and, for a media control, through the method `template.setMedia`.

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart' show immutable;

import 'effects_engine.dart';
import 'engine_job.dart';
import 'generated/engine_methods.dart';
import 'generated/facade.dart';
import 'item_reference.dart';
import 'state/json_value.dart';
import 'state/reply_value.dart';

/// The template calls of the engine, which `engine.templates` hands out beside the commands of its
/// namespace.
///
/// ```dart
/// final TemplateInstance card = await engine.templates.open(
///   '$folder/Birthday Card.ectemplate',
///   values: <String, Object?>{'Name': 'Sam'},
/// );
/// await card.setMedia('Photo', '$folder/photo.png');
/// ```
///
/// A template is a Craft document that names its editable controls. The engine reads and writes
/// files only inside the folders it was started in, so a template an app ships among its assets
/// is copied into one of them first, and a media file is too.
extension TemplateCalls on TemplatesCommands {
  /// Opens the `.ectemplate` file at [template] as a live instance, and answers it as a
  /// [TemplateInstance]: the composition it plays in, the layer of it that is the instance, and the
  /// warnings of the fonts the device lacks, all as the engine's `template.open` answers them.
  ///
  /// [values] sets controls as the instance is made, the same values the engine's `template.open`
  /// takes: a control's name, found in any case, and the text, number or colour to set, or the
  /// path of a file for a media control. The engine checks each value as it makes the instance and
  /// refuses one that does not suit its control. [TemplateInstance.set] and
  /// [TemplateInstance.setMedia] set controls after the open.
  ///
  /// The instance lives in the engine's document, and the document of an engine that has one shows
  /// it: the template's own composition appears in the project, and so does the wrapper composition
  /// the instance plays in, which has the template's name, holds the one layer that is the
  /// instance, is [TemplateInstance.comp] and becomes the active composition. The open makes undo
  /// steps, and the project is changed.
  ///
  /// Throws a [NotFoundException] when [values] names a control the template lacks, and another
  /// [CraftException] for whatever else the engine refuses: an [IoException] for a template
  /// outside the folders the engine was started in, a [CommandFailedException] for a value that
  /// does not suit its control, an [InvalidParamsException] for a media control given anything
  /// but a file's path.
  Future<TemplateInstance> open(
    String template, {
    Map<String, Object?> values = const <String, Object?>{},
  }) async {
    final Object? reply = await engine.request(
      EngineMethods.templateOpen,
      _fields(
        template,
        values,
        templateKey: TemplateOpenMethodKeys.template,
        valuesKey: TemplateOpenMethodKeys.values,
      ),
    );
    final ReplyValue answer = ReplyValue(EngineMethods.templateOpen, reply);
    final ItemReference comp = ItemReference.id(answer['comp'].wholeNumber);
    final ReplyValue? warnings = answer.optional('warnings');
    final List<Object?> fontWarnings = warnings == null || warnings.isNull
        ? const <Object?>[]
        : List<Object?>.unmodifiable(
            warnings.each((ReplyValue warning) => warning.json),
          );
    final ItemReference layer = ItemReference.id(
      answer['instance'].wholeNumber,
    );
    return TemplateInstance._(engine, comp, layer, fontWarnings);
  }

  /// Opens the template at [template] afresh and renders its instance to a file, through the
  /// engine's `template.render`, and answers the render as a job once it is under way, as
  /// `engine.export` does for an export: [EngineJob.progress] reports how far it has got,
  /// [EngineJob.result] is the engine's answer, whose `warnings` are those of an open, or the
  /// failure it ended with, and [EngineJob.cancel] stops it, as an export's does.
  ///
  /// [output] is the engine's render request, as `export` takes one, but for the composition: the
  /// `output` file and its `format`, a word the render queue knows a format by. Unlike [open] a
  /// render names no composition of the document, and a request that names `comp` or `queue` is
  /// refused. [values] sets the controls as the instance is made, a media control by the path of
  /// its file.
  ///
  /// The instance is a fresh one, made in the engine's document as an open makes it, and the
  /// render leaves it there: the document of an engine that has one shows another pair of
  /// compositions and the render's own undo steps afterwards.
  ///
  /// The engine writes only inside the folders it was started in, and refuses an `output` that
  /// would overwrite the template. What stands at `output` once the render has ended, a file that
  /// was there before it among it, is what the docs of `EffectsEngine.export` say of an export's
  /// output: an app that wants to keep a file renders to a new name. The engine renders one
  /// export at a time, as `export` does: of a render and another job started together it takes
  /// either first. An engine of a document's holds the render in the document's `jobs` slice,
  /// from now to its end, as an export is held.
  ///
  /// Throws an [InvalidParamsException] that names where [values] or [output] holds something
  /// that is not JSON, before anything is started. What the engine refuses the render with is the
  /// failure of the job's result.
  Future<EngineJob> render(
    String template, {
    required Map<String, Object?> output,
    Map<String, Object?> values = const <String, Object?>{},
  }) async {
    return engine.job(EngineMethods.templateRender, <String, Object?>{
      ..._fields(
        template,
        values,
        templateKey: TemplateRenderMethodKeys.template,
        valuesKey: TemplateRenderMethodKeys.values,
      ),
      TemplateRenderMethodKeys.output: output,
    });
  }
}

/// What an open and a render send alike, each under its own method's keys: the template's path
/// under [templateKey], and [values] under [valuesKey] when there are any, as the engine reads a
/// missing key.
Map<String, Object?> _fields(
  String template,
  Map<String, Object?> values, {
  required String templateKey,
  required String valuesKey,
}) => <String, Object?>{
  templateKey: template,
  if (values.isNotEmpty) valuesKey: values,
};

/// An opened template: the composition it plays in, and the controls to set on it.
///
/// The engine keeps the instance in its document until the project is replaced. It names the
/// instance by the ids of its composition and its layer, and the engine can give those ids out
/// again after the project is replaced, after an undo past the open that made the instance, or
/// when a project is opened from a file, so a call on the instance afterwards may act on whatever
/// then holds them, with no refusal. Until the engine gives an instance an identity of its own, an
/// instance must not be used past such a call.
final class TemplateInstance {
  TemplateInstance._(this._engine, this.comp, this.layer, this.warnings);

  final EffectsEngine _engine;

  /// The wrapper composition the instance plays in: what a preview, a frame or an export of the
  /// instance names as the composition.
  final ItemReference comp;

  /// The one layer of [comp] that is the instance: what `engine.get` and `engine.set` name, with
  /// [comp] and a control's [TemplateControl.path], to read a control's property or animate it.
  final ItemReference layer;

  /// The template's text layers whose font the device lacks, as the open reported them: the engine
  /// substituted a fallback face for each, and says nothing else. Each is the JSON the engine
  /// wrote, an object whose `font` names the face.
  final List<Object?> warnings;

  /// Sets the control named [control] to [value], as the engine sets a control on the instance: a
  /// text for a text control, a number for a number, a colour for a colour.
  ///
  /// [control] is found in any case. A [value] of `null` is a value left out, which the engine
  /// refuses; `jsonNull` sends `null`. Answers what the engine answered.
  ///
  /// Throws a [NotFoundException] when no control bears that name, and a [CraftException] when the
  /// value does not suit the control.
  Future<Object?> set(String control, Object? value) => _engine.essential.set_(
    layer: layer,
    control: ItemReference.name(control),
    value: value,
    extra: _place,
  );

  /// Sets the media control named [control] to the image or video file at [path], through the
  /// engine's `template.setMedia`: the engine imports the file and points the control at what it
  /// imported as one step of its history, as it applies a media value given to [TemplateCalls.open].
  /// The file lies in one of the folders the engine was started in. Answers what the engine
  /// answered, whose `item` is the item the import made.
  ///
  /// Throws a [CommandFailedException] when the file does not import or imports as no footage, a
  /// [NotFoundException] when no control bears that name, and another [CraftException] for whatever
  /// else the engine refuses, each in the engine's words.
  Future<Object?> setMedia(String control, String path) =>
      _engine.request(EngineMethods.templateSetMedia, <String, Object?>{
        TemplateSetMediaMethodKeys.comp: comp,
        TemplateSetMediaMethodKeys.layer: layer,
        TemplateSetMediaMethodKeys.control: control,
        TemplateSetMediaMethodKeys.path: path,
      });

  /// Reads the controls the instance has, in the template's order, with the value each holds now:
  /// the template's own, or what [set] and [setMedia] put there.
  ///
  /// Throws a [CraftException] when the engine cannot answer, and an [InternalErrorException] when
  /// its answer is of the wrong shape.
  Future<List<TemplateControl>> controls() async {
    final ReplyValue answer = ReplyValue(
      EngineCommandIds.essentialInstance,
      await _engine.essential.instance(layer: layer, extra: _place),
    );
    return answer['controls'].each(
      (ReplyValue control) => TemplateControl._(
        name: control['name'].text,
        kind: control['kind'].text,
        type: control['type'].textOrNull,
        path: control['path'].textOrNull,
        overridden: control['overridden'].flag,
        value: control.optional('value')?.json,
      ),
    );
  }

  /// The composition the instance's layer is named in, among the extra keys of each command on the
  /// instance ([EffectsEngine.compositionKey]), as `template.setMedia` names it in its own request
  /// and the parent's own instance names it. A layer is named within a composition, and one left out
  /// is read in the document's active one, which the next open, or any call that opens another
  /// composition, changes: an instance named without it would set another card's control, or none.
  Map<String, Object?> get _place => <String, Object?>{
    EffectsEngine.compositionKey: comp,
  };
}

/// A control of an opened template, as the engine's `essential.instance` lists it.
@immutable
final class TemplateControl {
  const TemplateControl._({
    required this.name,
    required this.kind,
    required this.type,
    required this.path,
    required this.overridden,
    required this.value,
  });

  /// The control's name, which [TemplateInstance.set] takes.
  final String name;

  /// What the control is: `property` for one that drives a property of the template, `mirror` for a
  /// second control of the same property, `media` for one that stands for a file, and the two that
  /// hold no value and only lay a panel out, `group` for a heading of the controls after it and
  /// `comment` for a note.
  final String kind;

  /// The kind of value the control holds, in the engine's word, such as `text`, `color` or
  /// `media`, or `null` for a control that holds none.
  final String? type;

  /// Where the control's property is on the instance layer, such as `essential/eg159`: what
  /// `engine.get` and `engine.set` take as `path`, with [TemplateInstance.layer] and
  /// [TemplateInstance.comp], to read the property whole or animate it. It is `null` for a
  /// control that holds no value.
  final String? path;

  /// Whether the instance's value differs from the template's own.
  final bool overridden;

  /// The control's value as the engine wrote it: text for a text control, a list of numbers for a
  /// colour, the id of the imported item for a media control (a `num`, whether the engine wrote it
  /// `2` or `2.0`), or `null` for a control that holds none.
  final Object? value;

  @override
  bool operator ==(Object other) =>
      other is TemplateControl &&
      other.name == name &&
      other.kind == kind &&
      other.type == type &&
      other.path == path &&
      other.overridden == overridden &&
      jsonEquals(other.value, value);

  @override
  int get hashCode => Object.hash(name, kind, type, path, overridden);

  @override
  String toString() => 'TemplateControl($name, $type, $value)';
}
