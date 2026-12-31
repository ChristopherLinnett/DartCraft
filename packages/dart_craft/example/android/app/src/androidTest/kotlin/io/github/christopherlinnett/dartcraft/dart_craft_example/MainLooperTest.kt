package io.github.christopherlinnett.dartcraft.dart_craft_example

import android.os.Looper
import androidx.test.platform.app.InstrumentationRegistry
import io.flutter.plugin.common.EventChannel
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.JobEventMessage
import io.github.christopherlinnett.dartcraft.JobEventSender
import io.github.christopherlinnett.dartcraft.PigeonEventSink
import io.github.christopherlinnett.dartcraft.StartMessage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * The sender as the plugin makes it, on a device: whatever it sends, it sends on the app's main looper. Flutter
 * refuses a message for Dart from any other thread, and no test on a JVM has a main looper to hold that against.
 */
class MainLooperTest {
    /** A sink that says, for each event it is sent, whether the send came on the main looper. */
    private class Sink(
        expected: Int,
    ) {
        val onMainLooper = CopyOnWriteArrayList<Boolean>()
        val events = CopyOnWriteArrayList<JobEventMessage>()
        val all = CountDownLatch(expected)

        val sink =
            PigeonEventSink<JobEventMessage>(
                object : EventChannel.EventSink {
                    override fun success(event: Any?) {
                        onMainLooper.add(Looper.myLooper() == Looper.getMainLooper())
                        events.add(event as JobEventMessage)
                        all.countDown()
                    }

                    override fun error(
                        code: String?,
                        message: String?,
                        details: Any?,
                    ) = throw AssertionError("the sender reported an error: $code")

                    override fun endOfStream() = throw AssertionError("the sender ended the stream")
                },
            )
    }

    @Test fun anEventPostedFromAnotherThreadIsSentOnTheMainLooper() {
        val heard = Sink(3)
        val sender = JobEventSender()
        sender.onListen(null, heard.sink)
        assertNotEquals(Looper.getMainLooper(), Looper.myLooper())
        (1L..3L).forEach(sender::follow)
        val engine = Thread({ (1L..3L).forEach { sender.post(JobEventMessage(it, 1, 1, null)) } }, "engine-stand-in")
        engine.start()
        engine.join()
        assertTrue("the events did not arrive", heard.all.await(10, TimeUnit.SECONDS))
        assertEquals(listOf(true, true, true), heard.onMainLooper)
    }

    @Test fun aJobsProgressReachesTheSinkOnTheMainLooper() {
        val heard = Sink(3)
        val sender = JobEventSender()
        sender.onListen(null, heard.sink)
        StandInEngine.register()
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val host = CraftBridgeHost(context, defaultFolders = Folders::appDefault, events = sender)
        val reply =
            runBlocking(Dispatchers.Unconfined) {
                val handle = host.startEngine(STAND_IN_NOUN, StartMessage(folders = null, gpu = GpuChoiceMessage.PREFERRED))
                val job = host.reserveJob()
                // The job holds a moment after its last report, so that report is sent before the job ends.
                val params = """{"beats":3,"ms":30,"hold":300}""".toByteArray()
                host.runJob(host.beginSession().session, handle, job, "count", params, false).also { host.shutDown(handle) }
            }
        assertEquals("""{"counted":3}""", String(reply.bytes!!))
        assertTrue("the events did not arrive", heard.all.await(10, TimeUnit.SECONDS))
        assertEquals(listOf(1L, 2L, 3L), heard.events.map { it.done })
        assertEquals(listOf(true, true, true), heard.onMainLooper)
    }
}
