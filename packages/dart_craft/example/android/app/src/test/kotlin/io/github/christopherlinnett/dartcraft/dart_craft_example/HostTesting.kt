package io.github.christopherlinnett.dartcraft.dart_craft_example

import android.content.Context
import android.content.ContextWrapper
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import io.github.christopherlinnett.craftbridge.ffi.core.RecoveryNote
import io.github.christopherlinnett.dartcraft.BlockDelivery
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.FrameMemory
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.JobEventSender
import io.github.christopherlinnett.dartcraft.PreviewHost
import io.github.christopherlinnett.dartcraft.ReplyMessage
import io.github.christopherlinnett.dartcraft.StartMessage
import io.github.christopherlinnett.dartcraft.TaskEventSender
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Rule
import org.junit.rules.Timeout

/** Runs a job as Dart starts one that no task of the system holds. */
suspend fun CraftBridgeHost.runJob(
    session: Long,
    handle: Long,
    job: Long,
    method: String,
    params: ByteArray,
): ReplyMessage = runJob(session, handle, job, method, params, false)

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

    /** What every host of this test answers its blocks through, with the session [SESSION] begun. */
    protected val delivery = BlockDelivery(NoFunctions).also { check(it.begin().session == SESSION) }

    /** A call that never answers fails its test by name, where it would otherwise hold the whole run. */
    @get:Rule val limit: Timeout = Timeout.seconds(TEST_LIMIT_SECONDS)

    @Before fun register() {
        StandInEngine.register()
        WatchedEngine.register()
    }

    protected fun host(
        events: JobEventSender = JobEventSender(),
        tasks: TaskEventSender = TaskEventSender(),
        memory: FrameMemory = hostMemory,
        previews: PreviewHost = PreviewHost(),
        defaultFolders: (Context) -> Folders = { folders },
        encode: (String) -> ByteArray = { it.toByteArray(Charsets.UTF_8) },
    ) = CraftBridgeHost(
        context,
        defaultFolders = defaultFolders,
        encodeReply = encode,
        events = events,
        tasks = tasks,
        memory = memory,
        previews = previews,
        delivery = delivery,
    )

    protected fun <T> pigeon(body: suspend () -> T): T = runBlocking(Dispatchers.Unconfined) { body() }

    /**
     * Starts [call] of a host as Pigeon does, which goes on: its answer comes when the call ends. The call has run up
     * to its first wait when this returns.
     *
     * The bridge takes a call up after its hop onto the IO dispatcher, so a call started from any other dispatcher
     * begins whenever a worker gets to it, which a test cannot see. Started on that dispatcher the call takes no hop.
     */
    protected fun <T> onTheHostsDispatcher(call: suspend () -> T): Deferred<T> {
        @Suppress("OPT_IN_USAGE")
        return GlobalScope.async(Dispatchers.IO, CoroutineStart.UNDISPATCHED) { call() }
    }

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

    /** [text] with its last character replaced by [tag]: the same size where that character is one byte. */
    protected fun marked(
        text: String,
        tag: Char,
    ) = text.dropLast(1) + tag

    /**
     * Registers under [noun] an engine whose report holds [text] in each of its five lists, each list's own marked, so
     * a list that crossed under another's name shows.
     */
    protected fun registerReport(
        noun: String,
        text: String,
    ) {
        EngineRegistry.register(noun) { _, _, _ ->
            object : BridgeEngine by FirstFourOnly() {
                override fun recovery() =
                    Recovery(
                        removed = listOf(text),
                        untouched = listOf(marked(text, 'u')),
                        refused = listOf(RecoveryNote(path = text, reason = "why")),
                        failed = listOf(RecoveryNote(path = marked(text, 'f'), reason = "why")),
                        journal = listOf(marked(text, 'j')),
                    )
            }
        }
    }

    private companion object {
        const val TEST_LIMIT_SECONDS = 60L
    }
}
