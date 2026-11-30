import Flutter
import Foundation

/// A reply as it leaves a body: bytes the channel carries, or native memory, in a type that is `Sendable`, which
/// Flutter's typed data is not.
struct Reply: Sendable, Equatable {
    /// The reply's bytes, for a reply of at most `nativeReplyBytes`.
    var bytes: Data?
    /// Where the reply's native memory is, or 0 when it is in `bytes`.
    var address: Int64
    /// How many bytes the reply is.
    var byteLength: Int64

    /// A reply that crosses as `bytes`.
    static func held(_ bytes: Data) -> Reply { Reply(bytes: bytes, address: 0, byteLength: Int64(bytes.count)) }

    /// What crosses.
    var message: ReplyMessage {
        ReplyMessage(bytes: bytes.map { FlutterStandardTypedData(bytes: $0) }, address: address, byteLength: byteLength)
    }
}

/// What a reply is refused with whose Dart has ended when its answer is about to be sent.
let replyEndedWords = "the Dart isolate this reply was made for has ended"

extension String {
    /// This text, an engine's reply, copied once into a block of `memory` as what tells Dart where it is: its UTF-8,
    /// which a native string holds already, so nothing is made in between.
    ///
    /// The block is the call's until its answer is sent. So whatever ends this without an answer gives the block back
    /// here, once: a copy that fails, a cancel that lands after it, and a Flutter engine that went while the reply
    /// was made, which `attached` then denies, and which leaves no Dart to take the block over.
    ///
    /// Throws the bridge's own `no-memory` when the C library has none, and `not-started` for a Flutter engine that
    /// has detached.
    func copied(to memory: any FrameMemory, attached: () -> Bool) throws -> Reply {
        var text = self
        let size = text.utf8.count
        guard let block = memory.allocate(size) else {
            throw PigeonError(
                code: "no-memory", message: "there is no memory for a reply of \(size) bytes", details: nil)
        }
        do {
            try text.withUTF8 { utf8 in
                guard let start = utf8.baseAddress else { return }
                try memory.copy(
                    Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: start), count: utf8.count, deallocator: .none),
                    to: block)
            }
            try Task.checkCancellation()
            guard attached() else {
                throw PigeonError(
                    code: "not-started", message: "the Flutter engine this reply was made for has detached",
                    details: nil)
            }
        } catch {
            memory.free(block)
            throw error
        }
        return Reply(bytes: nil, address: Int64(Int(bitPattern: block)), byteLength: Int64(size))
    }
}

extension RecoveryMessage {
    /// The whole of this report as one JSON reply that `reply` makes, when its texts are more than `nativeReplyBytes`
    /// of UTF-8, since a list crosses by the channel; `nil` for a report that crosses as it is.
    func carried(by reply: (String) throws -> Reply) throws -> Reply? {
        guard textBytes > nativeReplyBytes else { return nil }
        func notes(_ notes: [RecoveryNoteMessage]) -> [[String: String]] {
            notes.map { ["path": $0.path, "reason": $0.reason] }
        }
        let report: [String: Any] = [
            "removed": removed, "untouched": untouched, "refused": notes(refused), "failed": notes(failed),
            "journal": journal,
        ]
        return try reply(String(decoding: JSONSerialization.data(withJSONObject: report), as: UTF8.self))
    }
}
