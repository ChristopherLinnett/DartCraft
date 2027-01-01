import CraftBridgeEffects
import Flutter
import dart_craft

/// The plugin Flutter registers with every Flutter engine of the app. It tells the core how an EffectCraft engine
/// starts, and nothing else: the core holds every started engine and answers every call Dart makes of one, through
/// its own adapter of the parent's engine, so no method of the engine is named here but the six of its generic door,
/// the two of its preview into a pixel buffer, the one that asks a request not to wait behind a long job, the one that
/// hands a listener the words of its background tasks and the one that starts a job a task of the system holds, and a
/// command the engine gains needs no change to this file.
public final class EffectsDartPlugin: NSObject, FlutterPlugin {
    /// Flutter's entry to a plugin, once for every Flutter engine of the app.
    ///
    /// The registry is the process's and registering a noun again changes nothing, so a plugin may register on every
    /// attach, and nothing is removed when a Flutter engine detaches: a starter taken away then would be taken from
    /// the others. A starter holds no state, so keeping it costs nothing.
    public static func register(with registrar: FlutterPluginRegistrar) {
        // The noun Dart's `EffectsEngine.start` names, written here and not held in a property, which would be state.
        EngineRegistry.register("effects") { folders, gpu in
            // The parent's own start, awaited: it proves it can write where the folders point.
            let engine = try await EffectsEngine.start(folders: folders, gpu: gpu.parentChoice)
            return ParentEngineDoor(
                request: engine.requestJSON, mcp: engine.mcp, frame: engine.frameJSON(params:format:),
                job: engine.jobJSON, recovery: engine.recovery, shutDown: engine.shutDown,
                previewInto: engine.previewShownJSON(params:into:turn:), endPreview: engine.endPreview(turn:),
                listenForTasks: engine.listenForTasks, jobHeld: engine.jobJSONHeld, background: engine.background,
                requestWithTurn: engine.requestJSONWithTurn
            ).asPreviewingBridgeEngine()
        }
    }
}
