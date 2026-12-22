import Flutter

/// The plugin Flutter registers with every Flutter engine of the app: it answers the bridge's calls with a
/// `CraftBridgeHost` of its own, and ends the previews that host made and the engines it started when the Flutter
/// engine goes. The streams of job events, of task words and of preview events are registered once, here, each with the
/// one sender that host's jobs, engines or previews report through.
public final class DartCraftPlugin: NSObject, FlutterPlugin {
    private let jobSender: JobEventSender
    private let taskSender: TaskEventSender
    /// What every preview of the host reports through, to Dart's one stream of preview events. Internal, not
    /// private, so the GPU acceptance case the plugin example holds natively can attach its own sink and hear what
    /// the previews report, as Dart hears it.
    let previewSender: PreviewEventSender
    private let previews: PreviewHost
    /// What answers the bridge's calls, as Pigeon hands them over. Internal, not private, for that same case: it
    /// drives the plugin's own host, as Pigeon drives it.
    let host: CraftBridgeHost

    /// The channel whose handler lives exactly as long as the Flutter engine's context. Nothing is ever sent on it.
    private static let contextChannel = "dart_craft/flutter_engine_context"

    init(textures: any FlutterTextureRegistry) {
        let jobSender = JobEventSender()
        let taskSender = TaskEventSender()
        let previewSender = PreviewEventSender()
        self.jobSender = jobSender
        self.taskSender = taskSender
        self.previewSender = previewSender
        previews = PreviewHost(textures: RegistryTextures(textures), events: previewSender)
        host = CraftBridgeHost(events: jobSender, tasks: taskSender, previews: previews)
    }

    /// Flutter's entry to a plugin, once for each Flutter engine: from here on the bridge's calls on that engine's
    /// messenger are answered.
    public static func register(with registrar: FlutterPluginRegistrar) {
        let messenger = registrar.messenger()
        let plugin = DartCraftPlugin(textures: registrar.textures())
        CraftBridgeApiSetup.setUp(binaryMessenger: messenger, api: plugin.host)
        JobEventsStreamHandler.register(with: messenger, streamHandler: plugin.jobSender)
        TaskEventsStreamHandler.register(with: messenger, streamHandler: plugin.taskSender)
        PreviewEventsStreamHandler.register(with: messenger, streamHandler: plugin.previewSender)
        plugin.watchContext(on: messenger)
        plugin.previews.followApp()
        registrar.publish(plugin)
    }

    /// Hears the Flutter engine's context go, which Flutter tells a plugin of only when the object is deallocated. An
    /// app's `destroyContext`, or the view controller of a Flutter engine that may not run headless going, ends the
    /// context while the object lives on, and from then on a message sent to it brings the app down. Flutter has no
    /// signal for this, and its header promises only that `destroyContext` releases the object's resources. The table
    /// of channel handlers is one of them, so a handler on a channel nobody calls holds what says so: the senders stop
    /// before `destroyContext` returns, so before a send queued on the main thread can run, and the engines end once
    /// Flutter's teardown has returned. That release is the embedder's behaviour rather than its contract, so
    /// `flutterLetsGoOfAChannelHandlerBeforeDestroyContextReturns` fails by name on a Flutter that changes it.
    private func watchContext(on messenger: any FlutterBinaryMessenger) {
        let (jobSender, taskSender, previewSender, host) = (
            self.jobSender, self.taskSender, self.previewSender, self.host
        )
        let watch = ContextWatch {
            jobSender.onCancel(withArguments: nil)
            taskSender.onCancel(withArguments: nil)
            previewSender.onCancel(withArguments: nil)
            mainQueue(0) { host.detach() }
        }
        messenger.setMessageHandlerOnChannel(Self.contextChannel) { [watch] _, reply in
            _ = watch
            reply(nil)
        }
    }

    /// Flutter's word that the Flutter engine is going, which it says while that engine is deallocated. Its handlers
    /// are not taken down: by then the registrar answers no messenger, whatever its type promises, so it is not
    /// asked, and the one it gave at `register` answers nothing either (a call on it only logs), so no
    /// call could reach a handler. What is left to do is end the engines started for the Flutter engine.
    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        host.detach()
    }
}

/// Says that it was let go of, which is how the plugin hears the channel handler holding it go.
private final class ContextWatch: Sendable {
    private let released: @Sendable () -> Void

    init(released: @escaping @Sendable () -> Void) {
        self.released = released
    }

    deinit { released() }
}
