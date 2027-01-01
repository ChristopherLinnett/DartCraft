package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.flutter.plugin.common.EventChannel
import io.github.christopherlinnett.craftbridge.core.BusyException
import io.github.christopherlinnett.craftbridge.core.GpuException
import io.github.christopherlinnett.craftbridge.core.InvalidParamsException
import io.github.christopherlinnett.craftbridge.ffi.core.FrameBytes
import io.github.christopherlinnett.craftbridge.ffi.core.GpuRefusal
import io.github.christopherlinnett.craftbridge.ffi.core.PixelFormat
import io.github.christopherlinnett.craftbridge.ffi.core.Presented
import io.github.christopherlinnett.craftbridge.ffi.core.PreviewTurn
import io.github.christopherlinnett.craftbridge.ffi.core.Recovery
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.EngineGpuPreview
import io.github.christopherlinnett.dartcraft.EngineReply
import io.github.christopherlinnett.dartcraft.GpuSlot
import io.github.christopherlinnett.dartcraft.MainThread
import io.github.christopherlinnett.dartcraft.Pacer
import io.github.christopherlinnett.dartcraft.Pacers
import io.github.christopherlinnett.dartcraft.PigeonEventSink
import io.github.christopherlinnett.dartcraft.PixelSize
import io.github.christopherlinnett.dartcraft.PreviewEventMessage
import io.github.christopherlinnett.dartcraft.PreviewParams
import io.github.christopherlinnett.dartcraft.PreviewRequests
import io.github.christopherlinnett.dartcraft.PreviewSurface
import io.github.christopherlinnett.dartcraft.PreviewSurfaces
import io.github.christopherlinnett.dartcraft.PreviewTrace
import io.github.christopherlinnett.dartcraft.PreviewWindow
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import kotlin.coroutines.CoroutineContext

/** The name of the thread that stands in for the main thread in the preview's tests. */
const val PREVIEW_MAIN = "preview-main-stand-in"

/**
 * A main thread of the test's own: one real thread, so whatever runs on any other shows by its name. Work posted
 * for later waits until the test moves the time on.
 */
class StandInMain : MainThread {
    private val thread = Executors.newSingleThreadExecutor { work -> Thread(work, PREVIEW_MAIN).apply { isDaemon = true } }
    private val later = ArrayList<Pair<Long, Runnable>>()
    private var now = 0L

    /** The delay each post for later asked, in the order they were posted. */
    val delays = CopyOnWriteArrayList<Long>()

    /** How many posts asked for no delay: while the thread is held, a send asked for shows here and nowhere else. */
    val posted = AtomicInteger()

    override fun post(
        delayMillis: Long,
        work: Runnable,
    ) {
        if (delayMillis == 0L) {
            posted.incrementAndGet()
            thread.execute(work)
        } else {
            synchronized(later) {
                delays.add(delayMillis)
                later.add(now + delayMillis to work)
            }
        }
    }

    /** Moves the time on by [millis] and runs what has come due on the stand-in main thread. */
    fun advance(millis: Long) {
        val due =
            synchronized(later) {
                now += millis
                later.filter { it.first <= now }.also(later::removeAll)
            }
        due.forEach { thread.submit(it.second).get() }
    }

    /** Waits until everything posted with no delay so far has run. */
    fun settle() {
        thread.submit {}.get()
    }

    /** Runs [work] on the stand-in main thread and waits for it: how a test makes a call of the platform's own. */
    fun <T> call(work: () -> T): T = thread.submit(Callable(work)).get()

    /** Runs [work] on the stand-in main thread and answers at once. */
    fun begin(work: () -> Unit) = thread.submit(work)
}

/** A place a test holds a thread at: the thread says it has arrived, and waits to be let through. */
class Gate {
    private val arrived = CountDownLatch(1)
    private val open = CountDownLatch(1)

    /** Called by the thread under test: it has arrived, and goes on when the gate opens. */
    fun pass() {
        arrived.countDown()
        open.await()
    }

    /** Waits for a thread to arrive. */
    fun awaitArrival() = check(arrived.await(GATE_SECONDS, TimeUnit.SECONDS)) { "nothing arrived at the gate" }

    /** Lets the thread that waits, and every later one, through. */
    fun open() = open.countDown()

    private companion object {
        const val GATE_SECONDS = 20L
    }
}

/**
 * A present the engine holds until the test lets it go. The present suspends on it, as a call of the parent's that has not
 * answered does, so whatever would cancel such a call ends this wait too.
 */
