import Flutter

/// The plugin Flutter registers with every Flutter engine of the app: it answers the bridge's calls with a
/// `CraftBridgeHost` of its own, and ends the engines that host started when the Flutter engine goes.
public final class DartCraftPlugin: NSObject, FlutterPlugin {
  private let host = CraftBridgeHost()

  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = DartCraftPlugin()
    CraftBridgeApiSetup.setUp(binaryMessenger: registrar.messenger(), api: plugin.host)
    registrar.publish(plugin)
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    CraftBridgeApiSetup.setUp(binaryMessenger: registrar.messenger(), api: nil)
    host.detach()
  }
}
