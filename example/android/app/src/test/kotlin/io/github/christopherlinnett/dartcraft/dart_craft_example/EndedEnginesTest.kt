package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.FrameFormatMessage
import io.github.christopherlinnett.dartcraft.PreviewSizeMessage
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.lang.ref.WeakReference
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * What an engine's end leaves behind in the host: a second shut down that succeeds and does nothing, `recovery` as
 * the parent's engine answers it after its end, and every other call refused as it is for a handle never started.
 */
class EndedEnginesTest : HostTesting() {
    /** An engine whose `recovery` is the stand-in's until it ends, as the parent's is, and fails after: it shows whether the host asks it. */
    private class ClosedAfterEnd(
        private val inner: StandInEngine = StandInEngine(),
    ) : BridgeEngine by inner {
        override fun recovery(): Recovery {
            check(!inner.isShutDown) { "recovery was asked of an engine that had ended" }
            return inner.recovery()
        }
    }

    /**
     * An engine whose end waits for the test's word and then fails as [failure] says, and which counts what it is
     * asked of its `recovery` and its end.
     */
    private class EndsOnAWord(
        private val failure: Exception? = null,
        private val inner: StandInEngine = StandInEngine(),
    ) : BridgeEngine by inner {
        val recoveries = AtomicInteger()
        val ends = AtomicInteger()
        val ending = CompletableDeferred<Unit>()
        val letEnd = CompletableDeferred<Unit>()

        override fun recovery(): Recovery {
            recoveries.incrementAndGet()
            return inner.recovery()
        }

        override suspend fun shutDown() {
            ends.incrementAndGet()
            ending.complete(Unit)
            letEnd.await()
            inner.shutDown()
            failure?.let { throw it }
        }
    }

    private class Recording {
        val made = CopyOnWriteArrayList<StandInEngine>()
    }

    private fun recording(noun: String): Recording =
        Recording().also { seen -> EngineRegistry.register(noun) { _, _, _ -> StandInEngine().also(seen.made::add) } }

    /**
     * Starts [engine] under [noun] and runs [body] while its first shut down is under way, waiting for the engine's
     * word to end. [body] is given the host, the handle and the first shut down's outcome, and the host and the
     * handle are answered.
     */
    private fun whileEnding(
        noun: String,
        engine: EndsOnAWord,
        body: suspend CoroutineScope.(host: CraftBridgeHost, handle: Long, first: Deferred<Result<Unit>>) -> Unit,
    ): Pair<CraftBridgeHost, Long> {
        EngineRegistry.register(noun) { _, _, _ -> engine }
        val host = host()
        val handle = pigeon { host.startEngine(noun, options) }
        runBlocking(Dispatchers.IO) {
            val first = async { runCatching { host.shutDown(handle) } }
            engine.ending.await()
            body(host, handle, first)
        }
        return host to handle
    }

    @Test fun `a second shut down of an engine the host ended succeeds and ends nothing`() {
        val seen = recording("twice-ended")
        val host = host()
        val handle = pigeon { host.startEngine("twice-ended", options) }
        pigeon { host.shutDown(handle) }
        pigeon { host.shutDown(handle) }
        pigeon { host.shutDown(handle) }
        assertEquals(1, seen.made.single().shutDownCalls)
    }

    @Test fun `two shut downs at once end the engine once, and both succeed`() {
        val seen = recording("raced")
        val host = host()
        repeat(RACES) {
            val handle = pigeon { host.startEngine("raced", options) }
            runBlocking(Dispatchers.IO) {
                listOf(
                    async(start = CoroutineStart.DEFAULT) { host.shutDown(handle) },
                    async(start = CoroutineStart.DEFAULT) { host.shutDown(handle) },
                ).awaitAll()
            }
        }
        assertEquals(List(RACES) { 1 }, seen.made.map { it.shutDownCalls })
    }

    @Test fun `recovery after the shut down answers what it answered before, whatever the ended engine would say`() {
        EngineRegistry.register("closes") { _, _, _ -> ClosedAfterEnd() }
        val host = host()
        val handle = pigeon { host.startEngine("closes", options) }
        val before = pigeon { host.recovery(handle) }
        pigeon { host.shutDown(handle) }
        assertEquals(before, pigeon { host.recovery(handle) })
        assertEquals(before, pigeon { host.recovery(handle) })
        assertEquals(listOf("journal"), before.journal)
    }

    @Test fun `a recovery that failed answers the same failure after the shut down`() {
        EngineRegistry.register("recovery-fails") { _, _, _ ->
            object : BridgeEngine by StandInEngine() {
                override fun recovery(): Recovery = throw IoException("a path that is no text", "a path that is no text")
            }
        }
        val host = host()
        val handle = pigeon { host.startEngine("recovery-fails", options) }
        val before = failure { host.recovery(handle) }
        pigeon { host.shutDown(handle) }
        val after = failure { host.recovery(handle) }
        assertEquals("io", before.code)
        assertEquals(before.code, after.code)
        assertEquals(before.message, after.message)
    }

