package io.github.christopherlinnett.dartcraft

import io.flutter.embedding.engine.plugins.FlutterPlugin

/**
 * The plugin Flutter attaches to every Flutter engine of the app: it answers the bridge's calls with a
 * [CraftBridgeHost] of its own, and ends the engines that host started when the Flutter engine detaches.
 */
class DartCraftPlugin : FlutterPlugin {
    private var host: CraftBridgeHost? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val attached = CraftBridgeHost(binding.applicationContext)
        host = attached
        CraftBridgeApi.setUp(binding.binaryMessenger, attached)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        CraftBridgeApi.setUp(binding.binaryMessenger, null)
        host?.detach()
        host = null
    }
}
