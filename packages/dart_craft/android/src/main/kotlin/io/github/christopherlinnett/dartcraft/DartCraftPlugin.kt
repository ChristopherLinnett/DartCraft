package io.github.christopherlinnett.dartcraft

import io.flutter.embedding.engine.plugins.FlutterPlugin

/**
 * The plugin Flutter attaches to every Flutter engine of the app: it answers the bridge's calls with a
 * [CraftBridgeHost] of its own, and ends the previews that host made and the engines it started when the Flutter
 * engine detaches. The streams of job events, of task words and of preview events are registered once, here, each
 * with the one sender that host's jobs, engines or previews report through.
 */
class DartCraftPlugin : FlutterPlugin {
    private var host: CraftBridgeHost? = null
    private var jobEvents: JobEventsEventChannel? = null
    private var taskEvents: TaskEventsEventChannel? = null
    private var previewEvents: PreviewEventsEventChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val jobSender = JobEventSender()
        val taskSender = TaskEventSender()
        val previewSender = PreviewEventSender()
        val attached =
            CraftBridgeHost(
                binding.applicationContext,
                events = jobSender,
                tasks = taskSender,
                previews = PreviewHost(ProducerSurfaces(binding.textureRegistry), previewSender, gpu = ParentGpuFeeds()),
            )
        host = attached
        CraftBridgeApi.setUp(binding.binaryMessenger, attached)
        jobEvents = JobEventsStreamHandler.register(binding.binaryMessenger, jobSender)
        taskEvents = TaskEventsStreamHandler.register(binding.binaryMessenger, taskSender)
        previewEvents = PreviewEventsStreamHandler.register(binding.binaryMessenger, previewSender)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        CraftBridgeApi.setUp(binding.binaryMessenger, null)
        jobEvents?.setStreamHandler(null)
        jobEvents = null
        taskEvents?.setStreamHandler(null)
        taskEvents = null
        previewEvents?.setStreamHandler(null)
        previewEvents = null
        host?.detach()
        host = null
    }
}
