// Templates: the engine's `template.open` and `template.render`, which are methods of its method
// table and no commands, so they extend the generated `templates` namespace rather than the
// engine, and an opened template's controls, which are set and read through the commands of the
// `essential` namespace.

import 'dart:convert';

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart' show immutable;

import 'effects_engine.dart';
import 'engine_job.dart';
import 'engine_methods.dart';
import 'generated/facade.dart';
import 'item_reference.dart';
import 'reply_shape.dart';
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
  /// [TemplateInstance]: the composition it plays in, and the warnings of the fonts the device
  /// lacks.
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
  /// but a file's path. An [InternalErrorException] when the open itself answered and the lookup
  /// of the instance layer then failed: its sentence names the composition the open made and
  /// says that the open stands in the project as a step of its history of its own, which an undo
  /// takes back while it is still the newest.
  Future<TemplateInstance> open(
    String template, {
    Map<String, Object?> values = const <String, Object?>{},
  }) async {
    final Object? reply = await engine.request(
      EngineMethods.templateOpen,
      _fields(template, values),
    );
    final ReplyValue answer = ReplyValue(EngineMethods.templateOpen, reply);
    final int compId = answer['comp'].wholeNumber;
    final ItemReference comp = ItemReference.id(compId);
    final ReplyValue? warnings = answer.optional('warnings');
    final List<Object?> fontWarnings = warnings == null || warnings.isNull
        ? const <Object?>[]
        : List<Object?>.unmodifiable(
            warnings.each((ReplyValue warning) => warning.json),
          );
    // `essential.set` names the layer a control sits on, and `template.open` answers only the
    // wrapper composition; the wrapper is the template's duplicate emptied of layers and holds
    // exactly one, the instance, so the wrapper's one layer is the instance's.
    //
    // By now the engine has made the open and its undo step stands in the project, so whatever
    // the lookup of that layer then answers — a refusal or an answer of the wrong shape — is
    // told as a failure of the lookup, not of the open: the open stands, and an undo takes it
    // back.
    int layerId;
    try {
      final ReplyValue wrapper = ReplyValue(
        EngineCommandIds.compInfo,
        await engine.comp.info(comp: comp),
      );
      final List<ReplyValue> layers = wrapper['layers'].each(
        (ReplyValue layer) => layer,
      );
      if (layers.isEmpty) {
        throw answeredBadly(
          EngineCommandIds.compInfo,
          wrapper['layers'].value,
          'a list that holds the instance layer',
          field: 'layers',
        );
      }
      layerId = layers.first['id'].wholeNumber;
    } on CraftException catch (found) {
      throw _openStands(compId, found);
    }
    return TemplateInstance._(
      engine,
      comp,
      ItemReference.id(layerId),
      fontWarnings,
    );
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
      ..._fields(template, values),
      'output': output,
    });
  }
}

/// The keys of an open and of a render alike: the template's path, and the `values` when there
/// are any, as the engine reads a missing key.
Map<String, Object?> _fields(String template, Map<String, Object?> values) =>
    <String, Object?>{
      'template': template,
      if (values.isNotEmpty) 'values': values,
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

  /// Sets the media control named [control] to the image or video file at [path]: the engine
  /// imports the file into the project first, as its own template runner imports a media
  /// control's file, and then points the control at what it imported. The file lies in one of the
  /// folders the engine was started in. Answers what the engine answered.
  ///
  /// The import and the set are two calls, and the engine takes whatever else it is asked between
  /// them. The import is a step of its own, so it stands when the control then refuses it. The set
  /// names the item the import made, and the engine refuses it once that item is gone: with an undo
  /// of the import, and so with one past the open, and with another project in this one's place. So
  /// what comes between turns the set to no other instance that has been given these ids, unless the
  /// item's id has been given out again too.
  ///
  /// Throws a [CommandFailedException] of the command `file.import`, in the words of the engine's
  /// template runner, when the file does not import or imports as no footage, a
  /// [NotFoundException] when no control bears that name, and another [CraftException] for
  /// whatever else the engine refuses.
  Future<Object?> setMedia(String control, String path) async {
    // What names a reply by key never refuses the call: a reply without the key, or one that is
    // no object, reads as the call not naming it, and so as a file that did not import.
    final Map<String, Object?> imported =
        asJsonObject(await _engine.file.import_(paths: <String>[path])) ??
        const <String, Object?>{};
    final Object? failures = imported['errors'];
    if (failures is List<Object?> && failures.isNotEmpty) {
      throw _importRefused(
        'control `$control`: cannot import $path: ${jsonEncode(failures.first)}',
      );
    }
    final Object? items = imported['items'];
    if (items is! List<Object?> || items.isEmpty) {
      throw _importRefused(
        'control `$control`: $path did not import as footage',
      );
    }
    return _engine.essential.set_(
      layer: layer,
      control: ItemReference.name(control),
      item: items.first,
      extra: _place,
    );
  }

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

  /// The composition the instance's layer is named in. A layer is named within a composition, and
  /// one left out is read in the document's active one, which the next open, or any call that
  /// opens another composition, changes: an instance named without it would set another card's
  /// control, or none.
  Map<String, Object?> get _place => <String, Object?>{'comp': comp};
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

/// A media control's file the engine did not import, in the words the engine's own template runner
/// refuses one with: no engine call answers this failure itself, so its detail is its message too.
CommandFailedException _importRefused(String words) =>
    CommandFailedException(EngineCommandIds.fileImport, words, message: words);

/// The failure of the lookup of the instance layer of an open the engine answered, where [found]
/// is what the lookup answered. The engine had made the composition before it answered, so the
/// caller is told besides that the open stands in the project as composition [compId], a step of
/// the history of its own, and that an undo takes it back while it is still the newest: an undo
/// takes back the newest step, which is another edit's once one follows. No engine call answers that
/// an earlier one stood: this package does, and its internal failure is how its own findings read.
InternalErrorException _openStands(int compId, CraftException found) {
  final String words =
      '${found.message}; the open stands in the project as composition '
      '$compId, a step of the history of its own, which an undo takes back while it is still the '
      'newest';
  return InternalErrorException(words, message: words);
}
