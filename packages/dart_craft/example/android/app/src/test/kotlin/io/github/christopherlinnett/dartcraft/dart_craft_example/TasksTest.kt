package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.github.christopherlinnett.craftbridge.core.Engine
import io.github.christopherlinnett.craftbridge.core.IoException
import io.github.christopherlinnett.craftbridge.core.TaskHandler
import io.github.christopherlinnett.craftbridge.ffi.core.NoHandle
import io.github.christopherlinnett.craftbridge.ffi.core.TaskEvent
import io.github.christopherlinnett.craftbridge.ffi.core.TaskListener
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.FlutterError
import io.github.christopherlinnett.dartcraft.TaskEventMessage
import io.github.christopherlinnett.dartcraft.TaskEventSender
import io.github.christopherlinnett.dartcraft.asBridgeEngine
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.concurrent.thread
import io.github.christopherlinnett.craftbridge.ffi.core.Engine as BoundaryEngine

/** The noun [TellsTasks] registers under. */
const val TELLS_TASKS_NOUN = "tells-tasks"

/** The noun of an engine that refuses the listener of its tasks. */
const val REFUSES_LISTENER_NOUN = "refuses-the-listener"

/** The stand-in engine, holding the listener of its background tasks the bridge hands it, as the parent's engine does. */
class TellsTasks(
    private val inner: StandInEngine = StandInEngine(),
) : BridgeEngine by inner {
    /** The listener handed over last, or null before one was. */
    @Volatile var listener: TaskHandler? = null
        private set

    /** How many listeners were handed over. */
    @Volatile var listens = 0
        private set

    override suspend fun listenForTasks(handler: TaskHandler?) {
        listens++
        listener = handler
    }

    /** Tells the listener [event], from a thread of the engine's own, as the parent tells it between two calls. */
    fun tell(event: TaskEvent) = thread(name = STAND_IN_THREAD) { listener?.invoke(event) }.join()

    companion object {
        /** The engines started so far, the newest last. */
        val started = CopyOnWriteArrayList<TellsTasks>()

        /** Registers this engine under [TELLS_TASKS_NOUN]. */
        fun register() = EngineRegistry.register(TELLS_TASKS_NOUN) { _, _, _ -> TellsTasks().also(started::add) }
    }
}

/** The words of an engine's background tasks, on the bridge's native side. */
class TasksTest : HostTesting() {
    private val main = ThreadMain()
    private val heard = RecordingSink<TaskEventMessage>()
    private val sender =
        TaskEventSender(main).apply {
            bound(WORDS, BYTES)
            onListen(null, heard.sink)
        }

    private val record = """{"id":"task:1","kind":"import","status":"done"}"""

    @Before fun registerTellers() {
        TellsTasks.started.clear()
        TellsTasks.register()
    }

    private fun landed(
        handle: Long,
        text: String = record,
    ) = TaskEventMessage(handle, text.toByteArray(Charsets.UTF_8))

    @Test fun `an engine is listened to as it starts, and each word it tells is sent under its handle, in order`() {
        val host = host(tasks = sender)
        val handle = pigeon { host.startEngine(TELLS_TASKS_NOUN, options) }
        val engine = TellsTasks.started.single()
        assertEquals(1, engine.listens)
        assertNotNull("the start handed the engine no listener", engine.listener)
        engine.tell(TaskEvent.Missed)
        engine.tell(TaskEvent.Landed(record))
        engine.tell(TaskEvent.Landed("""{"id":"task:2"}"""))
        heard.awaitEvents { it.size == 3 }
        assertEquals(
            listOf(TaskEventMessage(handle, null), landed(handle), landed(handle, """{"id":"task:2"}""")),
            heard.events.toList(),
        )
    }

    @Test fun `every word is sent on the main thread, whichever thread the engine tells it on`() {
        val host = host(tasks = sender)
        pigeon { host.startEngine(TELLS_TASKS_NOUN, options) }
        TellsTasks.started.single().tell(TaskEvent.Landed(record))
        heard.awaitEvents { it.isNotEmpty() }
        assertEquals(listOf(MAIN_STAND_IN), heard.threads.toList())
    }

    @Test fun `each engine's words name its own handle`() {
        val host = host(tasks = sender)
        val first = pigeon { host.startEngine(TELLS_TASKS_NOUN, options) }
        val second = pigeon { host.startEngine(TELLS_TASKS_NOUN, options) }
        TellsTasks.started[1].tell(TaskEvent.Missed)
        TellsTasks.started[0].tell(TaskEvent.Missed)
        heard.awaitEvents { it.size == 2 }
        // One send names engines in the order the host followed them, not the order their words were told, so what
        // holds for each engine is its own word under its own handle, in whatever order the two reach the sink.
        assertEquals(listOf(missed(second)), heard.events.filter { it.handle == second })
        assertEquals(listOf(missed(first)), heard.events.filter { it.handle == first })
    }

