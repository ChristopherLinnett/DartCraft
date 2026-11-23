import Flutter

/// The plugin Flutter registers with every Flutter engine of the app: it answers the bridge's calls with a
/// `CraftBridgeHost` of its own, and ends the previews that host made and the engines it started when the Flutter
/// engine goes. The streams of job events and of preview events are registered once, here, each with the one sender
/// that host's jobs or previews report through.
public final class DartCraftPlugin: NSObject, FlutterPlugin {
    private let jobSender: JobEventSender
    private let previewSender: PreviewEventSender
    private let previews: PreviewHost
    private let host: CraftBridgeHost
    private var jobEvents: JobEventsEventChannel?
    private var previewEvents: PreviewEventsEventChannel?

    init(textures: any FlutterTextureRegistry) {
        let jobSender = JobEventSender()
        let previewSender = PreviewEventSender()
        self.jobSender = jobSender
        self.previewSender = previewSender
        previews = PreviewHost(textures: RegistryTextures(textures), events: previewSender)
        host = CraftBridgeHost(events: jobSender, previews: previews)
    }

    /// Flutter's entry to a plugin, once for each Flutter engine: from here on the bridge's calls on that engine's
    /// messenger are answered.
    public static func register(with registrar: FlutterPluginRegistrar) {
        let plugin = DartCraftPlugin(textures: registrar.textures())
        CraftBridgeApiSetup.setUp(binaryMessenger: registrar.messenger(), api: plugin.host)
        plugin.jobEvents = JobEventsStreamHandler.register(with: registrar.messenger(), streamHandler: plugin.jobSender)
        plugin.previewEvents = PreviewEventsStreamHandler.register(
            with: registrar.messenger(), streamHandler: plugin.previewSender)
        plugin.previews.followApp()
        registrar.publish(plugin)
    }

    /// Flutter's word that the Flutter engine is going: its calls are answered no more, and the engines started for
    /// it are ended.
    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        CraftBridgeApiSetup.setUp(binaryMessenger: registrar.messenger(), api: nil)
        jobEvents?.setStreamHandler(nil)
        previewEvents?.setStreamHandler(nil)
        host.detach()
    }
}