class HeldPresent {
    private val arrived = CompletableDeferred<Unit>()
    private val going = CompletableDeferred<Unit>()

    /** Called by the present under test: it has arrived, and goes on once the test lets it. */
    suspend fun pass() {
        arrived.complete(Unit)
        going.await()
    }

    /** Waits for a present to arrive. */
    fun awaitArrival() = check(runBlocking { withTimeoutOrNull(ARRIVAL_MILLIS) { arrived.await() } } != null) { "no present arrived" }

    /** Lets the present that waits, and every later one, go on. */
    fun open() {
        going.complete(Unit)
    }

    private companion object {
        const val ARRIVAL_MILLIS = 20_000L
    }
}

/** What one write put into a stand-in surface: the surface's size, the frame's, and the time the frame says. */
data class Posted(
    val size: PixelSize,
    val frame: PixelSize,
    val seconds: Double,
)

/** A stand-in surface's window: its own value, named so a test can tell one window from another. */
class StandInWindow(
    val name: String,
) : PreviewWindow

/** A preview's texture that keeps what was done to it, and on which thread. */
class FakeSurface(
    override val textureId: Long,
) : PreviewSurface {
    val sizes = CopyOnWriteArrayList<PixelSize>()
    val loads = CopyOnWriteArrayList<PixelSize>()
    val posts = CopyOnWriteArrayList<Posted>()

    /** Everything done to the surface, in order: `size`, `load`, `post`, `callback`, `renew`, `release`. */
    val calls = CopyOnWriteArrayList<String>()

    /** The thread each main-thread call came on. */
    val mainCalls = CopyOnWriteArrayList<String>()

    @Volatile var watching: PreviewSurface.Callback? = null

    @Volatile var released = false

    /** Held at, when set: the sizing of the surface, the render's side of a draw, and the write itself. */
    @Volatile var sizeGate: Gate? = null

    @Volatile var loadGate: Gate? = null

    @Volatile var postGate: Gate? = null

    /** What the next writes throw, one each. */
    val postFailures = ConcurrentLinkedQueue<Exception>()

    private var loaded: FrameBytes? = null
    private var held: PixelSize? = null

    /** The window as the producer's is: the same one asked again and again, until a new size replaces it. */
    @Volatile private var window = StandInWindow("texture $textureId")

    /** The size the surface holds now: none until someone sizes it, as a fresh surface's buffers are no size. */
    @Volatile var size: PixelSize? = null
        private set

    private val replaced = AtomicInteger()

    override fun setCallback(callback: PreviewSurface.Callback?) {
        mainCalls.add(Thread.currentThread().name)
        calls.add("callback")
        watching = callback
    }

    override fun setSize(size: PixelSize) {
        sizeGate?.pass()
        calls.add("size")
        sizes.add(size)
        if (this.size != size) window = StandInWindow("window ${replaced.incrementAndGet()} of texture $textureId")
        this.size = size
    }

    override fun load(frame: FrameBytes): Boolean {
        loadGate?.pass()
        val size = PixelSize(frame.width.toInt(), frame.height.toInt())
        calls.add("load")
        loads.add(size)
        loaded = frame
        return (held != size).also { held = size }
    }

    override fun post(size: PixelSize) {
        postGate?.pass()
        postFailures.poll()?.let { throw it }
        val frame = loaded!!
        // The stand-in's top rows say the time: red and green are the low and the high byte of its milliseconds.
        val millis = ((frame.data[1].toInt() and BYTE) shl BYTE_BITS) or (frame.data[2].toInt() and BYTE)
        calls.add("post")
        posts.add(Posted(size, PixelSize(frame.width.toInt(), frame.height.toInt()), millis / MILLIS_IN_A_SECOND))
    }

    /** How many windows were asked of the surface after it was let go, which nothing should ask. */
    val windowsAskedAfterRelease = AtomicInteger()

    override fun window(): PreviewWindow {
        if (released) windowsAskedAfterRelease.incrementAndGet()
        return window
    }

    override fun renew() {
        calls.add("renew")
    }

    override fun release() {
        mainCalls.add(Thread.currentThread().name)
        calls.add("release")
        released = true
    }

    private companion object {
        const val BYTE = 0xff
        const val BYTE_BITS = 8
        const val MILLIS_IN_A_SECOND = 1000.0
    }
}

