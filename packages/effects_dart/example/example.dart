// What an app does with this package: it holds an engine, calls the engine's
// commands as typed methods, reads what they answer, and tells one kind of
// refusal from another by its type. The engine here is carried by a stand-in
// transport, written as an app's own tests write one to run its code with no
// engine: it prints what each call sends.

import 'dart:convert';
import 'dart:io';

import 'package:effects_dart/effects_dart.dart';

/// The sentence `layer.addMask` is refused with when it is asked for a layer
/// 9 that is not there: the command, then the engine's own words.
const String noSuchLayer = 'layer.addMask: no layer 9';

/// A stand-in for the engine: it prints each request it is sent. Of what an
/// engine answers it gives the two replies this example reads, the ids of the
/// composition and of the layer as the engine counts them in a new project,
/// and answers nothing to the other calls. It refuses a command on layer 9,
/// which it does not have, as an engine refuses one.
final class PrintingTransport implements EngineTransport {
  @override
  Future<Object?> request(String method, Map<String, Object?> params) async {
    stdout.writeln('$method ${jsonEncode(params)}');
    return switch (params) {
      {'params': {'layer': 9}} => throw const NotFoundException(
        noSuchLayer,
        message: noSuchLayer,
      ),
      {'command': EngineCommandIds.compNew} => <String, Object?>{'comp': 1},
      {'command': EngineCommandIds.layerNewSolid} => <String, Object?>{
        'layer': 4,
      },
      _ => null,
    };
  }

  @override
  Future<String?> mcp(String line) async => null;

  // This engine answers no line, as text or as JSON.
  @override
  Future<Object?> mcpJson(
    Object? message, {
    Object? Function(Object? reply)? thenParse,
  }) async => null;
}

/// The id a command that made something answers under [key]. What a command
/// answers is JSON, so its shape is read and never taken on trust.
int idIn(Object? reply, String key) {
  if (reply case final Map<String, Object?> answer) {
    if (answer[key] case final int id) return id;
  }
  throw StateError('the reply $reply holds no id under $key');
}

Future<void> main() async {
  final EffectsEngine engine = EffectsEngine(PrintingTransport());

  // A command is a method of its namespace, and each key it takes is a named
  // parameter: of the key's type where the engine says what that is, as the
  // duration and the colour are here, and any JSON value where it does not.
  // `new` is a word Dart keeps to itself, so that method is spelled `new_`.
  //
  // Each of these two commands answers the id of what it made, and the id is
  // how to name it from then on. A name is not: the engine gives a new layer
  // another name when the one asked for is taken.
  final int comp = idIn(
    await engine.comp.new_(
      name: 'Title card',
      width: 1920,
      height: 1080,
      duration: 10,
    ),
    'comp',
  );
  final int layer = idIn(
    await engine.layer.newSolid(
      name: 'Backdrop',
      color: const HexColor('#102030'),
    ),
    'layer',
  );

  // A key with listed words takes one of them as a constant.
  await engine.layer.addMask(layer: layer, shape: LayerAddMaskShape.ellipse);

  // The type of such a key is open: any other word is a value of it too, made
  // from the word, so a word a later engine adds needs no new version of this
  // package. This one is sent nowhere, since today's engine would refuse it.
  const LayerAddMaskShape later = LayerAddMaskShape('heart');
  stdout.writeln('a word the list does not hold is still a value: $later');

  // A namespace below another reads as its commands' ids do, and one that is
  // a command itself is called: this one takes back the two steps before it.
  await engine.layer.mask.invert(layer: layer, value: true);
  await engine.edit.history(steps: 2);

  // A key the typed parameters do not cover goes through as it is, and the
  // engine checks it as it checks every key: here the composition to act in,
  // which the engine takes on every command.
  await engine.layer.addMask(
    layer: layer,
    extra: <String, Object?>{'comp': comp},
  );

  // What the engine refuses reaches the caller as the exception of its kind.
  try {
    await engine.layer.addMask(layer: 9);
  } on NotFoundException catch (refusal) {
    stdout.writeln('make the layer first: ${refusal.message}');
  }
}
