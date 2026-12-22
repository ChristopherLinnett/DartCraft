package io.github.christopherlinnett.dartcraft.dart_craft_example

import io.flutter.plugin.common.EventChannel
import io.github.christopherlinnett.dartcraft.BlockFunctions
import io.github.christopherlinnett.dartcraft.BridgeEngine
import io.github.christopherlinnett.dartcraft.EngineRegistry
import io.github.christopherlinnett.dartcraft.EngineReply
import io.github.christopherlinnett.dartcraft.FrameMemory
import io.github.christopherlinnett.dartcraft.MainThread
import io.github.christopherlinnett.dartcraft.PigeonEventSink
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/**
 * An engine as a plugin wrote it before the bridge had jobs or frames: the interface's first four members, and
 * nothing since.
 */
class FirstFourOnly : BridgeEngine {
    private val inner = StandInEngine()

    override suspend fun request(
        method: String,
        params: String,
    ): EngineReply = inner.request(method, params)

    override suspend fun mcp(line: String): String? = inner.mcp(line)

    override fun recovery() = inner.recovery()

    override suspend fun shutDown() = inner.shutDown()
}

/** A reply that tells what was asked of it: how long each read was, the thread each ran on, and every close. */
class WatchedReply(
    private val inner: EngineReply,
) : EngineReply by inner {
    /** The length of each read, in order. */
    val reads = CopyOnWriteArrayList<Int>()

    /** The thread each read ran on, in order. */
    val readOn = CopyOnWriteArrayList<String>()

    private val closed = AtomicInteger()

    /** How many times the reply was closed. */
    val closes: Int get() = closed.get()

    override fun read(
        offset: Long,
        into: ByteArray,
        length: Int,
    ) {
        reads.add(length)
        readOn.add(Thread.currentThread().name)
        inner.read(offset, into, length)
    }

    override fun close() {
        closed.incrementAndGet()
        inner.close()
    }
}

/** The noun [WatchedEngine] registers under. */
const val WATCHED_NOUN = "watched-replies"

/** The stand-in engine, with the reply of every request it answers watched. */
class WatchedEngine(
    private val inner: StandInEngine = StandInEngine(),
) : BridgeEngine by inner {
    /** Every reply this engine answered a request with, in the order it answered them. */
    val replies = CopyOnWriteArrayList<WatchedReply>()

    override suspend fun request(
        method: String,
        params: String,
    ): EngineReply = WatchedReply(inner.request(method, params)).also(replies::add)

    companion object {
        /** The watched engine started last, for a test that asks what was asked of its replies. */
        @Volatile var newest: WatchedEngine? = null
            private set

        /** Registers the watched engine under [WATCHED_NOUN]. */
        fun register() = EngineRegistry.register(WATCHED_NOUN) { _, _, _ -> WatchedEngine().also { newest = it } }
    }
}

/** The name of the thread that stands in for the main thread. */
const val MAIN_STAND_IN = "main-stand-in"

/** A main thread of the test's own: one real thread, so a send from any other shows by its name. */
class ThreadMain : MainThread {
    private val thread = Executors.newSingleThreadScheduledExecutor { work -> Thread(work, MAIN_STAND_IN).apply { isDaemon = true } }

    override fun post(
        delayMillis: Long,
        work: Runnable,
    ) {
        thread.schedule(work, delayMillis, TimeUnit.MILLISECONDS)
    }

    /** Waits until everything posted with no delay so far has run. */
    fun settle() {
        thread.submit {}.get()
    }
}

/** A main thread and a clock the test moves by hand: what is posted runs when the test's time reaches it. */
class ManualMain : MainThread {
    private class Posted(
        val due: Long,
        val work: Runnable,
    )

    private val posted = ArrayList<Posted>()

    /** The time, in milliseconds. */
    var now = 0L
        private set

    /** The delay each post asked for, in the order they were posted. */
    val delays = ArrayList<Long>()

    @Synchronized override fun post(
        delayMillis: Long,
        work: Runnable,
    ) {
        delays.add(delayMillis)
        posted.add(Posted(now + delayMillis, work))
        madePosts.release()
    }

    private val madePosts = Semaphore(0)

    /**
     * Waits until [count] posts have been made that no earlier wait took, from whatever thread posts them: one made
     * before the call counts.
     */
    fun awaitPosts(count: Int) = madePosts.acquire(count)

    /** Moves the time on by [millis] and runs what has come due, in the order it was posted. */
    fun advance(millis: Long = 0) {
        val due =
            synchronized(this) {
                now += millis
                posted.filter { it.due <= now }.also(posted::removeAll)
            }
        due.forEach { it.work.run() }
    }
}

