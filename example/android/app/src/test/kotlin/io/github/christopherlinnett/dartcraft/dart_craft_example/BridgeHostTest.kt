package io.github.christopherlinnett.dartcraft.dart_craft_example

import android.content.Context
import android.content.ContextWrapper
import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.dartcraft.CraftBridgeApi
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.GpuChoiceMessage
import io.github.christopherlinnett.dartcraft.StartMessage
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.system.measureTimeMillis

/**
 * The bridge's native side with the stand-in engine, called as Pigeon calls it: its handler runs on
 * `Dispatchers.Unconfined`, which is what lets the code after an engine call run on the engine's own thread unless
 * the body hops off it first.
 */
class BridgeHostTest {
    private val context: Context = ContextWrapper(null)
    private val folders = Folders("/c", null, "/c/config", "/c/cache", "/c/models", "/c/staged", null, emptyList())
    private val options = StartMessage(folders = null, gpu = GpuChoiceMessage.PREFERRED)

    @Before fun register() = StandInEngine.register()

    private fun host(encode: (String) -> ByteArray = { it.toByteArray(Charsets.UTF_8) }) =
        CraftBridgeHost(context, defaultFolders = { folders }, encodeReply = encode)

    private fun <T> pigeon(body: suspend () -> T): T = runBlocking(Dispatchers.Unconfined) { body() }

    private fun json(text: String) = text.toByteArray(Charsets.UTF_8)

    private fun failure(body: suspend () -> Unit): FlutterError {
        try {
            pigeon(body)
        } catch (error: FlutterError) {
            return error
        }
        fail("the call did not fail")
        throw AssertionError()
    }

    // ---- what crosses

