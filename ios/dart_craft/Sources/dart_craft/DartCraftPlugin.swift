import Flutter

/// The plugin Flutter registers with every Flutter engine of the app: it answers the bridge's calls with a
/// `CraftBridgeHost` of its own, and ends the engines that host started when the Flutter engine goes. The stream of
/// job events is registered once, here, with the one sender that host's jobs report through.
public final class DartCraftPlugin: NSObject, FlutterPlugin {
  private let events: JobEventSender
  private let host: CraftBridgeHost
  private var jobEvents: JobEventsEventChannel?

  override init() {
    let events = JobEventSender()
    self.events = events
    host = CraftBridgeHost(events: events)
  }

  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = DartCraftPlugin()
    CraftBridgeApiSetup.setUp(binaryMessenger: registrar.messenger(), api: plugin.host)
    plugin.jobEvents = JobEventsStreamHandler.register(with: registrar.messenger(), streamHandler: plugin.events)
    registrar.publish(plugin)
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    CraftBridgeApiSetup.setUp(binaryMessenger: registrar.messenger(), api: nil)
    jobEvents?.setStreamHandler(nil)
    host.detach()
  }
}