/**
 * A sink that keeps the events of type [T] it is sent, and the name of the thread each send came on. An error sent to
 * it fails the test, unless it [takesErrors], when it keeps the error's code and message in [errors].
 */
class RecordingSink<T : Any>(
    private val takesErrors: Boolean = false,
) {
    val events = CopyOnWriteArrayList<T>()
    val errors = CopyOnWriteArrayList<Pair<String?, String?>>()
    val threads = CopyOnWriteArrayList<String>()
    private val arrival = ReentrantLock()
    private val arrived = arrival.newCondition()

    /** Waits until what the sink has heard so far satisfies [what]: it is sent from the main thread as it comes. */
    fun awaitEvents(what: (List<T>) -> Boolean) {
        arrival.withLock { while (!what(events)) arrived.await() }
    }

    val sink =
        PigeonEventSink<T>(
            object : EventChannel.EventSink {
                override fun success(event: Any?) {
                    threads.add(Thread.currentThread().name)
                    @Suppress("UNCHECKED_CAST")
                    events.add(event as T)
                    arrival.withLock { arrived.signalAll() }
                }

                override fun error(
                    code: String?,
                    message: String?,
                    details: Any?,
                ) {
                    if (!takesErrors) throw AssertionError("the sender reported an error: $code")
                    errors.add(code to message)
                }

                override fun endOfStream() = throw AssertionError("the sender ended the stream")
            },
        )
}

/**
 * Native memory that is the test's own: it keeps what is written to each block, and counts every free by address.
 *
 * A test that reads none of them says so with [keepsBlocks] false: the memory then holds a block only while it is
 * being copied into, and gives it up as that copy reaches its end, so a run of many replies costs the heap only the
 * piece it is making. What it counts — every free by address, every copy and the thread each ran on — and what it
 * refuses, a full memory and a copy that fails, are the same either way; only what is kept of a block differs, and a
 * test that reads a block such a memory gave up finds none, as it should.
 */
class CountingMemory(private val keepsBlocks: Boolean = true) : FrameMemory {
    private var next = 0x1000L

    /** What each block holds, by its address. Empty when [keepsBlocks] is false. */
    val blocks = HashMap<Long, ByteArray>()

    /** How many times each block was freed. */
    val frees = HashMap<Long, Int>()

    /** The name of the thread each copy ran on. */
    val copiedOn = CopyOnWriteArrayList<String>()

    /** Makes the next allocation answer that there is no memory. */
    var full = false

    /** Makes the copy fail, after the block is allocated. */
    var copyFails = false

    /** When set, a copy says it has begun and then waits to be let go. */
    var copyBegan: CountDownLatch? = null
    val copyMayEnd = CountDownLatch(1)

    /** For a block this memory keeps none of: the bytes it was sized for, until a copy has filled it. */
    private val copying = HashMap<Long, Long>()

    @Synchronized override fun allocate(size: Long): Long {
        if (full) return 0
        next += 0x1000
        if (keepsBlocks) {
            blocks[next] = ByteArray(size.toInt())
        } else {
            copying[next] = size
        }
        return next
    }

    override fun copy(
        bytes: ByteArray,
        address: Long,
        offset: Long,
    ) {
        copiedOn.add(Thread.currentThread().name)
        copyBegan?.let {
            it.countDown()
            copyMayEnd.await()
        }
        if (copyFails) throw IllegalStateException("the copy failed")
        synchronized(this) {
            if (keepsBlocks) {
                bytes.copyInto(blocks.getValue(address), offset.toInt())
            } else {
                // Nothing of the bytes is held: a copy is weighed against the size the block was taken for, which
                // is all a test that reads none can ask of it, and the block is given up as the copy fills it.
                val size = copying.getValue(address)
                check(offset >= 0 && offset + bytes.size <= size) {
                    "the copy of ${bytes.size} bytes at $offset is over a block of $size"
                }
                if (offset + bytes.size >= size) copying.remove(address)
            }
        }
    }

    @Synchronized override fun free(address: Long) {
        frees[address] = (frees[address] ?: 0) + 1
    }
}

/** The C functions of a test's own [BlockDelivery], which nothing calls: a test calls the Kotlin ones. */
object NoFunctions : BlockFunctions {
    override val take = 0x10L
    override val end = 0x20L
}

/** The first session a [BlockDelivery] begins, which a test's calls name unless it begins another. */
const val SESSION = 1L