    /** A sender on a main thread of the test's own, bounded as Dart bounds it, following the engines [handles]. */
    private fun manualSender(
        time: ManualMain,
        vararg handles: Long,
    ) = TaskEventSender(time).apply {
        bound(WORDS, BYTES)
        handles.forEach(::follow)
    }

    private fun missed(handle: Long) = TaskEventMessage(handle, null)

    @Test fun `a listener that becomes ready late hears Missed first for each engine, and no word told before it`() {
        val time = ManualMain()
        val one = manualSender(time, 1, 2)
        // Told while nobody listens, as between Dart's listen and this side hearing of it.
        one.post(1, TaskEvent.Landed(record))
        one.post(2, TaskEvent.Missed)
        time.advance()
        assertEquals(emptyList<TaskEventMessage>(), heard.events.toList())
        one.onListen(null, heard.sink)
        one.post(1, TaskEvent.Landed("""{"id":"task:2"}"""))
        time.advance()
        assertEquals(listOf(missed(1), landed(1, """{"id":"task:2"}"""), missed(2)), heard.events.toList())
    }

    @Test fun `no word told to one listener reaches the next, whatever the main thread has not sent yet`() {
        val time = ManualMain()
        val one = manualSender(time, 1)
        val first = RecordingSink<TaskEventMessage>()
        one.onListen(null, first.sink)
        time.advance()
        one.post(1, TaskEvent.Landed(record))
        // The listener goes and another comes before the main thread sends what waits.
        one.onCancel(null)
        one.onListen(null, heard.sink)
        time.advance()
        assertEquals(listOf(missed(1)), first.events.toList())
        assertEquals(listOf(missed(1)), heard.events.toList())
    }

    @Test fun `past the bound Dart gave in words an engine's backlog is one Missed, and later words follow it`() {
        val time = ManualMain()
        val one = manualSender(time, 1, 2)
        one.onListen(null, heard.sink)
        time.advance()
        heard.events.clear()
        repeat(WORDS.toInt()) { one.post(1, TaskEvent.Landed("""{"n":$it}""")) }
        one.post(2, TaskEvent.Landed(record))
        time.advance()
        assertEquals(WORDS.toInt() + 1, heard.events.size)
        heard.events.clear()
        repeat(WORDS.toInt() + 1) { one.post(1, TaskEvent.Landed("""{"n":$it}""")) }
        one.post(1, TaskEvent.Landed(record))
        one.post(2, TaskEvent.Landed(record))
        time.advance()
        assertEquals(listOf(missed(1), landed(1), landed(2)), heard.events.toList())
    }

    @Test fun `a Missed that waits is a word of the bound`() {
        val time = ManualMain()
        val one = manualSender(time, 1)
        // The listener's first Missed waits, unsent, beside what lands: it and the landings are the bound.
        one.onListen(null, heard.sink)
        repeat(WORDS.toInt() - 1) { one.post(1, TaskEvent.Landed("""{"n":$it}""")) }
        time.advance()
        val landings = List(WORDS.toInt() - 1) { landed(1, """{"n":$it}""") }
        assertEquals(listOf(missed(1)) + landings, heard.events.toList())
        heard.events.clear()
        one.post(1, TaskEvent.Missed)
        repeat(WORDS.toInt()) { one.post(1, TaskEvent.Landed("""{"n":$it}""")) }
        one.post(1, TaskEvent.Landed(record))
        time.advance()
        assertEquals(listOf(missed(1), landed(1)), heard.events.toList())
    }

    @Test fun `past the bound Dart gave in bytes the backlog is one Missed, a record over it alone among them`() {
        val time = ManualMain()
        val one = manualSender(time, 1)
        one.onListen(null, heard.sink)
        time.advance()
        heard.events.clear()
        val half = "x".repeat(BYTES.toInt() / 2)
        one.post(1, TaskEvent.Landed(half))
        one.post(1, TaskEvent.Landed(half))
        time.advance()
        assertEquals(listOf(landed(1, half), landed(1, half)), heard.events.toList())
        heard.events.clear()
        one.post(1, TaskEvent.Landed(half))
        one.post(1, TaskEvent.Landed(half + "x"))
        one.post(1, TaskEvent.Landed(record))
        time.advance()
        assertEquals(listOf(missed(1), landed(1)), heard.events.toList())
        heard.events.clear()
        one.post(1, TaskEvent.Landed("x".repeat(BYTES.toInt() + 1)))
        time.advance()
        assertEquals(listOf(missed(1)), heard.events.toList())
    }