    @Test fun `the report is read once, at the start, and a shut down asks the engine for nothing but its end`() {
        val engine = EndsOnAWord().apply { letEnd.complete(Unit) }
        EngineRegistry.register("read-once") { _, _, _ -> engine }
        val host = host()
        val handle = pigeon { host.startEngine("read-once", options) }
        assertEquals(1, engine.recoveries.get())
        pigeon { host.shutDown(handle) }
        assertEquals(listOf("journal"), pigeon { host.recovery(handle) }.journal)
        assertEquals(1, engine.recoveries.get())
    }

    @Test fun `a second shut down made while the first is ending answers once the engine has stopped`() {
        val engine = EndsOnAWord()
        whileEnding("slow-end", engine) { host, handle, first ->
            val second = async { host.shutDown(handle) }
            delay(SETTLE_MILLIS)
            assertFalse("the second shut down answered while the engine was still ending", second.isCompleted)
            engine.letEnd.complete(Unit)
            second.await()
            first.await().getOrThrow()
        }
        assertEquals(1, engine.ends.get())
    }

    @Test fun `many shut downs made while the first is ending all answer once the engine has stopped`() {
        val engine = EndsOnAWord()
        whileEnding("many-waiters", engine) { host, handle, first ->
            val waiting = List(WAITERS) { async { host.shutDown(handle) } }
            delay(SETTLE_MILLIS)
            assertEquals("shut downs answered while the engine was ending", 0, waiting.count { it.isCompleted })
            engine.letEnd.complete(Unit)
            waiting.awaitAll()
            first.await().getOrThrow()
        }
        assertEquals(1, engine.ends.get())
    }

    @Test fun `a second shut down made while the first is ending answers when that end fails, and only the first is told`() {
        val engine = EndsOnAWord(IoException("the session did not end", "the session did not end"))
        whileEnding("fails-while-waited-for", engine) { host, handle, first ->
            val second = async { runCatching { host.shutDown(handle) } }
            delay(SETTLE_MILLIS)
            assertFalse("the second shut down answered while the engine was still ending", second.isCompleted)
            engine.letEnd.complete(Unit)
            assertEquals("io", (first.await().exceptionOrNull() as FlutterError).code)
            assertNull(second.await().exceptionOrNull())
        }
        assertEquals(1, engine.ends.get())
    }

    @Test fun `a second shut down waiting for an end that the memory has pushed out still waits for it`() {
        val engine = EndsOnAWord()
        whileEnding("pushed-out", engine) { host, handle, first ->
            val second = async { host.shutDown(handle) }
            delay(SETTLE_MILLIS)
            repeat(REMEMBERED) { host.shutDown(host.startEngine(STAND_IN_NOUN, options)) }
            val late = runCatching { host.shutDown(handle) }.exceptionOrNull() as FlutterError
            assertEquals("a call made once the memory has forgotten the handle", "not-started", late.code)
            delay(SETTLE_MILLIS)
            assertFalse("the second shut down answered while the engine was still ending", second.isCompleted)
            engine.letEnd.complete(Unit)
            second.await()
            first.await().getOrThrow()
        }
        assertEquals(1, engine.ends.get())
    }

    @Test fun `a second shut down waiting when the Flutter engine detaches still waits for the engine to stop`() {
        val engine = EndsOnAWord()
        whileEnding("detach-while-waited-for", engine) { host, handle, first ->
            val second = async { host.shutDown(handle) }
            delay(SETTLE_MILLIS)
            host.detach().join()
            delay(SETTLE_MILLIS)
            assertFalse("the detach let the second shut down answer before the engine stopped", second.isCompleted)
            engine.letEnd.complete(Unit)
            second.await()
            first.await().getOrThrow()
        }
        assertEquals(1, engine.ends.get())
    }

    @Test fun `a shut down whose engine fails tells Dart once, and the engine has ended all the same`() {
        val made = AtomicReference<EndsOnAWord?>()
        EngineRegistry.register("fails-to-end") { _, _, _ ->
            EndsOnAWord(IoException("the session did not end", "the session did not end")).also {
                it.letEnd.complete(Unit)
                made.set(it)
            }
        }
        val host = host()
        val handle = pigeon { host.startEngine("fails-to-end", options) }
        val engine = WeakReference(made.get())
        assertEquals("io", failure { host.shutDown(handle) }.code)
        pigeon { host.shutDown(handle) }
        assertEquals(1, engine.get()?.ends?.get())
        assertEquals(emptyList<Long>(), pigeon { host.runningEngines() }.map { it.handle })
        assertEquals("not-started", failure { host.request(handle, "echo", json("{}")) }.code)
        assertEquals(listOf("journal"), pigeon { host.recovery(handle) }.journal)
        made.set(null)
        assertTrue("the host holds an engine whose end failed", collected(listOf(engine)))
    }

