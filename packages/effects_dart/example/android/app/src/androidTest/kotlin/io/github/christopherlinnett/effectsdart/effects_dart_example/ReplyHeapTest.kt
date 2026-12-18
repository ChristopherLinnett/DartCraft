package io.github.christopherlinnett.effectsdart.effects_dart_example

import android.os.Debug
import android.util.Log
import androidx.test.platform.app.InstrumentationRegistry
import com.sun.jna.Pointer
import io.github.christopherlinnett.craftbridge.core.jsonValue
import io.github.christopherlinnett.craftbridge.effects.EffectsEngine
import io.github.christopherlinnett.craftbridge.effects.comp
import io.github.christopherlinnett.craftbridge.effects.layer
import io.github.christopherlinnett.dartcraft.BlockDelivery
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.MAX_REPLY_BYTES
import io.github.christopherlinnett.dartcraft.NATIVE_REPLY_BYTES
import io.github.christopherlinnett.dartcraft.StartMessage
import io.github.christopherlinnett.dartcraft.asBridgeEngine
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A request's reply crossing the bridge from EffectCraft's own engine, on a device, with what the crossing allocates
 * on the Java heap counted. ART counts every byte it allocates, kept or collected (`art.gc.bytes-allocated`), so a copy
 * that lives a moment counts as much as one that stays, where a reading of the heap in use can miss it between two
 * looks. The parent's own text door is counted for the same reply beside it: it makes a `String` of the reply, so its
 * count must show the reply whole, or a count that saw nothing would pass the crossing. The engine's reply is native
 * memory the bridge closes once it has read it, so the native heap holds no more of it once the block it was copied
 * into has been given back too.
 *
 * It needs a device, so no stage of the gate runs it (the root `AGENTS.md`, "The native side"); it writes its counts
 * to the device's log under [TAG].
 */
class ReplyHeapTest {
    @Test fun aReplyAtTheLimitCrossesWithNoWholeCopyInTheJavaHeap() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        EngineRegistry.register(NOUN) { app, folders, gpu ->
            EffectsEngine.start(app, folders, gpu).also { started = it }.core.asBridgeEngine()
        }
        val host = CraftBridgeHost(context)
        runBlocking {
            val session = host.beginSession().session
            val handle = host.startEngine(NOUN, StartMessage(folders = null, gpu = GpuChoiceMessage.CPU_ONLY))
            try {
                val engine = checkNotNull(started) { "the starter kept no engine" }
                engine.comp.new(name = COMP.jsonValue, width = SIDE.jsonValue, height = SIDE.jsonValue, duration = 1.0)
                engine.layer.newText(text = "a".repeat(TEXT_BYTES).jsonValue)
                val nativeBefore = Debug.getNativeHeapAllocatedSize()
                val (crossed, crossing) =
                    allocatedDuring { host.request(session, handle, METHOD, PARAMS.toByteArray(Charsets.UTF_8)) }
                val crossedBytes = Pointer(crossed.address).getByteArray(0, crossed.byteLength.toInt())
                // The session's end gives back the block the answer was offered in, as an isolate's end does, so what
                // the native heap still holds beyond that is the engine's reply, which the bridge closes once read.
                BlockDelivery.process.end(session)
                val nativeLeft = Debug.getNativeHeapAllocatedSize() - nativeBefore
                val (text, textDoor) = allocatedDuring { engine.core.request(METHOD, PARAMS) }
                val expected = text.toByteArray(Charsets.UTF_8)
                Log.i(TAG, "a ${expected.size}-byte reply: the crossing allocated $crossing bytes, the text $textDoor")
                Log.i(TAG, "the native heap held $nativeLeft bytes more once the reply crossed and its block was freed")
                assertTrue("a ${expected.size}-byte reply crosses as bytes", expected.size > NATIVE_REPLY_BYTES)
                assertTrue("the reply crossed as bytes and not as native memory", crossed.address != 0L)
                assertArrayEquals(expected, crossedBytes)
                assertTrue("the engine's reply was not given back: $nativeLeft bytes", nativeLeft < expected.size / 2)
                assertTrue(
                    "the text door allocated $textDoor bytes for a ${expected.size}-byte reply: the count sees no copy",
                    textDoor >= expected.size,
                )
                assertTrue(
                    "the crossing allocated $crossing bytes of the Java heap for a ${expected.size}-byte reply",
                    crossing < expected.size / WHOLE_COPY_SHARE,
                )
            } finally {
                // Once more, for a check that failed before the end above: a second end finds nothing to give back.
                BlockDelivery.process.end(session)
                host.shutDown(handle)
            }
        }
    }
}

/** The bytes ART has allocated on the Java heap since the process started, whatever the collector has freed since. */
private fun allocatedEver(): Long = Debug.getRuntimeStat("art.gc.bytes-allocated").toLong()

/** What [body] answers, with the bytes of the Java heap allocated while it ran. */
private inline fun <T> allocatedDuring(body: () -> T): Pair<T, Long> {
    val before = allocatedEver()
    val answer = body()
    return answer to allocatedEver() - before
}

/** The engine the test's starter started last, which the test builds the reply's document through. */
@Volatile private var started: EffectsEngine? = null

/** The noun this test registers its starter under: the plugin's own is the plugin's, and is not asked here. */
private const val NOUN = "effects-reply-heap"

/** The log tag the counts are written under. */
private const val TAG = "ReplyHeapTest"

/** The composition whose one text layer's text is the reply's bulk, which `props` answers in its property rows. */
private const val COMP = "reply"
private const val SIDE = 64.0
private const val METHOD = "props"
private const val PARAMS = """{"comp":"$COMP","layer":"#1"}"""

/** The text's length: the limit, less the room the property rows around it take, so the reply is near the limit. */
private const val TEXT_BYTES = MAX_REPLY_BYTES - 64 * 1024

/** A crossing that allocated a quarter of the reply's bytes has made no whole copy of it, nor half of one twice. */
private const val WHOLE_COPY_SHARE = 4
