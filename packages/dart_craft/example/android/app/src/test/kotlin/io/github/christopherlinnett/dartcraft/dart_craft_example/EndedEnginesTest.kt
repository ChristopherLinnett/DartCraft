package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CraftBridgeHost
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.FrameFormatMessage
import io.github.christopherlinnett.dartcraft.MAX_FAILURE_TEXT_BYTES
import io.github.christopherlinnett.dartcraft.MAX_REPLY_BYTES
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
        val before = pigeon { host.recovery(SESSION, handle) }
        pigeon { host.shutDown(handle) }
        assertEquals(before, pigeon { host.recovery(SESSION, handle) })
        assertEquals(before, pigeon { host.recovery(SESSION, handle) })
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
        val before = failure { host.recovery(SESSION, handle) }
        pigeon { host.shutDown(handle) }
        val after = failure { host.recovery(SESSION, handle) }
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
        assertEquals(listOf("journal"), pigeon { host.recovery(SESSION, handle) }.journal)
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
        assertEquals("not-started", failure { host.request(SESSION, handle, "echo", json("{}")) }.code)
        assertEquals(listOf("journal"), pigeon { host.recovery(SESSION, handle) }.journal)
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
        assertEquals("not-started", failure { host.recovery(SESSION, handle) }.code)
    }

    @Test fun `every other call of an ended handle is not-started, as it is for a handle never started`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.shutDown(handle) }
        val job = pigeon { host.reserveJob() }
        val calls: Map<String, suspend (Long) -> Unit> =
            mapOf(
                "request" to { host.request(SESSION, it, "echo", json("{}")) },
                "mcp" to { host.mcp(SESSION, it, json("line")) },
                "runJob" to { host.runJob(SESSION, it, host.reserveJob(), "echo", json("{}")) },
                "frame" to { host.frame(SESSION, it, json("{}"), FrameFormatMessage.BGRA8PREMULTIPLIED) },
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
        assertEquals("not-started", failure { host.recovery(SESSION, UNKNOWN) }.code)
        val other = host()
        val ofOther = pigeon { other.startEngine(STAND_IN_NOUN, options) }
        pigeon { other.shutDown(ofOther) }
        // Another Flutter engine's ended handle is no handle of this host's.
        assertEquals("not-started", failure { host.shutDown(ofOther) }.code)
        assertEquals("not-started", failure { host.recovery(SESSION, ofOther) }.code)
    }

    @Test fun `only the newest sixty-four ended engines are remembered`() {
        val host = host()
        val handles = List(REMEMBERED + 6) { pigeon { host.startEngine(STAND_IN_NOUN, options) } }
        handles.forEach { pigeon { host.shutDown(it) } }
        for (forgotten in handles.take(6)) {
            assertEquals("not-started", failure { host.shutDown(forgotten) }.code)
            assertEquals("not-started", failure { host.recovery(SESSION, forgotten) }.code)
        }
        for (kept in handles.drop(6)) {
            pigeon { host.shutDown(kept) }
            assertEquals(listOf("journal"), pigeon { host.recovery(SESSION, kept) }.journal)
        }
    }

    @Test fun `the detach forgets every ended engine`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.shutDown(handle) }
        pigeon { host.shutDown(handle) }
        runBlocking { host.detach().join() }
        assertEquals("not-started", failure { host.shutDown(handle) }.code)
        assertEquals("not-started", failure { host.recovery(SESSION, handle) }.code)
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
        assertEquals("{}", pigeon { host.request(SESSION, second, "echo", json("{}")) }.text())
    }

    /**
     * The engines of a noun, each with a report whose texts are together the bytes the test says, and weak references
     * to what each made, so that a test can see what the host let go of.
     */
    private class Reports {
        /** The journal of each report read, which is all its text. */
        val texts = CopyOnWriteArrayList<WeakReference<String>>()

        fun engine(bytes: Int): BridgeEngine =
            object : BridgeEngine by StandInEngine() {
                override fun recovery(): Recovery {
                    val text = "j".repeat(bytes)
                    texts.add(WeakReference(text))
                    return Recovery(emptyList(), emptyList(), emptyList(), emptyList(), listOf(text))
                }
            }
    }

    /** Starts an engine of this host whose report's text is [bytes] long, and answers its handle. */
    private fun CraftBridgeHost.reporting(
        bytes: Int,
        reports: Reports = Reports(),
    ): Long {
        val noun = "reports-${nouns.incrementAndGet()}"
        EngineRegistry.register(noun) { _, _, _ -> reports.engine(bytes) }
        return pigeon { startEngine(noun, options) }
    }

    /** Ends an engine of this host whose report's text is [bytes] long, and answers its handle. */
    private fun CraftBridgeHost.ended(
        bytes: Int,
        reports: Reports = Reports(),
    ): Long = reporting(bytes, reports).also { pigeon { shutDown(it) } }

    /** Whether the host still has the report of the ended engine under [handle]: a later shut down answers either way. */
    private fun CraftBridgeHost.remembers(handle: Long): Boolean {
        pigeon { shutDown(handle) }
        hostMemory.blocks.clear()
        return runCatching { pigeon { recovery(SESSION, handle) } }.fold({ true }) { refused ->
            assertEquals("not-started", (refused as FlutterError).code)
            assertEquals("no engine is running under handle $handle", refused.message)
            false
        }
    }

    @Test fun `a report too large to carry is refused after the end as before it, and never fails a start or an end`() {
        val reports = Reports()
        val host = host()
        val handle = host.reporting(MAX_REPLY_BYTES + 1, reports)
        val before = failure { host.recovery(SESSION, handle) }
        pigeon { host.shutDown(handle) }
        pigeon { host.shutDown(handle) }
        val after = failure { host.recovery(SESSION, handle) }
        assertEquals("reply-too-large", after.code)
        assertEquals("the reply is ${MAX_REPLY_BYTES + 1} bytes, over the $MAX_REPLY_BYTES bytes the bridge carries", after.message)
        assertEquals(mapOf("size" to MAX_REPLY_BYTES + 1L, "limit" to MAX_REPLY_BYTES.toLong()), after.details)
        assertEquals(listOf(before.code, before.message, before.details), listOf(after.code, after.message, after.details))
        assertEquals("not-started", failure { host.request(SESSION, handle, "echo", json("{}")) }.code)
        // The refusal holds two numbers and none of the report.
        assertTrue("the host keeps a report it cannot carry", collected(reports.texts))
    }

    @Test fun `a report of exactly the bound is kept, and answers after the end what it answered before`() {
        // The text is at the limit and the JSON it crosses as is over it, so the carry refuses it, at both times.
        val host = host()
        val handle = host.reporting(MAX_REPLY_BYTES)
        val before = failure { host.recovery(SESSION, handle) }
        assertEquals("reply-too-large", before.code)
        assertTrue("a report the size of the limit is not refused for its text", (before.details as Map<*, *>)["size"] as Long > MAX_REPLY_BYTES)
        pigeon { host.shutDown(handle) }
        pigeon { host.shutDown(handle) }
        val after = failure { host.recovery(SESSION, handle) }
        assertEquals(listOf(before.code, before.message, before.details), listOf(after.code, after.message, after.details))
    }

    @Test fun `a big report crosses after the end as it crossed before`() {
        // Under the limit by more than the JSON a report crosses as adds to its text.
        val host = host()
        val handle = host.reporting(MAX_REPLY_BYTES - 1024)
        val before = checkNotNull(pigeon { host.recovery(SESSION, handle) }.carried).text()
        pigeon { host.shutDown(handle) }
        val after = checkNotNull(pigeon { host.recovery(SESSION, handle) }.carried).text()
        assertTrue("the report is not the one before the end", before == after)
    }

    @Test fun `the reports kept are together within the bound, the oldest let go, and a second shut down still succeeds`() {
        val reports = Reports()
        val host = host()
        val handles = ArrayList<Long>()
        repeat(6) { handles.add(host.ended(MAX_REPLY_BYTES / 2, reports)) }
        // Two fill the bound exactly, so whatever was ended before the newest two is let go, and no more than that.
        assertTrue("the host keeps more than the bound", collected(reports.texts.take(4)))
        assertEquals(List(4) { false } + List(2) { true }, handles.map { host.remembers(it) })
        // One byte more than the room two halves leave takes the room of one.
        val small = host.ended(1, reports)
        assertEquals(listOf(false, true, true), (handles.takeLast(2) + small).map { host.remembers(it) })
        // A report of the whole bound takes all the room there is, and the next one all of that.
        val whole = host.ended(MAX_REPLY_BYTES, reports)
        assertEquals(List(7) { false }, (handles + small).map { host.remembers(it) })
        assertEquals("reply-too-large", failure { host.recovery(SESSION, whole) }.code)
        val next = host.ended(1, reports)
        assertEquals(listOf(false, true), listOf(whole, next).map { host.remembers(it) })
    }

    @Test fun `an engine forgotten for the count gives its report's room back`() {
        val host = host()
        val oldest = host.ended(MAX_REPLY_BYTES / 2)
        val half = host.ended(MAX_REPLY_BYTES / 2)
        repeat(REMEMBERED - 1) { host.ended(0) }
        assertEquals("not-started", failure { host.shutDown(oldest) }.code)
        val newest = host.ended(MAX_REPLY_BYTES / 2 - 1)
        assertEquals("not-started", failure { host.shutDown(half) }.code)
        val last = host.ended(MAX_REPLY_BYTES / 2)
        assertEquals(listOf(true, true), listOf(newest, last).map { host.remembers(it) })
    }

    @Test fun `a report that takes no room is not let go for one that does`() {
        EngineRegistry.register("recovery-fails") { _, _, _ ->
            object : BridgeEngine by StandInEngine() {
                override fun recovery(): Recovery = throw IoException("a path that is no text", "a path that is no text")
            }
        }
        val host = host()
        val tooLarge = host.ended(MAX_REPLY_BYTES + 1)
        val fails = pigeon { host.startEngine("recovery-fails", options) }
        pigeon { host.shutDown(fails) }
        val empty = host.ended(0)
        repeat(3) { host.ended(MAX_REPLY_BYTES) }
        assertEquals("reply-too-large", failure { host.recovery(SESSION, tooLarge) }.code)
        assertEquals("io", failure { host.recovery(SESSION, fails) }.code)
        assertEquals(listOf(""), pigeon { host.recovery(SESSION, empty) }.journal)
        listOf(tooLarge, fails, empty).forEach { pigeon { host.shutDown(it) } }
    }

    @Test fun `a failure is kept as the report of it that crosses, and nothing of what the engine threw`() {
        val thrown = CopyOnWriteArrayList<WeakReference<Throwable>>()
        EngineRegistry.register("throws-much") { _, _, _ ->
            object : BridgeEngine by StandInEngine() {
                override fun recovery(): Recovery {
                    val words = "w".repeat(MAX_FAILURE_TEXT_BYTES + 1)
                    throw IoException(words, words).also { thrown.add(WeakReference(it)) }
                }
            }
        }
        val host = host()
        val handle = pigeon { host.startEngine("throws-much", options) }
        pigeon { host.shutDown(handle) }
        assertTrue("the host keeps what the engine threw", collected(thrown))
        val kept = failure { host.recovery(SESSION, handle) }
        assertEquals("io", kept.code)
        assertEquals(MAX_FAILURE_TEXT_BYTES, kept.message?.length)
    }

    @Test fun `a shut down reads nothing of the report, whose size it was told at the start`() {
        val reads = AtomicInteger()
        val journal =
            object : AbstractList<String>() {
                override val size: Int
                    get() = 1.also { reads.incrementAndGet() }

                override fun get(index: Int): String = "journal".also { reads.incrementAndGet() }
            }
        EngineRegistry.register("counted-reads") { _, _, _ ->
            object : BridgeEngine by StandInEngine() {
                override fun recovery() = Recovery(emptyList(), emptyList(), emptyList(), emptyList(), journal)
            }
        }
        val host = host()
        // Each end makes room beside those before it, so it needs the size of each.
        val handles = List(3) { pigeon { host.startEngine("counted-reads", options) } }
        val atStart = reads.get()
        assertTrue("the report is weighed at the start", atStart > 0)
        handles.forEach { pigeon { host.shutDown(it) } }
        assertEquals(atStart, reads.get())
    }

    @Test fun `engines that end at once, while their reports are read, leave the bound's worth of them`() {
        val host = host()
        val handles = List(AT_ONCE) { host.reporting(MAX_REPLY_BYTES / 2) }
        runBlocking(Dispatchers.IO) {
            val reading =
                handles.map { handle ->
                    async {
                        val refused = runCatching { host.recovery(SESSION, handle) }.exceptionOrNull() as FlutterError?
                        assertTrue("$refused", refused == null || refused.code == "not-started")
                    }
                }
            handles.flatMap { handle -> List(2) { async { host.shutDown(handle) } } }.awaitAll()
            reading.awaitAll()
        }
        assertEquals(2, handles.count { host.remembers(it) })
    }

    @Test fun `engines ended, read and shut down again from many threads, with a detach in the middle, keep the bound and answer only what is lawful`() {
        // This test asks for every report and reads none of them, so it takes a memory that gives each block up as it
        // is copied into: one that kept the bytes of every block of every round would end the run with its heap full.
        // What a report weighs, and which refusals are lawful, are rules of the host and none of this memory's, and
        // every count the test reads of the memory is as it was.
        val memory = CountingMemory(keepsBlocks = false)
        val host = host(memory = memory)
        val sizes = listOf(0, 1, 1 shl 20, MAX_REPLY_BYTES / 8, MAX_REPLY_BYTES / 4, MAX_REPLY_BYTES + 1)
        val bytesOf = HashMap<Long, Int>()
        repeat(STRESS_ENGINES) { bytesOf[host.reporting(sizes[it % sizes.size])] = sizes[it % sizes.size] }
        val handles = bytesOf.keys.sorted()
        val unlawful = CopyOnWriteArrayList<String>()
        val lawful = setOf("not-started", "reply-too-large")

        suspend fun tolerating(call: suspend () -> Unit) {
            try {
                call()
            } catch (refused: FlutterError) {
                if (refused.code !in lawful) unlawful.add(refused.toString())
            } catch (other: Throwable) {
                unlawful.add(other.toString())
            }
        }
        runBlocking(Dispatchers.IO) {
            List(STRESS_THREADS) { thread ->
                async {
                    repeat(STRESS_ROUNDS) { round ->
                        for (handle in handles.shuffled()) {
                            when ((thread + round + handle.toInt()) % 3) {
                                0 -> tolerating { host.shutDown(handle) }
                                1 -> tolerating { host.recovery(SESSION, handle) }
                                else -> tolerating { host.shutDown(handle); host.recovery(SESSION, handle) }
                            }
                        }
                    }
                }
            }.awaitAll()
        }
        assertEquals(emptyList<String>(), unlawful.toList())
        val kept =
            handles.filter { handle ->
                pigeon { host.shutDown(handle) }
                runCatching { pigeon { host.recovery(SESSION, handle) } }.fold({ true }) { refused -> (refused as FlutterError).code != "not-started" }
            }
        val weight = kept.sumOf { handle -> bytesOf.getValue(handle).let { if (it > MAX_REPLY_BYTES) 0L else it.toLong() } }
        assertTrue("the reports kept weigh $weight", weight <= MAX_REPLY_BYTES)
        // The detach races what is left, and afterwards nothing of it is remembered.
        runBlocking(Dispatchers.IO) {
            val calls =
                List(STRESS_THREADS) {
                    async { for (handle in handles) tolerating { host.shutDown(handle); host.recovery(SESSION, handle) } }
                }
            val detaching = async { host.detach().join() }
            (calls + detaching).awaitAll()
        }
        assertEquals(emptyList<String>(), unlawful.toList())
        for (handle in handles) assertEquals("not-started", failure { host.shutDown(handle) }.code)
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

        /** One noun for each engine of a report's size: a noun is its first starter's for the process. */
        val nouns = AtomicInteger()

        /** Engines ended at once: more than the bound keeps the reports of, and few enough for a test's heap. */
        const val AT_ONCE = 6

        /** The stress's engines, the threads that call them at once, and how many times each goes over them. */
        const val STRESS_ENGINES = 18
        const val STRESS_THREADS = 4
        const val STRESS_ROUNDS = 10

        /** More than the IO dispatcher has threads, so a shut down that held one while it waited would starve it. */
        const val WAITERS = 200
        const val COLLECT_NANOS = 10_000_000_000L
        const val COLLECT_PAUSE_MILLIS = 20L

        /** Long enough for a call that does not wait to have answered. */
        const val SETTLE_MILLIS = 200L
    }
}
