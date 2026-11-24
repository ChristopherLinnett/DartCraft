package io.github.christopherlinnett.dartcraft.dart_craft_example

import android.content.Context
import android.content.ContextWrapper
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.FrameMemory
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.JobEventSender
import io.github.christopherlinnett.dartcraft.PreviewHost
import io.github.christopherlinnett.dartcraft.ReplyMessage
import io.github.christopherlinnett.dartcraft.StartMessage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Rule
import org.junit.rules.Timeout

/**
 * What every test of the bridge's native side starts from: a host with the stand-in engine, called as Pigeon calls
 * it. Pigeon's handler runs on `Dispatchers.Unconfined`, which is what lets the code after an engine call run on
 * the engine's own thread unless the body hops off it first.
 */
abstract class HostTesting {
    protected val context: Context = ContextWrapper(null)
    protected val folders = Folders("/c", null, "/c/config", "/c/cache", "/c/models", "/c/staged", null, emptyList())
    protected val options = StartMessage(folders = null, gpu = GpuChoiceMessage.PREFERRED)

    /** The native memory the hosts of this test copy a large reply or a frame into, unless a test gives another. */
    protected val hostMemory = CountingMemory()

    /** A call that never answers fails its test by name, where it would otherwise hold the whole run. */
    @get:Rule val limit: Timeout = Timeout.seconds(TEST_LIMIT_SECONDS)

    @Before fun register() = StandInEngine.register()

    protected fun host(
        events: JobEventSender = JobEventSender(),
        memory: FrameMemory = hostMemory,
        previews: PreviewHost = PreviewHost(),
        encode: (String) -> ByteArray = { it.toByteArray(Charsets.UTF_8) },
    ) = CraftBridgeHost(
        context,
        defaultFolders = { folders },
        encodeReply = encode,
        events = events,
        memory = memory,
        previews = previews,
    )

    protected fun <T> pigeon(body: suspend () -> T): T = runBlocking(Dispatchers.Unconfined) { body() }

    /** The bytes of this reply, from the message or from the block it names in [from], whichever it crossed as. */
    protected fun ReplyMessage.bytes(from: CountingMemory = hostMemory): ByteArray =
        bytes ?: from.blocks.getValue(address).copyOf(byteLength.toInt())

    /** This reply as the text an app reads. */
    protected fun ReplyMessage.text(from: CountingMemory = hostMemory) = String(bytes(from), Charsets.UTF_8)

    protected fun json(text: String) = text.toByteArray(Charsets.UTF_8)

    protected fun failure(body: suspend () -> Unit): FlutterError {
        try {
            pigeon(body)
        } catch (error: FlutterError) {
            return error
        }
        fail("the call did not fail")
        throw AssertionError()
    }

    private companion object {
        const val TEST_LIMIT_SECONDS = 60L
    }
}
