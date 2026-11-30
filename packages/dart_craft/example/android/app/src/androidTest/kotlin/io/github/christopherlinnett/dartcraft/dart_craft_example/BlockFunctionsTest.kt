package io.github.christopherlinnett.dartcraft.dart_craft_example

import com.sun.jna.Function
import com.sun.jna.Pointer
import io.github.christopherlinnett.dartcraft.BlockDelivery
import io.github.christopherlinnett.dartcraft.FrameMemory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The process's [BlockDelivery] as the two C functions Dart is told of, called as C functions: JNA makes them, and only
 * a device has the native half of it that does.
 */
class BlockFunctionsTest {
    /** Memory that allocates nothing, and says which block it was given back and how often. */
    private class Counting : FrameMemory {
        val frees = HashMap<Long, Int>()

        override fun allocate(size: Long) = 0L

        override fun copy(
            bytes: ByteArray,
            address: Long,
            offset: Long,
        ) = Unit

        override fun free(address: Long) {
            frees.merge(address, 1, Int::plus)
        }
    }

    private val memory = Counting()

    @Test fun theTwoFunctionsAreTheProcessesOwnDelivery() {
        val begun = BlockDelivery.process.begin()
        assertTrue(begun.take != 0L && begun.end != 0L)
        assertNotEquals(begun.take, begun.end)
        for (block in listOf(TAKEN, LEFT)) assertTrue(BlockDelivery.process.offer(begun.session, block, memory))
        val take = Function.getFunction(Pointer(begun.take))
        assertEquals(1, take.invokeInt(arrayOf<Any>(begun.session, TAKEN)))
        assertEquals(0, take.invokeInt(arrayOf<Any>(begun.session, TAKEN)))
        Function.getFunction(Pointer(begun.end)).invokeVoid(arrayOf<Any>(Pointer(begun.session)))
        assertEquals(mapOf(LEFT to 1), memory.frees)
        assertEquals(0, take.invokeInt(arrayOf<Any>(begun.session, LEFT)))
    }

    @Test fun everySessionIsToldTheSameTwoFunctions() {
        val first = BlockDelivery.process.begin()
        val second = BlockDelivery.process.begin()
        assertNotEquals(first.session, second.session)
        assertEquals(listOf(first.take, first.end), listOf(second.take, second.end))
    }

    private companion object {
        const val TAKEN = 0x1000L
        const val LEFT = 0x2000L
    }
}
