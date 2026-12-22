/// The keys of EffectCraft's commands, as the typed facade writes them.
///
/// Each command that takes a key has a class of its keys here, named after the
/// command: `LayerTimingKeys` holds those of `layer.timing`. A command's typed
/// call and its typed step write every key through these constants, so a key
/// the engine renames changes the call, the step and whatever reads the
/// constant at once, and a constant that goes stops the code that names it
/// from compiling. Each constant is a `CommandKey`: a `String`, which a map of
/// a command's parameters takes as a key unchanged, of a type of its own, so a
/// reader of what a command was sent can take a key and refuse any other
/// string.
///
/// An app calls a command through the facade that
/// `package:effects_dart/effects_dart.dart` exports, whose parameters are
/// these keys, so it needs none of them to call one. They are for code that
/// reads what a command was sent, as an engine that stands in for the real one
/// in an app's tests does, and for a test that holds a step to the keys it
/// carries.
library;

export 'src/generated/command_keys.dart';
