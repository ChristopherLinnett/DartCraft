package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.core.ProgressHandler
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.JobEventMessage
import io.github.christopherlinnett.dartcraft.JobEventSender
import io.github.christopherlinnett.dartcraft.ReplyMessage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/** The job a long call is, on the bridge's native side, with the stand-in engine. */
class JobsTest : HostTesting() {
    private val main = ThreadMain()
    private val heard = RecordingSink<JobEventMessage>()
    private val sender = JobEventSender(main).apply { onListen(null, heard.sink) }

    private fun text(reply: ReplyMessage) = reply.text()

    /**
     * Starts [method] as a job the way Dart does, and answers its id and the call that will answer it. The host
     * holds the job when this returns, running unless its engine answered without suspending: whatever the test
     * does next meets a job that has begun, up to its engine's first suspension: see [onTheHostsDispatcher].
     */
    private fun start(
        host: io.github.christopherlinnett.dartcraft.CraftBridgeHost,
        handle: Long,
        method: String,
        params: String,
    ): Pair<Long, Deferred<ReplyMessage>> {
        val job = pigeon { host.reserveJob() }
        return job to onTheHostsDispatcher { host.runJob(SESSION, handle, job, method, json(params)) }
    }

    /** Starts a call that joins the held [job] the way Dart does; the host holds that call when this returns. */
    private fun join(
        host: io.github.christopherlinnett.dartcraft.CraftBridgeHost,
        job: Long,
    ): Deferred<ReplyMessage> = onTheHostsDispatcher { host.awaitJob(SESSION, job) }

    // ---- progress, completion, failure

