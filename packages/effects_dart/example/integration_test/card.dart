// What the integration tests do with the parent's Birthday Card, as an app would: open it, fill its
// controls, and render it to a file. The README's template blocks are held to these lines.

import 'dart:io';

import 'package:effects_dart/effects_dart.dart';
import 'package:integration_waits/waits.dart';

/// Opens the Birthday Card [template], a file in one of the folders [engine] was started in,
/// puts [name] in its Name control as it opens, and the picture at the path [photo] in its Photo
/// control.
Future<TemplateInstance> openCard(
  EffectsEngine engine, {
  required File template,
  required String name,
  required String photo,
}) async {
  final TemplateInstance card = await answered(
    engine.templates.open(
      template.path,
      values: <String, Object?>{'Name': name},
    ),
    'the opened template',
  );
  await answered(card.setMedia('Photo', photo), 'the media set');
  return card;
}

/// Renders the Birthday Card [template] with [name] and the picture at the path [photo] to the
/// file the request [output] names, and answers the render as a job: it reports its progress, and
/// ends with the engine's answer.
Future<EngineJob> renderCard(
  EffectsEngine engine, {
  required File template,
  required String name,
  required String photo,
  required Map<String, Object?> output,
}) async {
  final EngineJob job = await answered(
    engine.templates.render(
      template.path,
      values: <String, Object?>{'Name': name, 'Photo': photo},
      output: output,
    ),
    'the render',
  );
  return job;
}