    @Test fun `a listener that comes before Dart gave the bound is refused, and told nothing`() {
        val time = ManualMain()
        val one = TaskEventSender(time).apply { follow(1) }
        val refused = RecordingSink<TaskEventMessage>(takesErrors = true)
        one.onListen(null, refused.sink)
        one.post(1, TaskEvent.Landed(record))
        time.advance()
        val unbounded = "the task words were listened to before Dart gave their bound"
        assertEquals(listOf("internal" to unbounded), refused.errors.toList())
        assertEquals(emptyList<TaskEventMessage>(), refused.events.toList())
        one.bound(WORDS, BYTES)
        one.onListen(null, heard.sink)
        time.advance()
        assertEquals(listOf(missed(1)), heard.events.toList())
    }

    @Test fun `a bound of no word or no byte is refused as invalid, by the sender and through the host`() {
        for ((words, bytes) in listOf(0L to BYTES, WORDS to 0L, -1L to -1L)) {
            val refusal = assertThrows(FlutterError::class.java) { TaskEventSender(ManualMain()).bound(words, bytes) }
            assertEquals("invalidParams", refusal.code)
        }
        assertEquals("invalidParams", failure { host(tasks = sender).boundTaskWords(0, BYTES) }.code)
        pigeon { host(tasks = sender).boundTaskWords(1, 1) }
    }

    @Test fun `one send at a time takes every word that waits, and a word of an engine not followed is dropped`() {
        val time = ManualMain()
        val one = manualSender(time, 1)
        one.onListen(null, heard.sink)
        one.post(1, TaskEvent.Landed(record))
        one.post(7, TaskEvent.Landed(record))
        one.post(1, TaskEvent.Landed(record))
        time.advance()
        assertEquals(listOf(missed(1), landed(1), landed(1)), heard.events.toList())
        assertEquals(listOf(0L), time.delays)
        one.forget(1)
        one.post(1, TaskEvent.Landed(record))
        time.advance()
        assertEquals(3, heard.events.size)
    }

    @Test fun `an engine that refuses the listener is ended, and its start fails as it refused`() {
        EngineRegistry.register(REFUSES_LISTENER_NOUN) { _, _, _ ->
            val inner = StandInEngine().also(refusing::add)
            object : BridgeEngine by inner {
                override suspend fun listenForTasks(handler: TaskHandler?) =
                    throw IoException("the engine has been shut down", "the engine has been shut down")
            }
        }
        refusing.clear()
        val host = host(tasks = sender)
        assertEquals("io", failure { host.startEngine(REFUSES_LISTENER_NOUN, options) }.code)
        assertEquals(1, refusing.single().shutDownCalls)
        assertEquals(emptyList<Any>(), pigeon { host.runningEngines() })
    }

    @Test fun `an engine whose plugin gave it no listener starts, and tells nothing`() {
        EngineRegistry.register(FIRST_FOUR_NOUN) { _, _, _ -> FirstFourOnly() }
        val host = host(tasks = sender)
        val handle = pigeon { host.startEngine(FIRST_FOUR_NOUN, options) }
        assertEquals(listOf(handle), pigeon { host.runningEngines() }.map { it.handle })
        main.settle()
        assertEquals(emptyList<TaskEventMessage>(), heard.events.toList())
    }

    @Test fun `the parent's engine hands the listener to the parent's own, and takes it away`() {
        val held = mutableListOf<TaskListener?>()
        val boundary =
            object : BoundaryEngine(NoHandle) {
                override suspend fun listenForTasks(listener: TaskListener?) {
                    held.add(listener)
                }
            }
        val engine = Engine.fromBoundary(boundary).asBridgeEngine()
        val told = mutableListOf<TaskEvent>()
        runBlocking { engine.listenForTasks { told.add(it) } }
        val listener = held.single()!!
        listener.told(TaskEvent.Landed(record))
        listener.told(TaskEvent.Missed)
        assertEquals(listOf(TaskEvent.Landed(record), TaskEvent.Missed), told)
        runBlocking { engine.listenForTasks(null) }
        assertEquals(2, held.size)
        assertNull(held.last())
    }

    private companion object {
        const val FIRST_FOUR_NOUN = "first-four-only"

        /** The bound in words this test gives, as Dart gives its own: small, so a test passes it in a few words. */
        const val WORDS = 5L

        /** The bound in bytes this test gives, as Dart gives its own. */
        const val BYTES = 256L

        /** The engines that refused the listener, each as it was started. */
        val refusing = CopyOnWriteArrayList<StandInEngine>()
    }
}
