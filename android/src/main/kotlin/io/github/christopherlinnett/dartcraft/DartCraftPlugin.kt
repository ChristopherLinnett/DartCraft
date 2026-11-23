package io.github.christopherlinnett.dartcraft

import io.flutter.embedding.engine.plugins.FlutterPlugin

/**
 * The plugin Flutter attaches to every Flutter engine of the app: it answers the bridge's calls with a
 * [CraftBridgeHost] of its own, and ends the engines that host started when the Flutter engine detaches. The
 * stream of job events is registered once, here, with the one sender that host's jobs report through.
 */
class DartCraftPlugin : FlutterPlugin {
    private var host: CraftBridgeHost? = null
    private var jobEvents: JobEventsEventChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val sender = JobEventSender()
        val attached = CraftBridgeHost(binding.applicationContext, events = sender)
        host = attached
        CraftBridgeApi.setUp(binding.binaryMessenger, attached)
        jobEvents = JobEventsStreamHandler.register(binding.binaryMessenger, sender)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        CraftBridgeApi.setUp(binding.binaryMessenger, null)
        jobEvents?.setStreamHandler(null)
        jobEvents = null
        host?.detach()
        host = null
    }
}
