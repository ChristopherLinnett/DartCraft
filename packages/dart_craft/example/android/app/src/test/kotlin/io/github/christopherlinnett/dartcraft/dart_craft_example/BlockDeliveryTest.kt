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

    /** Every call that can be answered with a block, each answering where its block is. */
    private val carrying: Map<String, suspend (Long) -> Long> =
        mapOf(
            "request" to { host.request(it, handle, "big", big()).address },
            "mcp" to { host.mcp(it, handle, json("x".repeat(NATIVE_REPLY_BYTES)))!!.address },
            "runJob" to { host.runJob(it, handle, host.reserveJob(), "big", big()).address },
            "awaitJob" to {
                val job = host.reserveJob()
                // The job's first answer goes to a session of its own, so only the one that joined it is counted.
                val started = delivery.begin().session
                delivery.take(started, host.runJob(started, handle, job, "big", big()).address)
                host.awaitJob(it, job).address
            },
            "frame" to { host.frame(it, handle, json("""{"width":5,"height":3}"""), FrameFormatMessage.BGRA8PREMULTIPLIED).address },
            "a PNG frame" to { host.frame(it, handle, json("""{"width":5,"height":3}"""), FrameFormatMessage.PNG).address },
            "recovery" to { host.recovery(it, host.startEngine("long-report", options)).carried!!.address },
        )

    init {
        registerReport("long-report", "x".repeat(NATIVE_REPLY_BYTES / 5 + 1))
    }

    private fun big() = json("""{"bytes":$NATIVE_REPLY_BYTES}""")

    private fun frees(block: Long) = hostMemory.frees[block] ?: 0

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
        for ((name, call) in carrying) {
            val session = delivery.begin().session
            val block = pigeon { call(session) }
            assertTrue(name, delivery.take(session, block))
            delivery.end(session)
            assertEquals(name, 0, frees(block))
        }
        runBlocking { host.detach().join() }
        assertEquals(emptyMap<Long, Int>(), hostMemory.frees)
    }

    @Test fun `a block is taken once`() {
        val block = pigeon { carrying.getValue("request")(SESSION) }
        assertTrue(delivery.take(SESSION, block))
        assertFalse(delivery.take(SESSION, block))
    }

    @Test fun `a block is taken by the session it was made for and by no other`() {
        val other = delivery.begin().session
        val block = pigeon { carrying.getValue("request")(SESSION) }
        assertFalse(delivery.take(other, block))
        assertFalse(delivery.take(SESSION, block + 1))
        assertTrue(delivery.take(SESSION, block))
    }

    // ---- what Dart did not take

    @Test fun `a block that Dart did not take goes back as its session ends, once`() {
        for ((name, call) in carrying) {
            val session = delivery.begin().session
            val block = pigeon { call(session) }
            assertEquals(name, 0, frees(block))
            delivery.end(session)
            assertEquals(name, 1, frees(block))
            delivery.end(session)
            assertEquals(name, 1, frees(block))
            assertFalse(name, delivery.take(session, block))
        }
    }

    @Test fun `the end of one session gives back nothing of another, which still takes its own`() {
        val other = delivery.begin().session
        val ours = pigeon { carrying.getValue("request")(SESSION) }
        val theirs = pigeon { carrying.getValue("request")(other) }
        delivery.end(other)
        assertEquals(mapOf(theirs to 1), hostMemory.frees)
        assertTrue(delivery.take(SESSION, ours))
        assertEquals(mapOf(theirs to 1), hostMemory.frees)
    }

    @Test fun `a session that begins gives back nothing of the ones before it`() {
        val ours = pigeon { carrying.getValue("request")(SESSION) }
        pigeon { host.beginSession() }
        assertEquals(emptyMap<Long, Int>(), hostMemory.frees)
        assertTrue(delivery.take(SESSION, ours))
    }

    @Test fun `each block goes back to the memory it came from`() {
        // A block is told by its address, which the C library gives once: the two memories' own must not be the same.
        val theirs = CountingMemory().apply { allocate(1) }
        val second = host(memory = theirs)
        val ofSecond = pigeon { second.startEngine("stand-in", options) }
        val ours = pigeon { carrying.getValue("request")(SESSION) }
        val block = pigeon { second.request(SESSION, ofSecond, "big", big()) }.address
        delivery.end(SESSION)
        assertEquals(mapOf(ours to 1), hostMemory.frees)
        assertEquals(mapOf(block to 1), theirs.frees)
    }

    // ---- the answer no Dart is left for

    @Test fun `an answer made for a session that has ended is refused, and its block given back once`() {
        for ((name, call) in carrying) {
            val session = delivery.begin().session
            delivery.end(session)
            hostMemory.frees.clear()
            val before = hostMemory.blocks.keys.toSet()
            val error = failure { call(session) }
            assertEquals(name, "not-started", error.code)
            val made = if ("frame" in name) "frame was rendered" else "reply was made"
            assertEquals(name, "the Dart isolate this $made for has ended", error.message)
            // A joined job's first answer was taken, so it is not among the blocks given back.
            val block = (hostMemory.blocks.keys - before).max()
            assertEquals(name, mapOf(block to 1), hostMemory.frees)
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
        assertEquals(mapOf(lost to 1), hostMemory.frees)
        assertEquals(listOf(job), held())
        val next = pigeon { host.awaitJob(SESSION, job) }.address
        assertNotEquals(lost, next)
        assertTrue(delivery.take(SESSION, next))
        pigeon { host.forgetJob(job) }
        assertEquals(emptyList<Long>(), held())
        delivery.end(SESSION)
        assertEquals(mapOf(lost to 1), hostMemory.frees)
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
        assertEquals(mapOf(theirs to 1), hostMemory.frees)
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
            hostMemory.frees.clear()
            pigeon { end(engine, job) }
            assertFalse(name, job in held())
            assertEquals(name, emptyMap<Long, Int>(), hostMemory.frees)
            assertTrue(name, delivery.take(SESSION, sent))
            delivery.end(other)
            assertEquals(name, mapOf(left to 1), hostMemory.frees)
        }
    }

    // ---- the detach

    @Test fun `a detach gives back no block that was sent, which its Dart can still take`() {
        val taken = pigeon { carrying.getValue("request")(SESSION) }
        val left = pigeon { carrying.getValue("frame")(SESSION) }
        runBlocking { host.detach().join() }
        assertEquals(emptyMap<Long, Int>(), hostMemory.frees)
        assertTrue(delivery.take(SESSION, taken))
        delivery.end(SESSION)
        assertEquals(mapOf(left to 1), hostMemory.frees)
    }

    @Test fun `every answer on its way when the engine goes, none taken, has its address freed once as its session ends`() {
        // The order of a Flutter engine that ends while answers are on their way to its Dart: each is handed over,
        // the detach runs, the session ends, and every address is freed once, none twice and none kept.
        val blocks = carrying.map { (name, call) -> name to pigeon { call(SESSION) } }
        runBlocking { host.detach().join() }
        assertEquals(emptyMap<Long, Int>(), hostMemory.frees)
        delivery.end(SESSION)
        for ((name, block) in blocks) assertEquals(name, 1, frees(block))
        assertEquals(blocks.size, hostMemory.frees.size)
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
            var took = false
            val taker =
                thread {
                    together.await()
                    took = raced.take(session, block)
                }
            together.await()
            raced.end(session)
            taker.join()
            assertEquals(if (took) 0 else 1, memory.frees[block] ?: 0)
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
            var offered = false
            val offerer =
                thread {
                    together.await()
                    offered = raced.offer(session, block, memory)
                }
            together.await()
            raced.end(session)
            offerer.join()
            assertEquals(if (offered) 1 else 0, memory.frees[block] ?: 0)
        }
    }

    private companion object {
        const val RACES = 500

        /** As many answers nobody heard as a host keeps. */
        const val NEWER_ANSWERS = 16
    }
}
