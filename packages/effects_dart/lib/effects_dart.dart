/// EffectCraft's motion-graphics engine for Flutter.
///
/// The package is the EffectCraft plugin of `dart_craft`, the universal core
/// it is built on. It exports `dart_craft`'s public library whole, so an app
/// adds this package alone and has every type a call takes or throws.
library;

export 'package:dart_craft/dart_craft.dart';

export 'src/composition_preview.dart'
    show CompositionPreviews, compositionSource;
export 'src/controllers/document_controller.dart' show DocumentController;
export 'src/controllers/document_gesture.dart' show DocumentGesture;
export 'src/controllers/export_controller.dart' show ExportController;
export 'src/controllers/export_values.dart';
export 'src/controllers/frame_pacer.dart' show FramePacer;
export 'src/controllers/inspector_controller.dart' show InspectorController;
export 'src/controllers/inspector_values.dart';
export 'src/controllers/playback_controller.dart' show PlaybackController;
export 'src/controllers/timeline_controller.dart' show TimelineController;
export 'src/effects_engine.dart' show EffectsEngine;
export 'src/export_calls.dart' show ExportCalls;
export 'src/engine_job.dart' show EngineJob;
export 'src/engine_transport.dart' show EngineTransport;
export 'src/generated/facade.dart';
export 'src/item_reference.dart' show ItemReference;
export 'src/json_null.dart' show JsonNull, jsonNull;
export 'src/preview_transport.dart' show PreviewingTransport;
export 'src/run_step.dart' show RunStep;
export 'src/task_telling_transport.dart' show TaskTellingTransport;
export 'src/state/composition_values.dart';
export 'src/state/document_slice.dart' show DocumentSlice;
export 'src/state/editor_values.dart';
export 'src/state/effects_document.dart';
export 'src/state/history_values.dart';
export 'src/state/jobs_values.dart';
export 'src/state/project_values.dart';
export 'src/state/property_values.dart';
export 'src/templates.dart'
    show TemplateCalls, TemplateControl, TemplateInstance;