    @Test fun `a detach while an engine is ending leaves nothing of it remembered`() {
        val engine = EndsOnAWord()
        val (host, handle) =
            whileEnding("ends-across-detach", engine) { host, _, first ->
                host.detach().join()
                engine.letEnd.complete(Unit)
                first.await().getOrThrow()
            }
        assertEquals(1, engine.ends.get())
        assertEquals("not-started", failure { host.shutDown(handle) }.code)
        assertEquals("not-started", failure { host.recovery(handle) }.code)
    }

    @Test fun `every other call of an ended handle is not-started, as it is for a handle never started`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.shutDown(handle) }
        val job = pigeon { host.reserveJob() }
        val calls: Map<String, suspend (Long) -> Unit> =
            mapOf(
                "request" to { host.request(it, "echo", json("{}")) },
                "mcp" to { host.mcp(it, json("line")) },
                "runJob" to { host.runJob(it, host.reserveJob(), "echo", json("{}")) },
                "frame" to { host.frame(it, json("{}"), FrameFormatMessage.BGRA8PREMULTIPLIED) },
                "createPreview" to { host.createPreview(1, it, PreviewSizeMessage(10, 10)) },
            )
        for ((name, call) in calls) {
            for (named in listOf(handle, UNKNOWN)) {
                val error = failure { call(named) }
                assertEquals("$name on $named", "not-started", error.code)
                assertEquals("$name on $named", "no engine is running under handle $named", error.message)
            }
        }
        assertEquals(emptyList<Long>(), pigeon { host.runningEngines() }.map { it.handle })
        pigeon { host.cancelJob(job) }
    }

    @Test fun `a handle never started is refused a shut down and a recovery as not-started`() {
        val host = host()
        assertEquals("not-started", failure { host.shutDown(UNKNOWN) }.code)
        assertEquals("not-started", failure { host.recovery(UNKNOWN) }.code)
        val other = host()
        val ofOther = pigeon { other.startEngine(STAND_IN_NOUN, options) }
        pigeon { other.shutDown(ofOther) }
        // Another Flutter engine's ended handle is no handle of this host's.
        assertEquals("not-started", failure { host.shutDown(ofOther) }.code)
        assertEquals("not-started", failure { host.recovery(ofOther) }.code)
    }

    @Test fun `only the newest sixty-four ended engines are remembered`() {
        val host = host()
        val handles = List(REMEMBERED + 6) { pigeon { host.startEngine(STAND_IN_NOUN, options) } }
        handles.forEach { pigeon { host.shutDown(it) } }
        for (forgotten in handles.take(6)) {
            assertEquals("not-started", failure { host.shutDown(forgotten) }.code)
            assertEquals("not-started", failure { host.recovery(forgotten) }.code)
        }
        for (kept in handles.drop(6)) {
            pigeon { host.shutDown(kept) }
            assertEquals(listOf("journal"), pigeon { host.recovery(kept) }.journal)
        }
    }

    @Test fun `the detach forgets every ended engine`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.shutDown(handle) }
        pigeon { host.shutDown(handle) }
        runBlocking { host.detach().join() }
        assertEquals("not-started", failure { host.shutDown(handle) }.code)
        assertEquals("not-started", failure { host.recovery(handle) }.code)
    }

    @Test fun `a thousand engines started and ended leave nothing of them held`() {
        val seen = recording("many")
        val host = host()
        val weak = ArrayList<WeakReference<StandInEngine>>()
        repeat(ENGINES) {
            val handle = pigeon { host.startEngine("many", options) }
            weak.add(WeakReference(seen.made.last()))
            pigeon { host.shutDown(handle) }
        }
        assertEquals(ENGINES, seen.made.count { it.isShutDown })
        assertEquals(emptyList<Long>(), pigeon { host.runningEngines() }.map { it.handle })
        assertEquals(emptyList<Long>(), pigeon { host.listJobs() }.map { it.job })
        seen.made.clear()
        assertTrue("the host holds an engine it ended", collected(weak))
    }

    @Test fun `no ended engine's handle is ever given to another`() {
        val host = host()
        val first = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.shutDown(first) }
        val second = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        assertTrue(second != first)
        assertNull(pigeon { host.runningEngines() }.firstOrNull { it.handle == first })
        assertEquals("{}", String(pigeon { host.request(second, "echo", json("{}")) }, Charsets.UTF_8))
    }

    /** Whether every one of [references] is cleared once the collector has run, which it is asked to for a while. */
    private fun collected(references: List<WeakReference<*>>): Boolean {
        val until = System.nanoTime() + COLLECT_NANOS
        while (System.nanoTime() < until) {
            System.gc()
            if (references.all { it.get() == null }) return true
            Thread.sleep(COLLECT_PAUSE_MILLIS)
        }
        return false
    }

    private companion object {
        const val UNKNOWN = 404L
        const val REMEMBERED = 64
        const val ENGINES = 1000
        const val RACES = 50

        /** More than the IO dispatcher has threads, so a shut down that held one while it waited would starve it. */
        const val WAITERS = 200
        const val COLLECT_NANOS = 10_000_000_000L
        const val COLLECT_PAUSE_MILLIS = 20L

        /** Long enough for a call that does not wait to have answered. */
        const val SETTLE_MILLIS = 200L
    }
}