/** Makes stand-in surfaces, numbered from 41, and keeps each. */
class FakeSurfaces : PreviewSurfaces {
    val made = CopyOnWriteArrayList<FakeSurface>()
    val madeOn = CopyOnWriteArrayList<String>()
    private val next = AtomicLong(FIRST_TEXTURE)

    override fun make(): PreviewSurface {
        madeOn.add(Thread.currentThread().name)
        return FakeSurface(next.getAndIncrement()).also(made::add)
    }

    companion object {
        const val FIRST_TEXTURE = 41L
    }
}

/**
 * Where a host's draws run in a test: threads of the test's own, on which a draw can be held back from beginning until
 * the test lets it, as a busy device's IO dispatcher holds one back for a moment.
 */
class HeldDraws : CoroutineDispatcher() {
    private val threads = Executors.newCachedThreadPool { work -> Thread(work, "preview-draw-stand-in").apply { isDaemon = true } }
    private val held = ArrayList<Runnable>()
    private var holding = false

    override fun dispatch(
        context: CoroutineContext,
        block: Runnable,
    ) {
        synchronized(held) {
            if (holding) {
                held.add(block)
                return
            }
        }
        threads.execute(block)
    }

    /** Holds back every draw that would begin from now on. */
    fun hold() = synchronized(held) { holding = true }

    /** Lets every draw held back begin, and every later one at once. */
    fun release() {
        val due =
            synchronized(held) {
                holding = false
                held.toList().also { held.clear() }
            }
        due.forEach(threads::execute)
    }
}

/** Pacers the test ticks by hand. */
class ManualPacers : Pacers {
    class Started(
        val onVsync: (Long) -> Boolean,
    ) {
        @Volatile var stopped = false
    }

    val started = CopyOnWriteArrayList<Started>()

    override fun start(onVsync: (Long) -> Boolean): Pacer {
        val pacer = Started(onVsync)
        started.add(pacer)
        return Pacer { pacer.stopped = true }
    }

    /** Tells the newest pacer of a vsync at [micros], and answers whether it wants the next. */
    fun vsync(micros: Long): Boolean = started.last().onVsync(micros)
}

/** Keeps every note. */
class RecordingTrace : PreviewTrace {
    val notes = CopyOnWriteArrayList<String>()

    override fun note(
        of: Long,
        what: String,
    ) {
        notes.add(what)
    }
}

/** A sink that keeps the preview events it is sent, and the name of the thread each send came on. */
class PreviewEvents {
    val events = CopyOnWriteArrayList<PreviewEventMessage>()
    val threads = CopyOnWriteArrayList<String>()

    /**
     * Set by a test that weighs an order: each event is named in it here, and the answer of a call the test names
     * in the same list where it heard it, so the order they reached Dart's side in reads off that one list.
     */
    @Volatile var heard: MutableList<String>? = null

    val sink =
        PigeonEventSink<PreviewEventMessage>(
            object : EventChannel.EventSink {
                override fun success(event: Any?) {
                    threads.add(Thread.currentThread().name)
                    events.add(event as PreviewEventMessage)
                    heard?.add("event")
                }

                override fun error(
                    code: String?,
                    message: String?,
                    details: Any?,
                ) = throw AssertionError("the sender reported an error: $code")

                override fun endOfStream() = throw AssertionError("the sender ended the stream")
            },
        )
}

/** An engine as a plugin with no preview wrote it: the bridge's engine, and no preview requests. */
class NoPreviewEngine : BridgeEngine {
    private val inner = StandInEngine()

    override suspend fun request(
        method: String,
        params: String,
    ): EngineReply = inner.request(method, params)

    override suspend fun mcp(line: String): String? = inner.mcp(line)

    override fun recovery(): Recovery = inner.recovery()

    override suspend fun shutDown() = inner.shutDown()

    override suspend fun frame(
        params: String,
        format: PixelFormat,
    ): FrameBytes = inner.frame(params, format)
}

/**
 * An engine whose preview answers are the test's own, which keeps the time of each request, and which fails the test if
 * anything else is asked of it.
 */
