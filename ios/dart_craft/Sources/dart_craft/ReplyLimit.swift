/// The most bytes of reply the bridge carries, the same number as Kotlin's `MAX_REPLY_BYTES` and Dart's
/// `maxReplyBytes` (a test holds the three to one number).
///
/// Below `nativeReplyBytes` a reply is held several times over on its way to Dart: as the engine's text, as its bytes,
/// in the codec's buffer and in the memory the channel hands the engine; above it, as the engine's text and one block
/// of native memory. What bounds it on a phone is the memory the system lets an app use:
/// an iPhone 12 Pro, which allows about 3.2 GB, walked up the sizes through 384 MB at a peak of 2.2 GB, and the next,
/// 448 MB, never answered, with the app's Dart stopped and no error to read. The number is the one the Android side
/// needs, which is far smaller, so it leaves an iPhone with room for an app that holds much of its own.
let maxReplyBytes = 16 * 1024 * 1024

/// The most bytes of reply that cross as bytes, the same number as Kotlin's `NATIVE_REPLY_BYTES` and Dart's
/// `nativeReplyBytes` (a test holds the three to one number). A longer reply crosses as the address of native memory,
/// as a frame does, so that the channel's own copies of it, which hold it several times over on its way to Dart, are
/// never made.
let nativeReplyBytes = 1024 * 1024

/// The most bytes of UTF-8 each text of a failure carries, the same number as Kotlin's `MAX_FAILURE_TEXT_BYTES` and
/// Dart's `maxFailureTextBytes`. A failure's words are the engine's and can be of any length, and they cross by the same
/// channel as a reply, so a failure that held a whole oversized text would end the app the limit protects. A sentence
/// for a person fits many times over, and the kind of the failure, which is what an app acts on, is never cut.
let maxFailureTextBytes = 64 * 1024

/// The bridge's refusal of a reply of `size` bytes, with both numbers as data for an app to act on.
private func replyTooLarge(size: Int, limit: Int) -> PigeonError {
    PigeonError(
        code: "reply-too-large",
        message: "the reply is \(size) bytes, over the \(limit) bytes the bridge carries",
        details: ["size": Int64(size), "limit": Int64(limit)])
}

extension String {
    /// Refuses a reply of this text that is more than `limit` bytes as the bridge's own `reply-too-large`, naming the
    /// reply's size and the limit. The text's length in UTF-8 is read from the string, so a reply the bridge will not
    /// carry is never copied.
    func refuseIfOver(_ limit: Int = maxReplyBytes) throws {
        let size = utf8.count
        if size > limit { throw replyTooLarge(size: size, limit: limit) }
    }

    /// This text, or as much of it as fits in `limit` bytes of UTF-8 with a note that it was cut. The note counts
    /// toward the limit, so a text already cut is left as it is, however many times a failure passes through here.
    func heldToFailureLimit(_ limit: Int = maxFailureTextBytes) -> String {
        guard utf8.count > limit else { return self }
        let note = " [cut: a failure's text crosses as at most \(limit) bytes]"
        // A slice rounds an index inside a character's bytes down to where that character starts.
        let end = utf8.index(utf8.startIndex, offsetBy: limit - note.utf8.count)
        return String(self[..<end]) + note
    }
}

extension PigeonError {
    /// This failure with each of its texts held to `maxFailureTextBytes`.
    func heldToFailureLimit() -> PigeonError {
        let parts = (details as? [String: any Sendable])?.mapValues { part -> any Sendable in
            (part as? String)?.heldToFailureLimit() ?? part
        }
        return PigeonError(code: code, message: message?.heldToFailureLimit(), details: parts ?? details)
    }
}

extension RecoveryMessage {
    /// This report, refused as a reply is when its texts together are more than `limit` bytes of UTF-8. A list of paths
    /// cut short would say something untrue about what a start did, so the report crosses whole or not at all.
    func refusedIfOver(_ limit: Int = maxReplyBytes) throws -> RecoveryMessage {
        let size = textBytes
        if size > limit { throw replyTooLarge(size: size, limit: limit) }
        return self
    }

    /// The bytes of UTF-8 of every text of this report.
    var textBytes: Int {
        let texts = removed + untouched + journal + (refused + failed).flatMap { [$0.path, $0.reason] }
        return texts.reduce(0) { $0 + $1.utf8.count }
    }
}
