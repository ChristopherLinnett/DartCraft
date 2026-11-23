package io.github.christopherlinnett.dartcraft.dart_craft_example

import android.content.Context
import android.content.ContextWrapper
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.dartcraft.CLibraryMemory
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.FrameMemory
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.JobEventSender
import io.github.christopherlinnett.dartcraft.PreviewHost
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

    /** A call that never answers fails its test by name, where it would otherwise hold the whole run. */
    @get:Rule val limit: Timeout = Timeout.seconds(TEST_LIMIT_SECONDS)

    @Before fun register() = StandInEngine.register()

    protected fun host(
        events: JobEventSender = JobEventSender(),
        memory: FrameMemory = CLibraryMemory,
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