    @Test fun `a job reports its progress under its id, in order, and answers the engine's reply`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // The test opens each report, and waits for it to arrive before opening the next, so no report is overtaken
        // and the job is open while its last report is still on its way.
        val gate = StandInEngine.latch("progress")
        val (job, call) = start(host, handle, "count", """{"beats":3,"ms":30,"latch":"progress"}""")
        gate.open(1)
        heard.awaitEvents { it.size >= 1 }
        gate.open(2)
        heard.awaitEvents { it.size >= 2 }
        gate.open(3)
        heard.awaitEvents { it.size >= 3 }
        gate.open(4)
        assertEquals("""{"counted":3}""", text(runBlocking { call.await() }))
        main.settle()
        assertEquals(
            listOf(
                JobEventMessage(job, 1, 3, null),
                JobEventMessage(job, 2, 3, 0.03),
                JobEventMessage(job, 3, 3, 0.0),
            ),
            heard.events,
        )
    }

    @Test fun `any method runs as a job and answers as it answers a request`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (_, call) = start(host, handle, "echo", """{"é":[1,"ü"]}""")
        assertEquals("""{"é":[1,"ü"]}""", text(runBlocking { call.await() }))
    }

    @Test fun `a job that fails answers with the engine's refusal, after its progress`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val gate = StandInEngine.latch("refused")
        val (_, call) = start(host, handle, "count", """{"beats":1,"latch":"refused","fail":{"kind":"io","detail":"the disk is full"}}""")
        gate.open(1)
        heard.awaitEvents { it.isNotEmpty() }
        gate.open(2)
        val error = failure { call.await() }
        assertEquals("io", error.code)
        assertEquals("io: the disk is full", error.message)
        assertEquals(mapOf("detail" to "the disk is full"), error.details)
        main.settle()
        assertEquals(1, heard.events.size)
    }

    @Test fun `a job's reply is encoded on neither the engine's thread nor the caller's`() {
        val encodedOn = CopyOnWriteArrayList<String>()
        val host =
            host(sender) {
                encodedOn.add(Thread.currentThread().name)
                it.toByteArray(Charsets.UTF_8)
            }
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // Called as Pigeon calls it, not through `start`: a call begun on the IO dispatcher is resumed there after
        // the engine's thread, so its reply would be encoded on an IO worker even with the bridge's hop gone.
        val job = pigeon { host.reserveJob() }
        pigeon { host.runJob(SESSION, handle, job, "count", json("""{"beats":1}""")) }
        assertEquals(1, encodedOn.size)
        assertTrue("the reply was encoded on ${encodedOn[0]}, which is no IO worker", encodedOn[0].startsWith(ioWorkerName))
    }

    @Test fun `a job on a handle that is not running is not-started, and its id is used up`() {
        val host = host(sender)
        val job = pigeon { host.reserveJob() }
        val error = failure { host.runJob(SESSION, 404, job, "count", json("{}")) }
        assertEquals("not-started", error.code)
        assertEquals("no engine is running under handle 404", error.message)
        assertEquals("unknown-job", failure { host.runJob(SESSION, 404, job, "count", json("{}")) }.code)
    }

    @Test fun `an id nobody reserved, and one that is running, are refused`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val never = failure { host.runJob(SESSION, handle, 987_654, "count", json("{}")) }
        assertEquals("unknown-job", never.code)
        assertEquals("no job is reserved under id 987654", never.message)
        val (job, call) = start(host, handle, "count", """{"beats":1,"latch":"taken"}""")
        // The job waits at its gate: its id is kept from a second call until the test lets the job end.
        assertEquals("no job is reserved under id $job", failure { host.runJob(SESSION, handle, job, "count", json("{}")) }.message)
        StandInEngine.latch("taken").open(2)
        runBlocking { call.await() }
    }

    @Test fun `two Flutter engines in one process never give two jobs one id`() {
        val ids = listOf(host(sender), host(sender)).flatMap { host -> List(3) { pigeon { host.reserveJob() } } }
        assertEquals(ids.size, ids.toSet().size)
    }

    // ---- cancel

    @Test fun `a cancelled job stops in the engine and answers as cancelled, in the engine's words`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val gate = StandInEngine.latch("stops")
        val (job, call) = start(host, handle, "count", """{"beats":1000,"latch":"stops"}""")
        gate.open(1)
        heard.awaitEvents { it.isNotEmpty() }
        // The engine waits at the next gate: the cancel wakes it there, as the next beat would have.
        pigeon { host.cancelJob(job) }
        val error = failure { call.await() }
        assertEquals("cancelled", error.code)
        assertEquals("cancelled", error.message)
        assertEquals(emptyMap<String, Any>(), error.details)
    }

    @Test fun `a job cancelled before its first report ends as cancelled, having reported nothing`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (job, call) = start(host, handle, "count", """{"beats":5,"latch":"early"}""")
        // The engine waits at the first gate: the cancel finds the job before any report and wakes it there.
        pigeon { host.cancelJob(job) }
        assertEquals("cancelled", failure { call.await() }.code)
        main.settle()
        assertEquals(emptyList<JobEventMessage>(), heard.events)
    }

    @Test fun `a job cancelled before it runs never reaches the engine`() {
        val asked = AtomicInteger()
        EngineRegistry.register("counted-jobs") { _, _, _ ->
            object : BridgeEngine by StandInEngine() {
                override suspend fun job(
                    method: String,
                    params: String,
                    onProgress: ProgressHandler,
                ): String = error("the engine was asked for a job that was cancelled: ${asked.incrementAndGet()}")
            }
        }
        val host = host(sender)
        val handle = pigeon { host.startEngine("counted-jobs", options) }
        val job = pigeon { host.reserveJob() }
        pigeon { host.cancelJob(job) }
        val error = failure { host.runJob(SESSION, handle, job, "count", json("""{"beats":3}""")) }
        assertEquals("cancelled", error.code)
        assertEquals("the call was cancelled", error.message)
        assertEquals(emptyMap<String, Any>(), error.details)
        assertEquals(0, asked.get())
    }

    @Test fun `a job cancelled after its last report ends as cancelled, in the bridge's words`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val gate = StandInEngine.latch("lastreport")
        val (job, call) = start(host, handle, "count", """{"beats":2,"latch":"lastreport"}""")
        gate.open(1)
        heard.awaitEvents { events -> events.any { it.done == 1L } }
        gate.open(2)
        heard.awaitEvents { events -> events.any { it.done == 2L } }
        // The engine waits once more before its answer: the cancel comes to a job that has reported everything and has not answered yet.
        pigeon { host.cancelJob(job) }
        val error = failure { call.await() }
        // The engine reads its cancel at a report, so this job ran to its end; the cancelled coroutine has no
        // answer to give for it.
        assertEquals("cancelled", error.code)
        assertEquals("the call was cancelled", error.message)
        assertEquals(emptyMap<String, Any>(), error.details)
    }

    @Test fun `a job cancelled while it ran ends as cancelled even when its engine answers it`() {
        val began = CompletableDeferred<Unit>()
        val finish = CompletableDeferred<Unit>()
        EngineRegistry.register("answers-a-cancelled-job") { _, _, _ ->
            object : BridgeEngine by StandInEngine() {
                // An engine that had finished the work when the cancel came: the call reads the cancel once more
                // as it ends and throws the finished answer away, so the cancellation reaches the bridge bare.
                override suspend fun job(
                    method: String,
                    params: String,
                    onProgress: ProgressHandler,
                ): String {
                    val answer =
                        withContext(NonCancellable) {
                            began.complete(Unit)
                            finish.await()
                            """{"finished":true}"""
                        }
                    if (!currentCoroutineContext().isActive) throw CancellationException()
                    return answer
                }
            }
        }
        val host = host(sender)
        val handle = pigeon { host.startEngine("answers-a-cancelled-job", options) }
        val (job, call) = start(host, handle, "export", "{}")
        runBlocking { began.await() }
        pigeon { host.cancelJob(job) }
        finish.complete(Unit)
        val error = failure { call.await() }
        assertEquals("cancelled", error.code)
        assertEquals("the call was cancelled", error.message)
        // A call that joins it is told the same.
        assertEquals("the call was cancelled", failure { host.awaitJob(SESSION, job) }.message)
    }

    @Test fun `a job answered after its cancel by an engine that keeps its answer is told as answered`() {
        val began = CompletableDeferred<Unit>()
        val finish = CompletableDeferred<Unit>()
        EngineRegistry.register("keeps-its-answer") { _, _, _ ->
            object : BridgeEngine by StandInEngine() {
                // A double that answers its finished work although the cancel was read before the answer
                // left, as an engine whose call keeps its answer rather than reading the cancel again
                // does: what reaches the bridge is a success after the cancel, and neither host nor
                // bridge is to choose between it and the cancel.
                override suspend fun job(
                    method: String,
                    params: String,
                    onProgress: ProgressHandler,
                ): String =
                    withContext(NonCancellable) {
                        began.complete(Unit)
                        finish.await()
                        """{"finished":true}"""
                    }
            }
        }
        val host = host(sender)
        val handle = pigeon { host.startEngine("keeps-its-answer", options) }
        val (job, call) = start(host, handle, "export", "{}")
        runBlocking { began.await() }
        // The cancel first, wholly: the job is stopped, and only then does the answer come.
        pigeon { host.cancelJob(job) }
        finish.complete(Unit)
        assertEquals("""{"finished":true}""", text(runBlocking { call.await() }))
        // A call that joins it is told the same.
        assertEquals("""{"finished":true}""", text(pigeon { host.awaitJob(SESSION, job) }))
    }

    @Test fun `a cancel that comes after a job has ended leaves it its answer`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (job, call) = start(host, handle, "count", """{"beats":1}""")
        assertEquals("""{"counted":1}""", text(runBlocking { call.await() }))
        pigeon { host.cancelJob(job) }
        // The job is still held, since nobody said its answer was heard: the cancel changed nothing of it.
        assertEquals("""{"counted":1}""", text(pigeon { host.awaitJob(SESSION, job) }))
    }

    @Test fun `cancelling a job that has ended, or that never was, changes nothing`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (job, call) = start(host, handle, "count", """{"beats":1}""")
        assertEquals("""{"counted":1}""", text(runBlocking { call.await() }))
        pigeon { host.cancelJob(job) }
        pigeon { host.cancelJob(424_242) }
        assertEquals("unknown-job", failure { host.runJob(SESSION, handle, 424_242, "count", json("{}")) }.code)
    }

    @Test fun `a word that a task of the system holds a job is answered, and changes nothing`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val job = pigeon { host.reserveJob() }

        fun say() {
            pigeon { host.sayJobSystemHeld(job, true) }
            pigeon { host.sayJobSystemHeld(job, false) }
        }
        say()
        val params = json("""{"beats":2,"latch":"systemheld"}""")
        val call = onTheHostsDispatcher { host.runJob(SESSION, handle, job, "count", params, true) }
        say()
        assertEquals(listOf(job), pigeon { host.listJobs() }.map { it.job })
        StandInEngine.latch("systemheld").open(3)
        assertEquals("""{"counted":2}""", text(runBlocking { call.await() }))
        say()
        assertEquals("""{"counted":2}""", text(pigeon { host.awaitJob(SESSION, job) }))
        pigeon { host.sayJobSystemHeld(424_242, true) }
        assertEquals("unknown-job", failure { host.awaitJob(SESSION, 424_242) }.code)
    }

    // ---- after a restart of Dart

    @Test fun `a running job is listed, and a call that joins it gets its answer too`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (job, call) = start(host, handle, "count", """{"beats":4,"latch":"listed"}""")
        // A hot restart replaces Dart's objects, not the host: the next Dart asks what is held, and joins it.
        // The job waits at its gate, so it is a running job when the test lists it.
        val listed = pigeon { host.listJobs() }.single()
        assertEquals(job, listed.job)
        assertEquals(handle, listed.handle)
        assertEquals("count", listed.method)
        StandInEngine.latch("listed").open(5)
        assertEquals("""{"counted":4}""", text(pigeon { host.awaitJob(SESSION, job) }))
        assertEquals("""{"counted":4}""", text(runBlocking { call.await() }))
    }

    @Test fun `a job that has ended is held, listed and answered until Dart says it heard its answer`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (job, call) = start(host, handle, "count", """{"beats":1}""")
        val (refused, refusal) = start(host, handle, "count", """{"beats":1,"fail":{"kind":"io"}}""")
        // The Dart that started them restarted, and never took the answers of their own calls.
        runBlocking { call.join() }
        runBlocking { refusal.join() }
        assertEquals(listOf(job, refused), pigeon { host.listJobs() }.map { it.job })
        assertEquals("""{"counted":1}""", text(pigeon { host.awaitJob(SESSION, job) }))
        assertEquals("""{"counted":1}""", text(pigeon { host.awaitJob(SESSION, job) }))
        assertEquals("io", failure { host.awaitJob(SESSION, refused) }.code)
        pigeon { host.forgetJob(job) }
        assertEquals(listOf(refused), pigeon { host.listJobs() }.map { it.job })
        val gone = failure { host.awaitJob(SESSION, job) }
        assertEquals("unknown-job", gone.code)
        assertEquals("no job is held under id $job", gone.message)
        pigeon { host.forgetJob(refused) }
        pigeon { host.forgetJob(refused) }
        assertEquals(emptyList<Long>(), pigeon { host.listJobs() }.map { it.job })
    }

    @Test fun `a job still running is not let go of when Dart says it heard it`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (job, call) = start(host, handle, "count", """{"beats":3,"latch":"letgo"}""")
        // The job waits at its gate, so it is still running when Dart says it heard an answer it has not given.
        pigeon { host.forgetJob(job) }
        assertEquals(listOf(job), pigeon { host.listJobs() }.map { it.job })
        StandInEngine.latch("letgo").open(4)
        assertEquals("""{"counted":3}""", text(pigeon { host.awaitJob(SESSION, job) }))
        runBlocking { call.join() }
    }

    @Test fun `the answers of the sixteen newest jobs that ended unheard are kept, and no more`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val ended =
            List(18) {
                val (job, call) = start(host, handle, "count", """{"beats":1}""")
                runBlocking { call.join() }
                job
            }
        assertEquals(ended.drop(2), pigeon { host.listJobs() }.map { it.job })
        assertEquals("unknown-job", failure { host.awaitJob(SESSION, ended[1]) }.code)
        assertEquals("""{"counted":1}""", text(pigeon { host.awaitJob(SESSION, ended[2]) }))
    }

    @Test fun `an engine that is shut down takes the answers of its jobs with it, and no other engine's`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val other = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (job, call) = start(host, handle, "count", """{"beats":1}""")
        val (kept, keptCall) = start(host, other, "count", """{"beats":1}""")
        runBlocking { call.join() }
        runBlocking { keptCall.join() }
        // A job the shutdown itself ends is not held either: its engine is gone when it ends.
        val (running, stopped) = start(host, handle, "count", """{"beats":1000,"latch":"ending"}""")
        // The engine waits at a gate: ending the engine wakes it there, as an end between beats does.
        pigeon { host.shutDown(handle) }
        assertEquals("cancelled", failure { stopped.await() }.code)
        assertEquals(listOf(kept), pigeon { host.listJobs() }.map { it.job })
        assertEquals("unknown-job", failure { host.awaitJob(SESSION, job) }.code)
    }

    @Test fun `a job that is only reserved is not listed, and cannot be joined`() {
        val host = host(sender)
        val job = pigeon { host.reserveJob() }
        assertEquals(emptyList<Long>(), pigeon { host.listJobs() }.map { it.job })
        assertEquals("no job is held under id $job", failure { host.awaitJob(SESSION, job) }.message)
    }

    @Test fun `a job that fails answers every call that joined it with the same refusal`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val gate = StandInEngine.latch("joinedfail")
        val (job, call) = start(host, handle, "count", """{"beats":2,"latch":"joinedfail","fail":{"kind":"gpu"}}""")
        // The job waits at its gate: the joined call finds it running, and every caller is told the same refusal.
        val joined = join(host, job)
        gate.open(3)
        assertEquals("gpu", failure { joined.await() }.code)
        assertEquals("gpu", failure { call.await() }.code)
    }

    @Test fun `a job goes on reporting to the sink a restarted Dart listens with`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val gate = StandInEngine.latch("restarted")
        val (_, call) = start(host, handle, "count", """{"beats":6,"latch":"restarted"}""")
        gate.open(1)
        heard.awaitEvents { it.isNotEmpty() }
        // Nobody listens while Dart restarts; then the new Dart does.
        sender.onCancel(null)
        val again = RecordingSink<JobEventMessage>()
        sender.onListen(null, again.sink)
        // The reports that come after the restart are the new sink's, each opened by the test and waited for.
        gate.open(2)
        again.awaitEvents { it.isNotEmpty() }
        gate.open(7)
        runBlocking { call.await() }
        main.settle()
        assertTrue("the new sink heard nothing", again.events.isNotEmpty())
        assertEquals(again.events.sortedBy { it.done }, again.events.toList())
        assertTrue(again.events.first().done > heard.events.last().done)
    }

    // ---- the sender

    @Test fun `every event is sent on the main thread, whichever thread the engine reports on`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val gate = StandInEngine.latch("threads")
        val (_, call) = start(host, handle, "count", """{"beats":5,"latch":"threads"}""")
        // Each report has its event sent, on the main thread, before the test opens the next one: all five arrive.
        for (beat in 1..5) {
            gate.open(beat)
            heard.awaitEvents { it.size >= beat }
        }
        gate.open(6)
        runBlocking { call.await() }
        main.settle()
        assertEquals(5, heard.events.size)
        assertEquals(setOf(MAIN_STAND_IN), heard.threads.toSet())
        assertNotEquals(STAND_IN_THREAD, MAIN_STAND_IN)
    }

    @Test fun `a job gets one event every 16 ms, and the newest report replaces one that waits`() {
        val time = ManualMain()
        val one = JobEventSender(time) { time.now }
        one.onListen(null, heard.sink)

        fun report(done: Long) = JobEventMessage(7, done, 100, null)
        one.follow(7)
        one.post(report(1))
        time.advance()
        assertEquals(listOf(report(1)), heard.events)
        // Four more within the interval: one send is posted for them, for when the interval is over.
        time.advance(5)
        (2L..5L).forEach { one.post(report(it)) }
        time.advance(10)
        assertEquals(listOf(report(1)), heard.events)
        time.advance(1)
        assertEquals(listOf(report(1), report(5)), heard.events)
        // After a quiet interval a report goes at once.
        time.advance(16)
        one.post(report(6))
        time.advance()
        assertEquals(listOf(report(1), report(5), report(6)), heard.events)
        assertEquals(listOf(0L, 11L, 0L), time.delays)
    }

    @Test fun `each job keeps its own interval`() {
        val time = ManualMain()
        val one = JobEventSender(time) { time.now }
        one.onListen(null, heard.sink)
        one.follow(1)
        one.follow(2)
        one.post(JobEventMessage(1, 1, 9, null))
        one.post(JobEventMessage(2, 1, 9, null))
        time.advance()
        assertEquals(listOf(1L, 2L), heard.events.map { it.job })
    }

    @Test fun `a hundred reports at once are one event, and nothing is sent once the job has ended`() {
        val time = ManualMain()
        val one = JobEventSender(time) { time.now }
        one.onListen(null, heard.sink)
        val host = host(one)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (_, call) = start(host, handle, "count", """{"beats":100}""")
        assertEquals("""{"counted":100}""", text(runBlocking { call.await() }))
        // The first report's send was posted, and the other ninety-nine replaced one another behind it; the job
        // ended before the main thread ran any of it, so its answer is all Dart hears.
        assertEquals(listOf(0L), time.delays)
        time.advance(100)
        assertEquals(emptyList<JobEventMessage>(), heard.events)
    }

    @Test fun `an event with nobody listening is dropped`() {
        val time = ManualMain()
        val one = JobEventSender(time) { time.now }
        one.follow(1)
        one.post(JobEventMessage(1, 1, 9, null))
        time.advance()
        one.onListen(null, heard.sink)
        one.post(JobEventMessage(1, 2, 9, null))
        time.advance(16)
        one.onCancel(null)
        one.post(JobEventMessage(1, 3, 9, null))
        time.advance(16)
        assertEquals(listOf(2L), heard.events.map { it.done })
    }

    @Test fun `a report for a job that has not begun, or that has ended, is dropped and nothing is kept for it`() {
        val time = ManualMain()
        val one = JobEventSender(time) { time.now }
        one.onListen(null, heard.sink)
        one.post(JobEventMessage(1, 1, 9, null))
        one.follow(1)
        one.post(JobEventMessage(1, 2, 9, null))
        time.advance()
        one.forget(1)
        // An engine that goes on reporting after its job's call has answered.
        one.post(JobEventMessage(1, 3, 9, null))
        time.advance(100)
        assertEquals(listOf(2L), heard.events.map { it.done })
        assertEquals(listOf(0L), time.delays)
    }

    // ---- the moment a cancel meets a job's end

    /** What the callers of a job were told, by how its cancel and its end met: all the jobs of one kind of meeting. */
    private class Met(
        val cancelFirst: Set<String>,
        val endFirst: Set<String>,
        val together: Set<String>,
    )

    /**
     * Sets a cancel against the end of a job, [rounds] times: the cancel first, the end first, and both at once.
     * The engine under [noun] ends each job with [ending] when the test says so, whatever was cancelled meanwhile:
     * the work was done when the cancel was read, and the call reads the cancel once more as it ends, so a
     * finished answer after it is thrown away. Fails unless every caller of one job is told the same.
     */
    private fun met(
        noun: String,
        rounds: Int,
        ending: suspend () -> String,
    ): Met {
        var began = CompletableDeferred<Unit>()
        var finish = CompletableDeferred<Unit>()
        EngineRegistry.register(noun) { _, _, _ ->
            object : BridgeEngine by StandInEngine() {
                override suspend fun job(
                    method: String,
                    params: String,
                    onProgress: ProgressHandler,
                ): String {
                    val (reached, word) = began to finish
                    withContext(NonCancellable) {
                        reached.complete(Unit)
                        word.await()
                    }
                    val answer = ending()
                    // As the parent's call does: as it ends it reads the cancel once more, and a finished answer
                    // that reaches it after that read is thrown away.
                    if (!currentCoroutineContext().isActive) throw CancellationException()
                    return answer
                }
            }
        }
        val host = host(sender)
        val handle = pigeon { host.startEngine(noun, options) }

        fun outcome(answer: suspend () -> ReplyMessage): String =
            try {
                text(pigeon(answer))
            } catch (refused: FlutterError) {
                "${refused.code}: ${refused.message}"
            }
        val told = List(3) { HashSet<String>() }
        repeat(rounds) { round ->
            began = CompletableDeferred()
            finish = CompletableDeferred()
            val (job, call) = start(host, handle, "export", "{}")
            runBlocking { began.await() }
            val joined = join(host, job)
            when (round % 3) {
                // The cancel first, wholly; then the engine's end.
                0 -> {
                    pigeon { host.cancelJob(job) }
                    finish.complete(Unit)
                }
                // The engine's end first, until the job has ended; then the cancel.
                1 -> {
                    finish.complete(Unit)
                    runBlocking { call.join() }
                    pigeon { host.cancelJob(job) }
                }
                // Both at once, from two threads.
                else -> {
                    val go = CyclicBarrier(2)
                    val canceller =
                        thread {
                            go.await()
                            pigeon { host.cancelJob(job) }
                        }
                    go.await()
                    finish.complete(Unit)
                    canceller.join()
                }
            }
            val first = outcome { call.await() }
            // The call that ran the job, the call that joined it while it ran, a call that asks afterwards, and one
            // that asks after another cancel: all four are told the same.
            assertEquals(first, outcome { joined.await() })
            assertEquals(first, outcome { host.awaitJob(SESSION, job) })
            pigeon { host.cancelJob(job) }
            assertEquals(first, outcome { host.awaitJob(SESSION, job) })
            told[round % 3].add(first)
            pigeon { host.forgetJob(job) }
        }
        return Met(told[0], told[1], told[2])
    }

    @Test fun `a cancel that meets a job's end gives every caller one outcome`() {
        val finished = """{"finished":true}"""
        val cancelled = "cancelled: the call was cancelled"
        val met = met("ends-on-a-word", 150) { finished }
        assertEquals(setOf(cancelled), met.cancelFirst)
        assertEquals(setOf(finished), met.endFirst)
        assertTrue("a cancel and an answer at once ended as ${met.together}", (met.together - setOf(finished, cancelled)).isEmpty())
    }

    @Test fun `what an engine failed a job with stands over a cancel, whichever came first`() {
        val failed = "io: io: the disk is full"
        val met =
            met("fails-on-a-word", 90) {
                // As the parent's call ends a job its engine failed: a coroutine that was cancelled is told so as
                // its cancellation, with the engine's failure as the cause, and any other is told the failure.
                val failure = IoException("the disk is full", "io: the disk is full")
                if (!currentCoroutineContext().isActive) throw CancellationException(failure.message, failure)
                throw failure
            }
        // A failure is no answer for a cancel to take the place of: the app is told what went wrong, and never
        // one thing or the other by which came first.
        assertEquals(setOf(failed), met.cancelFirst)
        assertEquals(setOf(failed), met.endFirst)
        assertEquals(setOf(failed), met.together)
    }

    // ---- answers nobody has heard

    @Test fun `a job older than sixteen answers that ended unheard is not held after its end, and its callers are still answered`() {
        val finish = CompletableDeferred<Unit>()
        EngineRegistry.register("one-long-job") { _, _, _ ->
            val standIn = StandInEngine()
            object : BridgeEngine by standIn {
                override suspend fun job(
                    method: String,
                    params: String,
                    onProgress: ProgressHandler,
                ): String {
                    if (method != "long") return standIn.job(method, params, onProgress)
                    finish.await()
                    return """{"long":true}"""
                }
            }
        }
        val host = host(sender)
        val handle = pigeon { host.startEngine("one-long-job", options) }
        val (long, longCall) = start(host, handle, "long", "{}")
        val short =
            List(17) {
                val (job, call) = start(host, handle, "echo", "{}")
                runBlocking { call.join() }
                job
            }
        // While it runs it is held, whatever ended after it began: the bound is on answers nobody has heard.
        assertEquals(listOf(long) + short.drop(1), pigeon { host.listJobs() }.map { it.job })
        val joined = join(host, long)
        finish.complete(Unit)
        // The call that ran it and the call that had joined it are answered.
        assertEquals("""{"long":true}""", text(runBlocking { longCall.await() }))
        assertEquals("""{"long":true}""", text(runBlocking { joined.await() }))
        // It is the oldest of seventeen unheard answers now, so it is the one let go.
        assertEquals(short.drop(1), pigeon { host.listJobs() }.map { it.job })
        assertEquals("no job is held under id $long", failure { host.awaitJob(SESSION, long) }.message)
    }

    @Test fun `an answer nobody ever says it heard is kept through any number of answers that are heard`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val (dropped, droppedCall) = start(host, handle, "echo", """{"never":"forgotten"}""")
        runBlocking { droppedCall.join() }
        repeat(40) {
            val (job, call) = start(host, handle, "echo", "{}")
            runBlocking { call.join() }
            pigeon { host.forgetJob(job) }
        }
        assertEquals(listOf(dropped), pigeon { host.listJobs() }.map { it.job })
        assertEquals("""{"never":"forgotten"}""", text(pigeon { host.awaitJob(SESSION, dropped) }))
        // Asked for and still not said to be heard: it stays, until its engine ends.
        assertEquals(listOf(dropped), pigeon { host.listJobs() }.map { it.job })
        pigeon { host.shutDown(handle) }
        assertEquals(emptyList<Long>(), pigeon { host.listJobs() }.map { it.job })
    }

    @Test fun `saying a job was heard that never was, or that is only reserved, changes nothing`() {
        val host = host(sender)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.forgetJob(535_353) }
        val reserved = pigeon { host.reserveJob() }
        pigeon { host.forgetJob(reserved) }
        // The reservation stands: the job runs under it.
        assertEquals("{}", text(pigeon { host.runJob(SESSION, handle, reserved, "echo", json("{}")) }))
        assertEquals("unknown-job", failure { host.runJob(SESSION, handle, 535_353, "echo", json("{}")) }.code)
    }

    // ---- the sender's window, through a job

    @Test fun `an engine that reports after its job has answered sends nothing, and the next job's first report goes at once`() {
        val time = ManualMain()
        val one = JobEventSender(time) { time.now }
        one.onListen(null, heard.sink)
        var late: ProgressHandler? = null
        EngineRegistry.register("reports-late") { _, _, _ ->
            val standIn = StandInEngine()
            object : BridgeEngine by standIn {
                override suspend fun job(
                    method: String,
                    params: String,
                    onProgress: ProgressHandler,
                ): String {
                    if (method != "keeps-reporting") return standIn.job(method, params, onProgress)
                    late = onProgress
                    return "{}"
                }
            }
        }
        val host = host(one)
        val handle = pigeon { host.startEngine("reports-late", options) }
        val (_, call) = start(host, handle, "keeps-reporting", "{}")
        assertEquals("{}", text(runBlocking { call.await() }))
        // The engine goes on reporting for a job that has answered: nothing is posted, so nothing is sent.
        late!!(1u, 2u, null)
        late(2u, 2u, null)
        time.advance(100)
        assertEquals(emptyList<Long>(), time.delays)
        assertEquals(emptyList<JobEventMessage>(), heard.events)
        // Nothing of it is left behind either: the next job's first report waits for nothing.
        val (next, nextCall) = start(host, handle, "count", """{"beats":1,"latch":"fresh"}""")
        StandInEngine.latch("fresh").open(1)
        time.awaitPosts(1)
        time.advance()
        assertEquals(listOf(JobEventMessage(next, 1, 1, null)), heard.events)
        assertEquals(listOf(0L), time.delays)
        // The job waits at its gate until the test has read the event it just sent.
        StandInEngine.latch("fresh").open(2)
        runBlocking { nextCall.await() }
    }

    // ---- an engine whose plugin gave it no job

    @Test fun `a job refused as unsupported ends as any job does, held until Dart says it heard, its id used up`() {
        EngineRegistry.register("no-jobs-held") { _, _, _ -> FirstFourOnly() }
        val host = host(sender)
        val handle = pigeon { host.startEngine("no-jobs-held", options) }
        val job = pigeon { host.reserveJob() }
        assertEquals("unsupported", failure { host.runJob(SESSION, handle, job, "export", json("{}")) }.code)
        // It began and ended at the refusal: it is an answer nobody has heard, as any job's is, until Dart says so.
        assertEquals(listOf(job), pigeon { host.listJobs() }.map { it.job })
        assertEquals("this engine's plugin offers no jobs", failure { host.awaitJob(SESSION, job) }.message)
        pigeon { host.forgetJob(job) }
        assertEquals(emptyList<Long>(), pigeon { host.listJobs() }.map { it.job })
        assertEquals("no job is reserved under id $job", failure { host.runJob(SESSION, handle, job, "export", json("{}")) }.message)
    }

    @Test fun `a job on an engine whose plugin offers none is refused as unsupported`() {
        EngineRegistry.register("no-jobs") { _, _, _ -> FirstFourOnly() }
        val host = host(sender)
        val handle = pigeon { host.startEngine("no-jobs", options) }
        val job = pigeon { host.reserveJob() }
        val error = failure { host.runJob(SESSION, handle, job, "export", json("{}")) }
        assertEquals("unsupported", error.code)
        assertEquals("this engine's plugin offers no jobs", error.message)
        assertEquals(mapOf("detail" to "this engine's plugin offers no jobs"), error.details)
    }
}
