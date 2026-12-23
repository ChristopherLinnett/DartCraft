// What an engine that stands in for the real one was sent with a command: its parameters, read by
// the keys the facade generates.

import 'package:effects_dart/command_keys.dart';
import 'package:effects_dart/effects_dart.dart';

/// The parameters a command was sent with, as an engine that stands in for the real one, or a test
/// of what was sent, reads them: the map a call or a step of the facade wrote, under its own type.
///
/// It is the map it is, but every member that takes a key takes a [CommandKey], a constant of
/// `package:effects_dart/command_keys.dart`, and [composition] reads `EffectsEngine.compositionKey`,
/// the one key the engine takes with every command, whichever command's typed call takes it as
/// `comp` and whichever takes it among its extra keys. A key read by a string
/// written by hand, which a key the engine renames would leave behind, does not compile. Its type
/// also tells it from every other map a stand-in holds, the replies it answers among them, so
/// `test/command_keys_test.dart` can hold what the compiler cannot: a key a test writes into one or
/// expects of one, a map pattern matched against one, and one held as a plain map.
extension type const SentParams(Map<String, Object?> _sent)
    implements Map<String, Object?> {
  /// The value sent under [key].
  Object? operator [](CommandKey key) => _sent[key];

  /// The composition the command was sent to act in, sent under `EffectsEngine.compositionKey`, or
  /// `null` where it names none: read [plain], so a reference, which a typed call's `comp` takes,
  /// reads as the id or the name it holds.
  Object? get composition => plain(_sent[EffectsEngine.compositionKey]);

  /// Whether the command was sent a composition to act in, under `EffectsEngine.compositionKey`.
  bool get namesComposition => _sent.containsKey(EffectsEngine.compositionKey);

  /// Sends [value] under [key], as a stand-in that builds what a command was sent does.
  void operator []=(CommandKey key, Object? value) => _sent[key] = value;

  /// Whether a value was sent under [key].
  bool containsKey(CommandKey key) => _sent.containsKey(key);

  /// Takes the value sent under [key] away, and answers it.
  Object? remove(CommandKey key) => _sent.remove(key);

  /// The value sent under [key], sending [ifAbsent]'s first where none was.
  Object? putIfAbsent(CommandKey key, Object? Function() ifAbsent) =>
      _sent.putIfAbsent(key, ifAbsent);

  /// Changes the value sent under [key], as [Map.update] does.
  Object? update(
    CommandKey key,
    Object? Function(Object? value) update, {
    Object? Function()? ifAbsent,
  }) => _sent.update(key, update, ifAbsent: ifAbsent);
}

/// [value] as a typed call gave it, a typed value read as the JSON it says it is, such as a
/// reference as the id it names: unlike the JSON a call is encoded to, it leaves a real that holds a
/// whole number a real, for a stand-in that reads the two apart.
Object? plain(Object? value) =>
    value is JsonRepresentable ? value.toJson() : value;

/// The one of [ids] that [named] names by itself alone, as [ItemReference.id] writes an id, which is
/// how the controllers and the document's reads name a layer or an effect; `null` where it names
/// none of them. A stand-in reads a reference by the writing of each id it holds, so nothing here
/// takes the engine's words for a reference apart.
int? namedAmong(Object? named, Iterable<int> ids) {
  for (final int id in ids) {
    if (ItemReference.id(id).toJson() == plain(named)) return id;
  }
  return null;
}

/// The key [command] carries the key of its undo step under, and what [sent], its parameters,
/// carries there; `null` for a command that takes none. The engine folds the calls that carry one
/// such key into one step, and each command names it as its own key: these are the commands a
/// controller's drag sends.
(String, Object?)? undoStepIn(String command, SentParams sent) =>
    switch (command) {
      EngineCommandIds.layerTiming => (
        LayerTimingKeys.merge,
        sent[LayerTimingKeys.merge],
      ),
      EngineCommandIds.propSet => (PropSetKeys.merge, sent[PropSetKeys.merge]),
      EngineCommandIds.keysSet => (KeysSetKeys.merge, sent[KeysSetKeys.merge]),
      _ => null,
    };