class ScriptedEngine(
    private val params: suspend () -> PreviewParams = { PreviewParams("{}", 2, 2) },
    private val picture: suspend () -> FrameBytes = { FrameBytes(2u, 2u, PixelFormat.BGRA8_PREMULTIPLIED, ByteArray(BYTES_OF_TWO_BY_TWO)) },
) : BridgeEngine,
    PreviewRequests {
    /** The time each request was asked for, in order. */
    val seconds = CopyOnWriteArrayList<Double>()

    override suspend fun request(
        method: String,
        params: String,
    ): EngineReply = throw AssertionError("the engine was asked $method")

    override suspend fun mcp(line: String): String? = throw AssertionError("the engine was handed a line")

    override fun recovery(): Recovery = throw AssertionError("the engine was asked its recovery")

    override suspend fun shutDown() = Unit

    override suspend fun frame(
        params: String,
        format: PixelFormat,
    ): FrameBytes = picture()

    override suspend fun previewParams(
        source: ByteArray,
        seconds: Double,
        width: Int,
        height: Int,
        turn: PreviewTurn,
    ): PreviewParams {
        this.seconds.add(seconds)
        return params()
    }

    private companion object {
        const val BYTES_OF_TWO_BY_TWO = 16
    }
}

/**
 * A stand-in engine with a GPU preview of slots, as the parent's is: each attach makes a slot of its own for its window,
 * and refuses a window another open slot holds, as the parent does; each present lands in its own slot; and a slot that
 * was closed, or let go by the engine as it gives its GPU up, holds nothing and refuses a present as an empty slot of
 * the parent's does. A long job can be held running: meanwhile a call on [PreviewTurn.UNLESS_BUSY] is refused with
 * [BusyException] a moment later, as at the job's next report, and one on [PreviewTurn.IN_ORDER] waits for the job's
 * end, as the parent's turn does. Frames count too, so a test can see that a GPU preview never draws one.
 */
