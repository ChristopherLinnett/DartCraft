package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.Folders
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.CraftBridgeApi
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.EngineReply
import io.github.christopherlinnett.dartcraft.FoldersMessage
import io.github.christopherlinnett.dartcraft.FrameFormatMessage
import io.github.christopherlinnett.dartcraft.PreviewEventSender
import io.github.christopherlinnett.dartcraft.PreviewHost
import io.github.christopherlinnett.dartcraft.PreviewPlayMessage
import io.github.christopherlinnett.dartcraft.PreviewSizeMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.system.measureTimeMillis

/** What crosses the bridge's native side, its engines and its threads, with the stand-in engine. */
class BridgeHostTest : HostTesting() {
    // ---- what crosses

    @Test fun `any method crosses as UTF-8 JSON both ways`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val reply = pigeon { host.request(SESSION, handle, "echo", json("""{"é":[1,"ü"]}""")) }
        assertEquals("""{"é":[1,"ü"]}""", reply.text())
    }

    @Test fun `an mcp line crosses as UTF-8 and a line with no answer is null`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        assertEquals("re:é", pigeon { host.mcp(SESSION, handle, json("é")) }!!.text())
        assertNull(pigeon { host.mcp(SESSION, handle, json("")) })
    }

    @Test fun `recovery carries every part of the report`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val report = pigeon { host.recovery(SESSION, handle) }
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
        for (kind in listOf("invalidParams", "notFound", "unsupported", "io", "gpu", "internal", "busy")) {
            val error = failure { host.request(SESSION, handle, "fail", json("""{"kind":"$kind","detail":"the detail"}""")) }
            assertEquals(kind, error.code)
            assertEquals("$kind: the detail", error.message)
            assertEquals(mapOf("detail" to "the detail"), error.details)
        }
        val cancelled = failure { host.request(SESSION, handle, "fail", json("""{"kind":"cancelled"}""")) }
        assertEquals("cancelled", cancelled.code)
        assertEquals("cancelled: the detail", cancelled.message)
        assertEquals(emptyMap<String, Any>(), cancelled.details)
    }

    @Test fun `a failed command carries its command and its step`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val withStep = failure { host.request(SESSION, handle, "fail", json("""{"kind":"commandFailed","command":"c.d","step":3}""")) }
        assertEquals("commandFailed", withStep.code)
        assertEquals(mapOf("detail" to "the detail", "command" to "c.d", "step" to 3L), withStep.details)
        val noStep = failure { host.request(SESSION, handle, "fail", json("""{"kind":"commandFailed","command":"c.d"}""")) }
        assertEquals(mapOf("detail" to "the detail", "command" to "c.d"), noStep.details)
    }

    @Test fun `a failure that is no refusal of the parent is the internal kind in its own words`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val error = failure { host.request(SESSION, handle, "fail", json("""{"kind":"nothing-like-it"}""")) }
        assertEquals("internal", error.code)
        assertTrue(error.message!!.startsWith("the native side failed: "))
        assertEquals(mapOf("detail" to error.message), error.details)
    }

    // ---- the folders the platform answers for itself

    @Test fun `the call answers the folders the host resolves, whole`() {
        assertEquals(
            FoldersMessage("/c", null, "/c/config", "/c/cache", "/c/models", "/c/staged", null, emptyList()),
            pigeon { host().appDefaultFolders() },
        )
    }

    @Test fun `the call answers another host's own folders, not this one's fixture`() {
        val elsewhere =
            Folders("/z", "/z/bundle", "/z/config", "/z/cache", "/z/models", "/z/staged", "/z/plugins", listOf("/z/font"))
        val host = host(defaultFolders = { elsewhere })
        assertEquals(
            FoldersMessage("/z", "/z/bundle", "/z/config", "/z/cache", "/z/models", "/z/staged", "/z/plugins", listOf("/z/font")),
            pigeon { host.appDefaultFolders() },
        )
    }

    @Test fun `a start naming no folders reads the one resolver the call answers`() {
        val elsewhere =
            Folders("/z", null, "/z/config", "/z/cache", "/z/models", "/z/staged", "/z/plugins", listOf("/z/font"))
        val host = host(defaultFolders = { elsewhere })
        val answered = pigeon { host.appDefaultFolders() }
        assertEquals(
            FoldersMessage("/z", null, "/z/config", "/z/cache", "/z/models", "/z/staged", "/z/plugins", listOf("/z/font")),
            answered,
        )
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        val where = JSONObject(pigeon { host.request(SESSION, handle, "startFolders", json("{}")) }.text())
        assertEquals("/z", where.getString("container"))
        assertTrue(where.isNull("bundle"))
        assertEquals("/z/config", where.getString("config"))
        assertEquals("/z/cache", where.getString("cache"))
        assertEquals("/z/models", where.getString("models"))
        assertEquals("/z/staged", where.getString("staged"))
        assertEquals("/z/plugins", where.getString("plugins"))
        assertEquals(1, where.getJSONArray("fonts").length())
        assertEquals("/z/font", where.getJSONArray("fonts").getString(0))
    }

    @Test fun `the call makes no folder of what it answers`() {
        val room = Files.createTempDirectory("default-folders").toFile()
        try {
            val nowhere =
                Folders(room.path, null, "${room.path}/config", "${room.path}/cache", "${room.path}/models", "${room.path}/staged", null, emptyList())
            val host = host(defaultFolders = { nowhere })
            assertEquals(nowhere.container, pigeon { host.appDefaultFolders() }.container)
            assertTrue(room.list().orEmpty().isEmpty())
        } finally {
            room.deleteRecursively()
        }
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
        val error = failure { host.request(SESSION, 404, "echo", json("{}")) }
        assertEquals("not-started", error.code)
        assertEquals("no engine is running under handle 404", error.message)
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        pigeon { host.shutDown(handle) }
        assertEquals("not-started", failure { host.request(SESSION, handle, "echo", json("{}")) }.code)
        // The parent's engine answers a second shut down with success, and so does the bridge for an engine it ended.
        pigeon { host.shutDown(handle) }
    }

    @Test fun `a host asked again after a restart of Dart finds its engines under the same handles`() {
        val host = host()
        val handle = pigeon { host.startEngine(STAND_IN_NOUN, options) }
        // A hot restart replaces Dart's objects, not the host: the next Dart asks what is running.
        val found = pigeon { host.runningEngines() }.single()
        assertEquals(handle, found.handle)
        assertEquals(STAND_IN_NOUN, found.noun)
        assertEquals("{}", pigeon { host.request(SESSION, found.handle, "echo", json("{}")) }.text())
    }

    @Test fun `two Flutter engines in one process each end only their own engines when they detach`() {
        val first = host()
        val second = host()
        val ofFirst = pigeon { first.startEngine(STAND_IN_NOUN, options) }
        val ofSecond = pigeon { second.startEngine(STAND_IN_NOUN, options) }
        assertNotEquals(ofFirst, ofSecond)
        runBlocking { first.detach().join() }
        assertEquals("not-started", failure { first.request(SESSION, ofFirst, "echo", json("{}")) }.code)
        assertEquals("{}", pigeon { second.request(SESSION, ofSecond, "echo", json("{}")) }.text())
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
        val made = CopyOnWriteArrayList<StandInEngine>()
        EngineRegistry.register("threads") { _, _, _ ->
            startedOn.add(Thread.currentThread().name)
            StandInEngine().also(made::add)
        }
        // A frame is copied into memory of the test's own: a JVM has no C memory to copy into. A preview has a texture,
        // a main thread and a pacer of the test's own.
        val pacers = ManualPacers()
        val main = StandInMain()
        val host =
            host(
                memory = CountingMemory(),
                previews = PreviewHost(FakeSurfaces(), PreviewEventSender(main), main, pacers, null, { System.nanoTime() }, RecordingTrace()),
            )
        // Every worker of the default dispatcher is held, so that a body it dispatched would not run: a thread's name
        // does not tell its workers from the IO dispatcher's, and a body that calls the engine from no coroutine of
        // its own, as a preview's do, leaves the engine no dispatcher to read. A held worker waits and does no work.
        val free = CountDownLatch(1)
        val holding = Runtime.getRuntime().availableProcessors().coerceAtLeast(2)
        val held = CountDownLatch(holding)
        repeat(holding) {
            CoroutineScope(Dispatchers.Default).launch {
                held.countDown()
                free.await()
            }
        }
        val late = CopyOnWriteArrayList<String>()
        val watchdog = Executors.newSingleThreadScheduledExecutor()
        try {
            assertTrue("the default dispatcher's workers are not all held", held.await(WAIT_SECONDS, TimeUnit.SECONDS))
            val starved = CoroutineScope(Dispatchers.Default).async {}
            Thread.sleep(STARVED_MILLIS)
            assertFalse("the default dispatcher has a worker free", starved.isCompleted)
            // Each method, called as Pigeon calls it, and the thread its answer came back on: under Pigeon's
            // unconfined dispatcher that is the thread the body ended on, which sends the reply.
            val answeredOn = LinkedHashMap<String, String>()

            fun <T> watched(
                method: String,
                call: suspend () -> T,
            ): T {
                // A body the default dispatcher holds is let go after a while, so that the test ends and says which.
                val giveUp =
                    watchdog.schedule({
                        late.add(method)
                        free.countDown()
                    }, WAIT_SECONDS, TimeUnit.SECONDS)
                return pigeon {
                    val answer = call()
                    answeredOn[method] = Thread.currentThread().name
                    answer
                }.also { giveUp.cancel(false) }
            }
            watched("beginSession") { host.beginSession() }
            watched("appDefaultFolders") { host.appDefaultFolders() }
            val handle = watched("startEngine") { host.startEngine("threads", options) }
            watched("boundTaskWords") { host.boundTaskWords(1, 1) }
            watched("runningEngines") { host.runningEngines() }
            watched("request") { host.request(SESSION, handle, "echo", json("{}")) }
            watched("mcp") { host.mcp(SESSION, handle, json("line")) }
            watched("recovery") { host.recovery(SESSION, handle) }
            // A job that reports nothing, so that nothing is posted to a main thread a JVM has none of.
            val job = watched("reserveJob") { host.reserveJob() }
            watched("runJob") { host.runJob(SESSION, handle, job, "echo", json("{}")) }
            watched("listJobs") { host.listJobs() }
            watched("awaitJob") { host.awaitJob(SESSION, job) }
            watched("cancelJob") { host.cancelJob(job) }
            watched("sayJobSystemHeld") { host.sayJobSystemHeld(job, true) }
            watched("forgetJob") { host.forgetJob(job) }
            watched("frame") { host.frame(SESSION, handle, json("""{"width":2,"height":2}"""), FrameFormatMessage.BGRA8PREMULTIPLIED) }
            // A preview draws from an engine of its own, so that the calls above are counted exactly.
            val previewed = pigeon { host.startEngine("threads", options) }
            val preview = watched("createPreview") { host.createPreview(1, previewed, PreviewSizeMessage(2, 2)) }.preview
            watched("showPreview") { host.showPreview(preview, 1, json("{}"), 0.0) }
            // A play answers once its first frame is drawn, which the pacer's first vsync chooses.
            val vsync = thread(start = false) {
                while (pacers.started.isEmpty()) Thread.sleep(1)
                pacers.vsync(1)
            }
            vsync.start()
            watched("playPreview") { host.playPreview(preview, 2, json("{}"), PreviewPlayMessage(0.0, 30.0, 1.0, null, false, true)) }
            watched("stopPlay") { host.stopPlay(preview, 2) }
            watched("stopPreview") { host.stopPreview(preview, 3) }
            watched("awaitPlayEnd") { host.awaitPlayEnd(preview, 2) }
            watched("shownPreview") { host.shownPreview(preview) }
            watched("sizePreview") { host.sizePreview(preview, PreviewSizeMessage(4, 4)) }
            watched("endPreview") { host.endPreview(preview) }
            watched("shutDown") { host.shutDown(handle) }
            assertEquals("bodies that waited for the default dispatcher", emptyList<String>(), late.toList())
            // A method the bridge gains is held to the rule here before this test can pass again.
            assertEquals(
                CraftBridgeApi::class.java.declaredMethods.filterNot { it.isSynthetic }.map { it.name }.toSet(),
                answeredOn.keys,
            )
            // The two starts, then the engine's seven calls (its start reads `recovery` once, to keep the answer): where
            // each was entered is where its body ran.
            assertEquals(2, startedOn.size)
            val (engine, drawn) = made
            assertEquals(ENGINE_CALLS, engine.enteredOn.size)
            // The five calls that can suspend say what dispatched them, and it is the IO dispatcher itself: a thread's
            // name does not tell it from the default dispatcher, whose threads are the same ones.
            assertEquals(List<Any?>(ENGINE_CALLS - 2) { Dispatchers.IO }, engine.dispatchedBy.toList())
            // The two calls each frame of a preview makes of its engine, from the preview's own workers.
            assertTrue(drawn.enteredOn.size >= 2 * FRAME_CALLS)
            assertTrue(drawn.dispatchedBy.all { it === Dispatchers.IO })
            // An IO worker is neither the caller's thread nor the engine's, and how its name begins is the one thing
            // that tells it: a thread running a coroutine carries the coroutine's number after its own name in a test
            // run, so no name read here equals the caller's or the engine's, whichever of them it is.
            for ((what, thread) in answeredOn.entries.map { "the answer of ${it.key}" to it.value } +
                startedOn.map { "the start" to it } + (engine.enteredOn + drawn.enteredOn).map { "a call of the engine" to it }) {
                assertTrue("$what was on $thread, which is no IO worker", thread.startsWith(ioWorkerName))
            }
        } finally {
            free.countDown()
            watchdog.shutdownNow()
        }
    }

    @Test fun `a reply is read or encoded on neither the engine's thread nor the caller's`() {
        val encodedOn = CopyOnWriteArrayList<String>()
        val host =
            host {
                encodedOn.add(Thread.currentThread().name)
                it.toByteArray(Charsets.UTF_8)
            }
        val handle = pigeon { host.startEngine(WATCHED_NOUN, options) }
        pigeon { host.request(SESSION, handle, "echo", json("{}")) }
        pigeon { host.mcp(SESSION, handle, json("line")) }
        // A request's reply is read out of the engine's, and an mcp line's, which is text, is encoded.
        val readOn = WatchedEngine.newest!!.replies.single().readOn
        assertEquals(1, readOn.size)
        assertEquals(1, encodedOn.size)
        // Held by how an IO worker's name begins, as in the test above: the engine's thread and the caller's are
        // none.
        for (name in readOn + encodedOn) {
            assertTrue("a reply was read or encoded on $name, which is no IO worker", name.startsWith(ioWorkerName))
        }
    }

    @Test fun `a 1 KB call answers at once while a 10 MB reply is being read`() {
        // The bytes of a 10 MB reply take the acceptance phone about ten milliseconds and this machine's JVM fewer,
        // so a call that waits behind them still answers within the 50 ms allowed here. The reading is slowed until
        // the wait cannot be missed on any machine, as a larger or a costlier reply would make it.
        EngineRegistry.register("slow-reads") { _, _, _ ->
            val inner = StandInEngine()
            object : BridgeEngine by inner {
                override suspend fun request(
                    method: String,
                    params: String,
                ): EngineReply {
                    val reply = inner.request(method, params)
                    if (reply.size <= 1_000_000) return reply
                    return object : EngineReply by reply {
                        override fun read(
                            offset: Long,
                            into: ByteArray,
                            length: Int,
                        ) {
                            if (offset == 0L) Thread.sleep(300)
                            reply.read(offset, into, length)
                        }
                    }
                }
            }
        }
        val host = host()
        val handle = pigeon { host.startEngine("slow-reads", options) }
        // The 10 MB reply is made on the engine's thread once, so what follows costs the engine nothing.
        pigeon { host.request(SESSION, handle, "big", json("""{"bytes":10000000}""")) }
        val small = json("""{"s":"${"y".repeat(1000)}"}""")
        var answeredIn = Long.MAX_VALUE
        repeat(5) {
            runBlocking(Dispatchers.Unconfined) {
                val large = async(start = CoroutineStart.UNDISPATCHED) { host.request(SESSION, handle, "big", json("""{"bytes":10000000}""")) }
                val elapsed = measureTimeMillis { host.request(SESSION, handle, "echo", small) }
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
                        .map { async(start = CoroutineStart.UNDISPATCHED) { host.request(SESSION, it, "work", json("""{"ms":200}""")) } }
                        .awaitAll()
                }
            }
        assertTrue("two 200 ms calls took $took ms", took < 300)
    }

    private companion object {
        /** `recovery` at the start and when asked, `request`, `mcp`, `runJob`, `frame` and `shutDown`. */
        const val ENGINE_CALLS = 7

        /** What one frame of a preview asks of the engine: its request, and the frame. */
        const val FRAME_CALLS = 2

        /** How long a call may take before its body is taken to wait for the default dispatcher. */
        const val WAIT_SECONDS = 20L

        /** How long a task the default dispatcher was handed is given to start, when none of its workers is free. */
        const val STARVED_MILLIS = 200L
    }
}
