// What an app does with an engine: it calls the engine's commands as typed
// methods, reads what they answer, and tells one kind of refusal from another
// by its type. The app shows what this says. A test holds what each call
// sends, with no engine, and the integration tests hold every line it says
// against a running one.

import 'package:effects_dart/effects_dart.dart';

/// Walks [engine], which holds a new document, through a first use of the
/// package, and says through [say] what each step read back from the engine.
Future<void> tour(EffectsEngine engine, void Function(String line) say) async {
  // A command is a method of its namespace, and each key it takes is a named
  // parameter: of the key's type where the engine says what that is, as the
  // duration and the colour are here, and any JSON value where it does not.
  // `new` is a word Dart keeps to itself, so that method is spelled `new_`.
  //
  // Each of these two commands answers the id of what it made, and the id is
  // how to name it from then on. A name is not: the engine gives a new layer
  // another name when the one asked for is taken.
  final int comp = valueIn<int>(
    await engine.comp.new_(
      name: 'Title card',
      width: 1920,
      height: 1080,
      duration: 10,
    ),
    'comp',
  );
  final int layer = valueIn<int>(
    await engine.layer.newSolid(
      name: 'Backdrop',
      color: const HexColor('#102030'),
    ),
    'layer',
  );
  final Object? made = await engine.comp.info(comp: comp);
  say(
    'made the composition "${valueIn<String>(made, 'name')}", '
    '${valueIn<int>(made, 'width')} by ${valueIn<int>(made, 'height')}, '
    'with ${valueIn<List<Object?>>(made, 'layers').length} layer in it',
  );

  // A key with listed words takes one of them as a constant.
  await engine.layer.addMask(layer: layer, shape: LayerAddMaskShape.ellipse);

  // The type of such a key is open: any other word is a value of it too, made
  // from the word, so a word a later engine adds needs no new version of this
  // package. This one is sent nowhere, since today's engine would refuse it.
  const LayerAddMaskShape later = LayerAddMaskShape('heart');
  say('a word the list does not hold is still a value: $later');

  // A namespace below another reads as its commands' ids do.
  final Object? inverted = await engine.layer.mask.invert(
    layer: layer,
    value: true,
  );
  say('inverted ${valueIn<int>(inverted, 'masks')} mask of the layer');

  // A namespace that is a command itself is called: this one takes back the
  // two steps before it, and answers what can now be done again.
  final Object? history = await engine.edit.history(steps: 2);
  say(
    'took back ${valueIn<List<Object?>>(history, 'redo').length} steps: the '
    'mask and its inversion',
  );

  // A key the typed parameters do not cover goes through as it is, and the
  // engine checks it as it checks every key: here the composition to act in,
  // which the engine takes on every command, by the name the package gives it.
  await engine.layer.addMask(
    layer: layer,
    extra: <String, Object?>{EffectsEngine.compositionKey: comp},
  );
  say('masked the layer again, naming its composition in an extra key');

  // What the engine refuses reaches the caller as the exception of its kind.
  try {
    await engine.layer.addMask(layer: absentLayer);
  } on NotFoundException catch (refusal) {
    say('make the layer first: ${refusal.message}');
  }
}

/// The id of a layer the tour never makes: a new document counts its ids up
/// from one, and the tour makes a handful of things.
const int absentLayer = 9000;

/// What [reply] holds under [key], as a [T]. What a command answers is JSON,
/// so its shape is read and never taken on trust.
T valueIn<T extends Object>(Object? reply, String key) {
  if (reply case final Map<Object?, Object?> answer) {
    if (answer[key] case final T value) return value;
  }
  throw StateError('the reply $reply holds no $T under $key');
}