class GpuStandIn(
    private val picture: suspend () -> FrameBytes = { FrameBytes(2u, 2u, PixelFormat.BGRA8_PREMULTIPLIED, ByteArray(BYTES_OF_TWO_BY_TWO)) },
) : BridgeEngine,
    PreviewRequests,
    EngineGpuPreview {
    override val gpuPreview: EngineGpuPreview get() = this

    /** One slot of this engine: the window attached in it, numbered in the order of the attaches. */
    inner class Slot(
        val window: PreviewWindow,
        val number: Int,
    ) : GpuSlot {
        /** The params of the presents drawn into this slot, in order. */
        val presents = CopyOnWriteArrayList<String>()

        @Volatile var closed = false
            private set

        /** Set as the engine lets the slot go with its GPU. */
        @Volatile var dropped = false

        val open get() = !closed && !dropped

        override suspend fun holds(turn: PreviewTurn): Boolean {
            take(turn)
            return open
        }

        override suspend fun present(
            params: String,
            turn: PreviewTurn,
        ): Presented {
            take(turn)
            presentsBegun.incrementAndGet()
            mostPresentsAtOnce.accumulateAndGet(presentsNow.incrementAndGet(), ::maxOf)
            try {
                duringPresent?.also { duringPresent = null }?.invoke()
                if (!open) throw GpuException("slot $number holds no surface", "the preview slot holds no surface", GpuRefusal.NO_SURFACE)
                presentFailures.poll()?.let { throw it }
                presentBroken?.let { throw it }
                presents.add(params)
                this@GpuStandIn.presents.add(params)
                taken.add("present $number")
                return presentAnswers.poll() ?: Presented.SHOWN
            } finally {
                presentsNow.decrementAndGet()
            }
        }

        override fun close() {
            if (closed) return
            closed = true
            closes.incrementAndGet()
            taken.add("close $number")
        }
    }

    /** Every slot this engine made, in order. */
    val slots = CopyOnWriteArrayList<Slot>()

    /** The slots that hold their surface now. */
    val held get() = slots.filter { it.open }

    /** The params of the presents this engine drew, into any slot, in order. */
    val presents = CopyOnWriteArrayList<String>()

    /** How many frames this engine was asked for, which a GPU preview never does. */
    val frames = AtomicInteger()

    /** How many slots were closed. */
    val closes = AtomicInteger()

    /** The turn every preview call was asked on, in order. */
    val turns = CopyOnWriteArrayList<PreviewTurn>()

    /** How many calls a long job refused as busy. */
    val refusedBusy = AtomicInteger()

    /** Set while the engine runs a long job ([duringJob]), and completed as the job ends. */
    @Volatile private var job: CompletableDeferred<Unit>? = null

    /**
     * Runs [body] while the engine runs a long job, handing it the job, which ends as [body] does: completed, and
     * `job ended` in [taken].
     */
    fun <T> duringJob(body: (CompletableDeferred<Unit>) -> T): T {
        val running = CompletableDeferred<Unit>().also { job = it }
        try {
            return body(running)
        } finally {
            taken.add("job ended")
            job = null
            running.complete(Unit)
        }
    }

    /** Set to make every attach refuse, as an engine with no device does. */
    @Volatile var refusesAttach: Exception? = null

    /** One exception each: the next presents throw them, as a present dying mid-preview does. */
    val presentFailures = ConcurrentLinkedQueue<Exception>()

    /**
     * One answer each: the next presents answer it instead of that their surface showed the frame, as a surface whose
     * every buffer is held answers. Presents with none waiting answer [Presented.SHOWN].
     */
    val presentAnswers = ConcurrentLinkedQueue<Presented>()

    /** Set to make every present fail from then on, as a device gone does. */
    @Volatile var presentBroken: Exception? = null

    /** Run at the start of the next attach, once, for a test that needs something to happen during one. */
    @Volatile var duringAttach: (suspend () -> Unit)? = null

    /** Run at the start of the next present, once, for a test that needs something to happen during one. */
    @Volatile var duringPresent: (suspend () -> Unit)? = null

    /**
     * What the engine took, in its order: `attach <slot>`, `present <slot>` and `close <slot>`, `request` for a frame's
     * request where [answersRequests], and `job ended` as a long job ends.
     */
    val taken = CopyOnWriteArrayList<String>()

    /** The content's size every request answers, when set, in place of the size asked. */
    @Volatile var content: PixelSize? = null

    /**
     * Set to answer each frame's request as an engine that answers it itself does (the parent's `previewRequest`), on the
     * turn it is asked on. Unset, the requests are a plugin's own, which ask the engine nothing.
     */
    @Volatile var answersRequests = false

    /** The time each request was asked for, in order, whether the engine answers it or the plugin's own requests do. */
    val seconds = CopyOnWriteArrayList<Double>()

    /** How many presents began, and the most that were under way at once. */
    val presentsBegun = AtomicInteger()
    private val presentsNow = AtomicInteger()
    val mostPresentsAtOnce = AtomicInteger()

    /** How many attaches were asked, those the engine refused among them. */
    val attachAttempts = AtomicInteger()

    /** The turn a call took: a long job refuses one that does not wait for it, and holds one that does until it ends. */
    private suspend fun take(turn: PreviewTurn) {
        turns.add(turn)
        val running = job ?: return
        if (turn == PreviewTurn.UNLESS_BUSY) {
            delay(TO_THE_NEXT_REPORT_MILLIS)
            refusedBusy.incrementAndGet()
            throw BusyException(JOB, "the engine is running $JOB")
        }
        running.await()
    }

    override suspend fun attach(
        window: PreviewWindow,
        turn: PreviewTurn,
    ): GpuSlot {
        take(turn)
        attachAttempts.incrementAndGet()
        duringAttach?.also { duringAttach = null }?.invoke()
        refusesAttach?.let { throw it }
        held.firstOrNull { it.window === window }?.let {
            throw InvalidParamsException("slot ${it.number} holds the window", "the window is in another preview slot")
        }
        return Slot(window, slots.size + 1).also {
            slots.add(it)
            taken.add("attach ${it.number}")
        }
    }

    /** Lets go of every slot, as the engine does when it gives its GPU up. */
    fun dropSlots() = slots.forEach { it.dropped = true }

    override suspend fun request(
        method: String,
        params: String,
    ): EngineReply = throw AssertionError("the engine was asked $method")

    override suspend fun mcp(line: String): String? = throw AssertionError("the engine was handed a line")

    override fun recovery(): Recovery = throw AssertionError("the engine was asked its recovery")

    override suspend fun shutDown() = Unit

    override suspend fun frame(
        params: String,
        format: PixelFormat,
    ): FrameBytes = picture().also { frames.incrementAndGet() }

    override suspend fun previewParams(
        source: ByteArray,
        seconds: Double,
        width: Int,
        height: Int,
        turn: PreviewTurn,
    ): PreviewParams {
        this.seconds.add(seconds)
        if (answersRequests) {
            taken.add("request")
            take(turn)
        }
        // As the example's stand-in does, the content is the size asked, unless the test says what it is.
        val size = content ?: PixelSize(width, height)
        return PreviewParams("{}", size.width, size.height)
    }

    private companion object {
        const val BYTES_OF_TWO_BY_TWO = 16

        /** The long job the engine runs while [job] is set. */
        const val JOB = "export"

        /** How long a call waits for the job's next report, which refuses it. */
        const val TO_THE_NEXT_REPORT_MILLIS = 2L
    }
}
