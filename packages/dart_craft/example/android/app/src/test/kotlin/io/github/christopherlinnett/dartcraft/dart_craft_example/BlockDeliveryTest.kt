package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.dartcraft.BlockDelivery
import io.github.christopherlinnett.dartcraft.FrameFormatMessage
import io.github.christopherlinnett.dartcraft.NATIVE_REPLY_BYTES
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CyclicBarrier
import kotlin.concurrent.thread

/**
 * Who owns a block on its way to Dart, at every moment: the call that made it, the delivery it was offered to, or the
 * Dart that took it. The counting memory says how often each block was given back natively, and what Dart took is
 * Dart's to give back, so a block taken and given back here has been freed twice.
 */
class BlockDeliveryTest : HostTesting() {
    private val host = host()
    private val handle by lazy { pigeon { host.startEngine("stand-in", options) } }

    /**
     * Every call that can be answered with a block, each answering where its block is and naming in `takes` every
     * block it made and took on its way, so a case can tell what the call did with its own first answer.
     */
    private val carrying: Map<String, suspend (Long, MutableList<Long>) -> Long> =
        mapOf(
            "request" to { session, _ -> host.request(session, handle, "big", big()).address },
            "mcp" to { session, _ -> host.mcp(session, handle, json("x".repeat(NATIVE_REPLY_BYTES)))!!.address },
            "runJob" to { session, _ -> host.runJob(session, handle, host.reserveJob(), "big", big()).address },
            "awaitJob" to { session, takes ->
                val job = host.reserveJob()
                // The job's first answer goes to a session of its own, so only the one that joined it is counted.
                val started = delivery.begin().session
                val first = host.runJob(started, handle, job, "big", big()).address
                delivery.take(started, first)
                takes += first
                host.awaitJob(session, job).address
            },
            "frame" to { session, _ -> host.frame(session, handle, json("""{"width":5,"height":3}"""), FrameFormatMessage.BGRA8PREMULTIPLIED).address },
            "a PNG frame" to { session, _ -> host.frame(session, handle, json("""{"width":5,"height":3}"""), FrameFormatMessage.PNG).address },
            "recovery" to { session, _ -> host.recovery(session, host.startEngine("long-report", options)).carried!!.address },
        )

    init {
        registerReport("long-report", "x".repeat(NATIVE_REPLY_BYTES / 5 + 1))
    }

    private fun big() = json("""{"bytes":$NATIVE_REPLY_BYTES}""")

    /**
     * What the memory has given back at this moment: the whole map from address to how often it was given back, with
     * every named address in it — one not yet freed reads 0, so it is told from one never given to the memory at all
     * — and every other address it saw too. An expectation equal to it is therefore nothing more given back than the
     * addresses it names, each just the times it names: a size, a sum, or one address alone answers none of that.
     */
    private fun freed(vararg named: Long, memory: CountingMemory = hostMemory): Map<Long, Int> =
        (named.toSet() + memory.frees.keys).associateWith { memory.frees[it] ?: 0 }

    // ---- a session

    @Test fun `each session has a number of its own, and the two functions`() {
        val first = pigeon { host.beginSession() }
        val second = pigeon { host.beginSession() }
        assertNotEquals(first.session, second.session)
        assertTrue(first.session > 0 && second.session > 0)
        assertEquals(listOf(NoFunctions.take, NoFunctions.end), listOf(first.take, first.end))
    }

    @Test fun `the number of a session that has ended is not given again`() {
        val first = delivery.begin().session
        delivery.end(first)
        assertNotEquals(first, delivery.begin().session)
    }

    // ---- what Dart takes

    @Test fun `a block that Dart takes is Dart's, whatever ends afterwards`() {
        val takes = mutableListOf<Long>()
        for ((name, call) in carrying) {
            takes.clear()
            val session = delivery.begin().session
            val block = pigeon { call(session, takes) }
            assertTrue(name, delivery.take(session, block))
            val standing = takes.associateWith { 0 } + (block to 0)
            assertEquals(name, standing, freed(block, *takes.toLongArray()))
            delivery.end(session)
            assertEquals(name, standing, freed(block, *takes.toLongArray()))
        }
        runBlocking { host.detach().join() }
        assertEquals(emptyMap<Long, Int>(), freed())
    }

    @Test fun `a block is taken once`() {
        val block = pigeon { carrying.getValue("request")(SESSION, mutableListOf()) }
        assertTrue(delivery.take(SESSION, block))
        assertFalse(delivery.take(SESSION, block))
    }

    @Test fun `a block is taken by the session it was made for and by no other`() {
        val other = delivery.begin().session
        val block = pigeon { carrying.getValue("request")(SESSION, mutableListOf()) }
        assertFalse(delivery.take(other, block))
        assertFalse(delivery.take(SESSION, block + 1))
        assertTrue(delivery.take(SESSION, block))
    }

    // ---- what Dart did not take

