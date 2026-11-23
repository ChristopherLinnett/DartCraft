/// EffectCraft's motion-graphics engine for Flutter.
///
/// The package is the EffectCraft plugin of `dart_craft`, the universal core
/// it is built on. It exports `dart_craft`'s public library whole, so an app
/// adds this package alone and has every type a call takes or throws.
library;

export 'package:dart_craft/dart_craft.dart';

export 'src/effects_engine.dart' show EffectsEngine;
export 'src/engine_transport.dart' show EngineTransport;
export 'src/generated/facade.dart';
export 'src/item_reference.dart' show ItemReference;
export 'src/run_step.dart' show RunStep;
export 'src/state/composition_values.dart';
export 'src/state/document_slice.dart' show DocumentSlice;
export 'src/state/editor_values.dart';
export 'src/state/effects_document.dart';
export 'src/state/project_values.dart';
export 'src/state/property_values.dart';