    @Test fun `any method crosses as UTF-8 JSON both ways`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val reply = pigeon { host.request(handle, "echo", json("""{"é":[1,"ü"]}""")) }
        assertEquals("""{"é":[1,"ü"]}""", String(reply, Charsets.UTF_8))
    }

    @Test fun `an mcp line crosses as UTF-8 and a line with no answer is null`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        assertEquals("re:é", String(pigeon { host.mcp(handle, json("é")) }!!, Charsets.UTF_8))
        assertNull(pigeon { host.mcp(handle, json("")) })
    }

    @Test fun `recovery carries every part of the report`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val report = pigeon { host.recovery(handle) }
        assertEquals(listOf("removed"), report.removed)
        assertEquals(listOf("untouched"), report.untouched)
        assertEquals("refused", report.refused.single().path)
        assertEquals("a link", report.refused.single().reason)
        assertEquals("failed", report.failed.single().path)
        assertEquals("busy", report.failed.single().reason)
        assertEquals(listOf("journal"), report.journal)
    }

    // ---- every failure crosses as a report Dart reads

    @Test fun `each kind the parent refuses with crosses as its kind word, its words and its parts`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        for (kind in listOf("invalidParams", "notFound", "unsupported", "io", "gpu", "internal")) {
            val error = failure { host.request(handle, "fail", json("""{"kind":"$kind","detail":"the detail"}""")) }
            assertEquals(kind, error.code)
            assertEquals("$kind: the detail", error.message)
            assertEquals(mapOf("detail" to "the detail"), error.details)
        }
        val cancelled = failure { host.request(handle, "fail", json("""{"kind":"cancelled"}""")) }
        assertEquals("cancelled", cancelled.code)
        assertEquals("cancelled: the detail", cancelled.message)
        assertEquals(emptyMap<String, Any>(), cancelled.details)
    }

    @Test fun `a failed command carries its command and its step`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val withStep = failure { host.request(handle, "fail", json("""{"kind":"commandFailed","command":"c.d","step":3}""")) }
        assertEquals("commandFailed", withStep.code)
        assertEquals(mapOf("detail" to "the detail", "command" to "c.d", "step" to 3L), withStep.details)
        val noStep = failure { host.request(handle, "fail", json("""{"kind":"commandFailed","command":"c.d"}""")) }
        assertEquals(mapOf("detail" to "the detail", "command" to "c.d"), noStep.details)
    }

    @Test fun `a failure that is no refusal of the parent is the internal kind in its own words`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error = failure { host.request(handle, "fail", json("""{"kind":"nothing-like-it"}""")) }
        assertEquals("internal", error.code)
        assertTrue(error.message!!.startsWith("the native side failed: "))
        assertEquals(mapOf("detail" to error.message), error.details)
    }

    // ---- engines

    @Test fun `an unknown noun is refused and named`() {
        val error = failure { host().startEngine("nothing", options) }
        assertEquals("unknown-noun", error.code)
        assertEquals("no Craft plugin registered an engine under \"nothing\"", error.message)
    }

    @Test fun `a second start of one noun is a second engine under its own handle`() {
        val host = host()
        val first = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val second = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        assertNotEquals(first, second)
        assertEquals(listOf(first, second), pigeon { host.runningEngines() }.map { it.handle })
    }

    @Test fun `registering a noun again keeps the starter it had`() {
        var firstStarted = 0
        EngineRegistry.register("twice") { _, _, _ ->
            firstStarted++
            StandInEngine()
        }
        EngineRegistry.register("twice") { _, _, _ -> error("the second registration replaced the first") }
        pigeon { host().startEngine("twice", options) }
        assertEquals(1, firstStarted)
    }

    @Test fun `a call on a handle that is not running is not-started`() {
        val host = host()
        val error = failure { host.request(404, "echo", json("{}")) }
        assertEquals("not-started", error.code)
        assertEquals("no engine is running under handle 404", error.message)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.shutDown(handle) }
        assertEquals("not-started", failure { host.request(handle, "echo", json("{}")) }.code)
        assertEquals("not-started", failure { host.shutDown(handle) }.code)
    }

    @Test fun `a host asked again after a restart of Dart finds its engines under the same handles`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // A hot restart replaces Dart's objects, not the host: the next Dart asks what is running.
        val found = pigeon { host.runningEngines() }.single()
        assertEquals(handle, found.handle)
        assertEquals(STAND_IN_NOUN, found.noun)
        assertEquals("{}", String(pigeon { host.request(found.handle, "echo", json("{}")) }, Charsets.UTF_8))
    }

    @Test fun `two Flutter engines in one process each end only their own engines when they detach`() {
        val first = host()
        val second = host()
        val ofFirst = pigeon { first.startEngine(STAND_IN_NOUN, options) }
        val ofSecond = pigeon { second.startEngine(STAND_IN_NOUN, options) }
        assertNotEquals(ofFirst, ofSecond)
        runBlocking { first.detach().join() }
        assertEquals("not-started", failure { first.request(ofFirst, "echo", json("{}")) }.code)
        assertEquals("{}", String(pigeon { second.request(ofSecond, "echo", json("{}")) }, Charsets.UTF_8))
        // The registry is the process's: the detach took no starter, so the first Flutter engine's successor starts.
        assertNotNull(pigeon { host().startEngine(STAND_IN_NOUN, options) })
    }

    @Test fun `a detach ends the engines the host started`() {
        var ended: StandInEngine? = null
        EngineRegistry.register("watched") { _, _, _ -> StandInEngine().also { ended = it } }
        val host = host()
        pigeon { host.startEngine("watched", options) }
        assertFalse(ended!!.isShutDown)
        runBlocking { host.detach().join() }
        assertTrue(ended.isShutDown)
        assertEquals(emptyList<Long>(), pigeon { host.runningEngines() }.map { it.handle })
    }

    @Test fun `a start after the detach is refused and its engine ended`() {
        var started: StandInEngine? = null
        EngineRegistry.register("late") { _, _, _ -> StandInEngine().also { started = it } }
        val host = host()
        runBlocking { host.detach().join() }
        val error = failure { host.startEngine("late", options) }
        assertEquals("not-started", error.code)
        assertTrue(started!!.isShutDown)
    }

    // ---- threads

    @Test fun `every body runs off the thread that called it, and answers from an IO worker`() {
        val startedOn = CopyOnWriteArrayList<String>()
        var made: StandInEngine? = null
        EngineRegistry.register("threads") { _, _, _ ->
            startedOn.add(Thread.currentThread().name)
            StandInEngine().also { made = it }
        }
        val host = host()
        // Each method, called as Pigeon calls it, and the thread its answer came back on: under Pigeon's
        // unconfined dispatcher that is the thread the body ended on, which sends the reply.
        val answeredOn = LinkedHashMap<String, String>()

        fun <T> watched(
            method: String,
            call: suspend () -> T,
        ): T =
            pigeon {
                val answer = call()
                answeredOn[method] = Thread.currentThread().name
                answer
            }
        val handle = watched("startEngine") { host.startEngine("threads", options) }
        watched("runningEngines") { host.runningEngines() }
        watched("request") { host.request(handle, "echo", json("{}")) }
        watched("mcp") { host.mcp(handle, json("line")) }
        watched("recovery") { host.recovery(handle) }
        watched("shutDown") { host.shutDown(handle) }
        // A method the bridge gains is held to the rule here before this test can pass again.
        assertEquals(
            CraftBridgeApi::class.java.declaredMethods.filterNot { it.isSynthetic }.map { it.name }.toSet(),
            answeredOn.keys,
        )
        // The start, then the engine's four calls: where each was entered is where its body ran.
        assertEquals(1, startedOn.size)
        assertEquals(4, made!!.enteredOn.size)
        // The three calls that can suspend say what dispatched them, and it is the IO dispatcher itself: a thread's
        // name does not tell it from the default dispatcher, whose threads are the same ones.
        assertEquals(listOf<Any?>(Dispatchers.IO, Dispatchers.IO, Dispatchers.IO), made.dispatchedBy.toList())
        // An IO worker is neither the caller's thread nor the engine's, and how its name begins is the one thing
        // that tells it: a thread running a coroutine carries the coroutine's number after its own name in a test
        // run, so no name read here equals the caller's or the engine's, whichever of them it is.
        for ((what, thread) in answeredOn.entries.map { "the answer of ${it.key}" to it.value } +
            startedOn.map { "the start" to it } + made.enteredOn.map { "a call of the engine" to it }) {
            assertTrue("$what was on $thread, which is no IO worker", thread.startsWith(ioWorkerName))
        }
    }

    @Test fun `a reply is encoded on neither the engine's thread nor the caller's`() {
        val encodedOn = CopyOnWriteArrayList<String>()
        val host =
            host {
                encodedOn.add(Thread.currentThread().name)
                it.toByteArray(Charsets.UTF_8)
            }
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.request(handle, "echo", json("{}")) }
        pigeon { host.mcp(handle, json("line")) }
        assertEquals(2, encodedOn.size)
        // Held by how an IO worker's name begins, as in the test above: the engine's thread and the caller's are
        // none.
        for (name in encodedOn) {
            assertTrue("a reply was encoded on $name, which is no IO worker", name.startsWith(ioWorkerName))
        }
    }

    @Test fun `a 1 KB call answers at once while a 10 MB reply is being encoded`() {
        // The bytes of a 10 MB reply take the acceptance phone about ten milliseconds and this machine's JVM fewer,
        // so a call that waits behind them still answers within the 50 ms allowed here. The encoding is slowed
        // until the wait cannot be missed on any machine, as a larger or a costlier reply would make it.
        val host =
            host {
                if (it.length > 1_000_000) Thread.sleep(300)
                it.toByteArray(Charsets.UTF_8)
            }
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // The 10 MB string is built on the engine's thread once, so what follows costs the engine nothing.
        pigeon { host.request(handle, "big", json("""{"bytes":10000000}""")) }
        val small = json("""{"s":"${"y".repeat(1000)}"}""")
        var answeredIn = Long.MAX_VALUE
        repeat(5) {
            runBlocking(Dispatchers.Unconfined) {
                val large = async(start = CoroutineStart.UNDISPATCHED) { host.request(handle, "big", json("""{"bytes":10000000}""")) }
                val elapsed = measureTimeMillis { host.request(handle, "echo", small) }
                answeredIn = minOf(answeredIn, elapsed)
                large.await()
            }
        }
        assertTrue("a 1 KB call took $answeredIn ms behind a 10 MB reply", answeredIn < 50)
    }

    @Test fun `two 200 ms calls to two engines finish in under 300 ms`() {
        val host = host()
        val first = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val second = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val took =
            measureTimeMillis {
                runBlocking(Dispatchers.Unconfined) {
                    listOf(first, second)
                        .map { async(start = CoroutineStart.UNDISPATCHED) { host.request(it, "work", json("""{"ms":200}""")) } }
                        .awaitAll()
                }
            }
        assertTrue("two 200 ms calls took $took ms", took < 300)
    }
}