    @Test fun `a block that Dart did not take goes back as its session ends, once`() {
        var freedBefore = emptyMap<Long, Int>()
        val takes = mutableListOf<Long>()
        for ((name, call) in carrying) {
            takes.clear()
            val session = delivery.begin().session
            val block = pigeon { call(session, takes) }
            // What earlier rounds gave back stands in every map: none of it may move, and this round's own block,
            // taken aside, is nothing before the end and once after it, which the whole map says and no size could.
            val standing = freedBefore + takes.associateWith { 0 } + (block to 0)
            assertEquals(name, standing, freed(block, *takes.toLongArray()))
            delivery.end(session)
            val ended = freedBefore + takes.associateWith { 0 } + (block to 1)
            assertEquals(name, ended, freed(block, *takes.toLongArray()))
            delivery.end(session)
            assertEquals(name, ended, freed(block, *takes.toLongArray()))
            assertFalse(name, delivery.take(session, block))
            freedBefore = freedBefore + (block to 1)
        }
    }

    @Test fun `the end of one session gives back nothing of another, which still takes its own`() {
        val other = delivery.begin().session
        val ours = pigeon { carrying.getValue("request")(SESSION, mutableListOf()) }
        val theirs = pigeon { carrying.getValue("request")(other, mutableListOf()) }
        delivery.end(other)
        assertEquals(mapOf(ours to 0, theirs to 1), freed(ours, theirs))
        assertTrue(delivery.take(SESSION, ours))
        assertEquals(mapOf(ours to 0, theirs to 1), freed(ours, theirs))
    }

    @Test fun `a session that begins gives back nothing of the ones before it`() {
        val ours = pigeon { carrying.getValue("request")(SESSION, mutableListOf()) }
        pigeon { host.beginSession() }
        assertEquals(mapOf(ours to 0), freed(ours))
        assertTrue(delivery.take(SESSION, ours))
    }

    @Test fun `each block goes back to the memory it came from`() {
        // A block is told by its address, which the C library gives once: the two memories' own must not be the same.
        val theirs = CountingMemory().apply { allocate(1) }
        val second = host(memory = theirs)
        val ofSecond = pigeon { second.startEngine("stand-in", options) }
        val ours = pigeon { carrying.getValue("request")(SESSION, mutableListOf()) }
        val block = pigeon { second.request(SESSION, ofSecond, "big", big()) }.address
        delivery.end(SESSION)
        assertEquals(mapOf(ours to 1), freed(ours))
        assertEquals(mapOf(block to 1), freed(block, memory = theirs))
    }

    // ---- the answer no Dart is left for

    @Test fun `an answer made for a session that has ended is refused, and its block given back once`() {
        val takes = mutableListOf<Long>()
        for ((name, call) in carrying) {
            val session = delivery.begin().session
            delivery.end(session)
            takes.clear()
            val freedBefore = freed()
            val madeBefore = hostMemory.blocks.keys.toSet()
            val error = failure { call(session, takes) }
            assertEquals(name, "not-started", error.code)
            val made = if ("frame" in name) "frame was rendered" else "reply was made"
            assertEquals(name, "the Dart isolate this $made for has ended", error.message)
            // A joined job took its first answer on its way, so it is named with no free; the block the refusal
            // gives back is the one new to the memory that Dart did not take — its own address, and no other.
            val refused = (hostMemory.blocks.keys - madeBefore - takes.toSet()).single()
            assertEquals(name, freedBefore + takes.associateWith { 0 } + (refused to 1), freed(refused, *takes.toLongArray()))
        }
    }

    @Test fun `an answer with no block needs no session`() {
        assertEquals("{}", pigeon { host.request(987_654, handle, "echo", json("{}")) }.text())
    }

    // ---- a job's answer, which is held until it is heard, and the blocks of it, which are not

    /** A job of the engine under [engine] that has ended, whose answer its own Dart took and did not say it heard. */
    private fun ended(engine: Long): Long {
        val job = pigeon { host.reserveJob() }
        val started = delivery.begin().session
        assertTrue(delivery.take(started, pigeon { host.runJob(started, engine, job, "big", big()) }.address))
        return job
    }

    /** The jobs the host holds. */
    private fun held() = pigeon { host.listJobs() }.map { it.job }

    @Test fun `a joined answer that reached no Dart goes back, and the next Dart that joins has a block of its own`() {
        val job = ended(handle)
        val gone = delivery.begin().session
        val lost = pigeon { host.awaitJob(gone, job) }.address
        delivery.end(gone)
        assertEquals(mapOf(lost to 1), freed(lost))
        assertEquals(listOf(job), held())
        val next = pigeon { host.awaitJob(SESSION, job) }.address
        assertNotEquals(lost, next)
        assertTrue(delivery.take(SESSION, next))
        pigeon { host.forgetJob(job) }
        assertEquals(emptyList<Long>(), held())
        delivery.end(SESSION)
        assertEquals(mapOf(lost to 1, next to 0), freed(lost, next))
    }

