import Foundation
import os

/// The blocks of native memory this process has answered Dart with and Dart has not taken yet, by the session of the
/// Dart isolate each was made for.
///
/// A block has one owner at every moment. It is the host's call that made it until it is `offer`ed here, this table's
/// until Dart `take`s it, and Dart's from then on, however Dart's isolate ends. What an isolate was sent and never
/// took is given back here, once, when that isolate `end`s: Flutter drops an answer to an isolate that is gone, and
/// tells nobody.
///
/// Dart says both by calling two C functions, on its own thread and with no message: a take returns before Dart reads a
/// byte of the block, and an end comes after the last take the isolate can make. So nothing here depends on the order
/// two messages arrive in, or on one arriving, and an end needs no word from Flutter: whatever ends an isolate, a hot
/// restart, a Flutter engine that goes or a kill, says so here.
///
/// There is one for the process and not one for each host, because a block outlives the host that answered it: an
/// isolate takes what it was sent while its Flutter engine detaches. A test makes one of its own.
final class BlockDelivery: Sendable {
    /// The process's own, which every host answers through and Dart reaches as C functions.
    static let process = BlockDelivery()

    private struct State {
        var last: Int64 = 0
        /// The blocks of each session that has not ended, each with the memory it goes back to. A block is held by
        /// its address, since a pointer may not be kept where several threads reach it.
        var sessions: [Int64: [Int64: any FrameMemory]] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Begins a session, whose number no other has or has had, and answers what its Dart isolate is told of it.
    func begin() -> BlockSessionMessage {
        let session = state.withLock { held -> Int64 in
            held.last += 1
            held.sessions[held.last] = [:]
            return held.last
        }
        return BlockSessionMessage(
            session: session, take: Int64(Int(bitPattern: unsafeBitCast(takeFunction, to: UnsafeRawPointer.self))),
            end: Int64(Int(bitPattern: unsafeBitCast(endFunction, to: UnsafeRawPointer.self))))
    }

    /// Takes over the block at `block` of `memory`, which a call of `session` is about to be answered with. Answers
    /// false for a session that has ended, which has no Dart to take it: the block then stays the caller's.
    func offer(session: Int64, block: Int64, memory: any FrameMemory) -> Bool {
        state.withLock { held in
            guard held.sessions[session] != nil else { return false }
            held.sessions[session]?[block] = memory
            return true
        }
    }

    /// Makes the block at `block` Dart's, and answers false where `session` has no such block to take.
    func take(session: Int64, block: Int64) -> Bool {
        state.withLock { $0.sessions[session]?.removeValue(forKey: block) != nil }
    }

    /// The Dart isolate of `session` has ended: every block it was sent and did not take goes back, once.
    func end(session: Int64) {
        let left = state.withLock { $0.sessions.removeValue(forKey: session) } ?? [:]
        for (address, memory) in left {
            if let block = UnsafeMutableRawPointer(bitPattern: Int(address)) { memory.free(block) }
        }
    }
}

/// `int32_t take(int64_t session, int64_t block)`, which answers 1 for a block that is now Dart's.
private let takeFunction: @convention(c) (Int64, Int64) -> Int32 = { session, block in
    BlockDelivery.process.take(session: session, block: block) ? 1 : 0
}

/// `void end(void *session)`, as a native finalizer of Dart's calls it: its token is a pointer wide.
private let endFunction: @convention(c) (UnsafeMutableRawPointer?) -> Void = { session in
    BlockDelivery.process.end(session: Int64(Int(bitPattern: session)))
}
