package io.github.christopherlinnett.dartcraft

import com.sun.jna.Callback
import com.sun.jna.CallbackReference
import com.sun.jna.CallbackThreadInitializer
import com.sun.jna.Native
import com.sun.jna.Pointer

/**
 * The blocks of native memory this process has answered Dart with and Dart has not taken yet, by the session of the
 * Dart isolate each was made for.
 *
 * A block has one owner at every moment. It is the host's call that made it until it is [offer]ed here, this table's
 * until Dart [take]s it, and Dart's from then on, however Dart's isolate ends. What an isolate was sent and never took
 * is given back here, once, when that isolate [end]s: Flutter drops an answer to an isolate that is gone, and tells
 * nobody.
 *
 * Dart says both by calling the two [functions], on its own thread and with no message: a take returns before Dart
 * reads a byte of the block, and an end comes after the last take the isolate can make. So nothing here depends on the
 * order two messages arrive in, or on one arriving, and an end needs no word from Flutter: whatever ends an isolate, a
 * hot restart, a Flutter engine that goes or a kill, says so here.
 *
 * There is one for the process and not one for each host, because a block outlives the host that answered it: an
 * isolate takes what it was sent while its Flutter engine detaches. A test makes one of its own.
 */
class BlockDelivery(
    private val functions: BlockFunctions,
) {
    private val lock = Any()
    private var last = 0L

    /** The blocks of each session that has not ended, each with the memory it goes back to. */
    private val sessions = HashMap<Long, HashMap<Long, FrameMemory>>()

    /** Begins a session, whose number no other has or has had, and answers what its Dart isolate is told of it. */
    fun begin(): BlockSessionMessage {
        val session =
            synchronized(lock) {
                last += 1
                sessions[last] = HashMap()
                last
            }
        return BlockSessionMessage(session = session, take = functions.take, end = functions.end)
    }

    /**
     * Takes over the block at [block] of [memory], which a call of [session] is about to be answered with. Answers
     * `false` for a session that has ended, which has no Dart to take it: the block then stays the caller's.
     */
    fun offer(
        session: Long,
        block: Long,
        memory: FrameMemory,
    ): Boolean =
        synchronized(lock) {
            val waiting = sessions[session] ?: return false
            waiting[block] = memory
            true
        }

    /** Makes the block at [block] Dart's, and answers `false` where [session] has no such block to take. */
    fun take(
        session: Long,
        block: Long,
    ): Boolean = synchronized(lock) { sessions[session]?.remove(block) != null }

    /** The Dart isolate of [session] has ended: every block it was sent and did not take goes back, once. */
    fun end(session: Long) {
        val left = synchronized(lock) { sessions.remove(session) } ?: return
        left.forEach { (block, memory) -> memory.free(block) }
    }

    companion object {
        /** The process's own, which every host answers through and Dart reaches as C functions. */
        val process = BlockDelivery(CBlockFunctions)
    }
}

/** Where the two C functions are that Dart calls a [BlockDelivery] by. A test's own has none to call. */
interface BlockFunctions {
    /** The address of `int32_t take(int64_t session, int64_t block)`, which answers 1 for a block that is now Dart's. */
    val take: Long

    /** The address of `void end(void *session)`, as a native finalizer of Dart's calls it. */
    val end: Long
}

/**
 * The process's [BlockDelivery] as C functions, which JNA makes of a Kotlin one, as it does for the parent's own
 * bindings. Each is held here for as long as the process lives, since JNA frees the C function of a callback that the
 * collector takes, and Dart may call either at any time. Neither is made before a session begins: a host is made on
 * the main thread, which has no time for JNA to load.
 */
private object CBlockFunctions : BlockFunctions {
    private val onTake =
        object : TakeCallback {
            override fun callback(
                session: Long,
                block: Long,
            ) = if (BlockDelivery.process.take(session, block)) 1 else 0
        }

    private val onEnd =
        object : EndCallback {
            override fun callback(session: Pointer?) = BlockDelivery.process.end(Pointer.nativeValue(session))
        }

    override val take: Long by lazy { function(onTake) }

    override val end: Long by lazy { function(onEnd) }

    /**
     * Where the C function JNA makes of [callback] is. A Dart thread that is not the runtime's when it calls the
     * function is made so and stays so, until it exits and JNA takes it off again. JNA's default, which takes it off
     * after the call, also does so to a thread that Flutter made the runtime's in between, and Flutter's next call on
     * it then ends the process.
     */
    private fun function(callback: Callback): Long {
        Native.setCallbackThreadInitializer(callback, CallbackThreadInitializer(true, false, "dart-craft"))
        return Pointer.nativeValue(CallbackReference.getFunctionPointer(callback))
    }
}

/** `take`, as JNA reads it: the C types are the Kotlin ones of its one method. */
internal interface TakeCallback : Callback {
    fun callback(
        session: Long,
        block: Long,
    ): Int
}

/** `end`, as JNA reads it. Its argument is the token of Dart's native finalizer, which is a pointer wide. */
internal interface EndCallback : Callback {
    fun callback(session: Pointer?)
}