    @Test fun `two Darts that join a job are each answered with a block of their own`() {
        val job = ended(handle)
        val other = delivery.begin().session
        val ours = pigeon { host.awaitJob(SESSION, job) }.address
        val theirs = pigeon { host.awaitJob(other, job) }.address
        assertNotEquals(ours, theirs)
        assertFalse(delivery.take(SESSION, theirs))
        assertTrue(delivery.take(SESSION, ours))
        delivery.end(other)
        assertEquals(mapOf(ours to 0, theirs to 1), freed(ours, theirs))
    }

    @Test fun `a job let go of, whatever lets go of it, leaves the blocks of its answer as they are`() {
        val ends: Map<String, suspend (Long, Long) -> Unit> =
            mapOf(
                "it was heard" to { _, job -> host.forgetJob(job) },
                "its engine ended" to { engine, _ -> host.shutDown(engine) },
                "newer answers pushed it out" to { engine, _ -> repeat(NEWER_ANSWERS) { ended(engine) } },
            )
        for ((name, end) in ends) {
            val engine = pigeon { host.startEngine("stand-in", options) }
            val job = ended(engine)
            val other = delivery.begin().session
            val sent = pigeon { host.awaitJob(SESSION, job) }.address
            val left = pigeon { host.awaitJob(other, job) }.address
            val freedBefore = freed()
            pigeon { end(engine, job) }
            assertFalse(name, job in held())
            assertEquals(name, freedBefore + mapOf(sent to 0, left to 0), freed(sent, left))
            assertTrue(name, delivery.take(SESSION, sent))
            delivery.end(other)
            assertEquals(name, freedBefore + mapOf(sent to 0, left to 1), freed(sent, left))
        }
    }

    // ---- the detach

    @Test fun `a detach gives back no block that was sent, which its Dart can still take`() {
        val taken = pigeon { carrying.getValue("request")(SESSION, mutableListOf()) }
        val left = pigeon { carrying.getValue("frame")(SESSION, mutableListOf()) }
        runBlocking { host.detach().join() }
        assertEquals(mapOf(taken to 0, left to 0), freed(taken, left))
        assertTrue(delivery.take(SESSION, taken))
        delivery.end(SESSION)
        assertEquals(mapOf(taken to 0, left to 1), freed(taken, left))
    }

    @Test fun `every answer on its way when the engine goes, none taken, has its address freed once as its session ends`() {
        // The order of a Flutter engine that ends while answers are on their way to its Dart: each is handed over,
        // the detach runs, the session ends, and every address is freed once, none twice and none kept.
        val takes = mutableListOf<Long>()
        val blocks = carrying.map { (name, call) -> name to pigeon { call(SESSION, takes) } }
        val every = (blocks.map { it.second } + takes).toLongArray()
        runBlocking { host.detach().join() }
        assertEquals(blocks.map { (_, block) -> block to 0 }.toMap() + takes.associateWith { 0 }, freed(*every))
        delivery.end(SESSION)
        assertEquals(blocks.map { (_, block) -> block to 1 }.toMap() + takes.associateWith { 0 }, freed(*every))
    }

    @Test fun `a take and an end at the same moment leave one owner, whichever comes first`() {
        var taken = 0
        var ended = 0
        repeat(RACES) {
            val memory = CountingMemory()
            val raced = BlockDelivery(NoFunctions)
            val session = raced.begin().session
            val block = memory.allocate(1)
            raced.offer(session, block, memory)
            val together = CyclicBarrier(2)
            // The worker hands its answer and its failure to the test, which asks both before it asks the memory:
            // a take that threw is no take that answered false, and a join that only waited would miss it.
            var outcome: Result<Boolean>? = null
            val taker =
                thread {
                    together.await()
                    outcome = runCatching { raced.take(session, block) }
                }
            together.await()
            raced.end(session)
            taker.join()
            val took = outcome!!.getOrThrow()
            assertEquals(if (took) mapOf(block to 0) else mapOf(block to 1), freed(block, memory = memory))
            if (took) taken++ else ended++
        }
        assertEquals(RACES, taken + ended)
    }

    @Test fun `an offer and an end at the same moment leave one owner, whichever comes first`() {
        repeat(RACES) {
            val memory = CountingMemory()
            val raced = BlockDelivery(NoFunctions)
            val session = raced.begin().session
            val block = memory.allocate(1)
            val together = CyclicBarrier(2)
            // The worker hands its answer and its failure to the test, which asks both before it asks the memory:
            // an offer that threw is no offer that answered false, and a join that only waited would miss it.
            var outcome: Result<Boolean>? = null
            val offerer =
                thread {
                    together.await()
                    outcome = runCatching { raced.offer(session, block, memory) }
                }
            together.await()
            raced.end(session)
            offerer.join()
            val offered = outcome!!.getOrThrow()
            assertEquals(if (offered) mapOf(block to 1) else mapOf(block to 0), freed(block, memory = memory))
        }
    }

    private companion object {
        const val RACES = 500

        /** As many answers nobody heard as a host keeps. */
        const val NEWER_ANSWERS = 16
    }
}
