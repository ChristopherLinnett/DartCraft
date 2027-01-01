import CraftBridge
import Foundation

/// The method of an engine's own method table that answers a preview's frame request, under the name the parent's SDK
/// of such an engine gives its typed call.
public let previewRequestMethod = "previewRequest"

/// A preview's frame requests as the engine answers them itself, for a plugin whose engine has a
/// `previewRequestMethod`: the plugin writes none and the core writes none, since the request a frame is drawn from is
/// the engine's own text, passed on as it is.
///
/// What is asked is the preview's source, the method's own parameters but the three the core adds for each frame:
/// `time` in seconds (the double the pacer chose, written so that it reads back as the same double), and `width` and
/// `height` of the box the content is fitted in. Of the answer the core reads `requestText`, `contentWidth` and
/// `contentHeight`, and nothing else it holds.
public struct EnginePreviewRequests: PreviewRequests {
    /// What the core reads of the method's answer. The decoder takes each by its type alone: no number is made of a
    /// text or of a truth value, and none is cut to a whole one.
    private struct Answer: Decodable {
        let requestText: String
        let contentWidth: Int32
        let contentHeight: Int32
    }

    private let ask: ParentEngineDoor.RequestWithTurnCall

    /// Requests that are asked of the engine through `ask`, which sends one request and answers its reply's JSON text:
    /// each in order, whatever turn it is asked on.
    public init(ask: @escaping ParentEngineDoor.RequestCall) {
        self.init(askWithTurn: { method, params, _ in try await ask(method, params) })
    }

    /// Requests that are asked of the engine through `askWithTurn`, each on the turn it is asked on.
    public init(askWithTurn: @escaping ParentEngineDoor.RequestWithTurnCall) {
        ask = askWithTurn
    }

    /// The engine's request for a frame of `source` at `seconds`, fitted inside `width` x `height`, asked in order.
    public nonisolated func previewParams(source: Data, seconds: Double, width: Int, height: Int) async throws
        -> PreviewParams
    {
        try await previewParams(source: source, seconds: seconds, width: width, height: height, turn: .inOrder)
    }

    /// The engine's request for a frame of `source` at `seconds`, fitted inside `width` x `height`, asked on `turn`.
    ///
    /// - Throws: `CraftError.InvalidParams` for a source that is no text in braces or a time that is no finite number,
    ///   `CraftError.Internal` for an answer without the request and the size, and whatever the engine refuses the
    ///   request with, a source that is no JSON and `CraftError.Busy` as `turn` says among it.
    public nonisolated func previewParams(
        source: Data, seconds: Double, width: Int, height: Int, turn: PreviewTurn
    ) async throws -> PreviewParams {
        guard seconds.isFinite else {
            throw CraftError.InvalidParams(detail: "a preview's time is no finite number")
        }
        let params = try Self.params(source: source, seconds: seconds, width: width, height: height)
        let reply = try await ask(previewRequestMethod, params, turn)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: Data(reply.utf8)) else {
            // The words the parent's SDKs refuse such an answer with.
            throw CraftError.Internal(
                detail: "the engine's `\(previewRequestMethod)` answered a document without a request and a pixel size")
        }
        return PreviewParams(
            params: answer.requestText, contentWidth: Int(answer.contentWidth),
            contentHeight: Int(answer.contentHeight))
    }

    /// The method's parameters: `source` with the frame's three fields written after its own.
    ///
    /// The source is joined to as the text it is and never read here, so that one reader says what a source is, on both
    /// platforms: the engine's own, which reads every call's parameters. What it refuses, it refuses in its own words:
    /// the joined text is JSON only where the source is a JSON object by itself.
    private static func params(source: Data, seconds: Double, width: Int, height: Int) throws -> String {
        guard let fields = fields(of: source) else {
            throw CraftError.InvalidParams(detail: "a preview's source is no JSON object")
        }
        let comma = fields.utf8.allSatisfy(isSpace) ? "" : ","
        return #"{\#(fields)\#(comma)"time":\#(seconds),"width":\#(width),"height":\#(height)}"#
    }

    /// What stands between the braces of `source`, or nil for bytes that are no UTF-8 text in braces.
    private static func fields(of source: Data) -> String? {
        guard let first = source.firstIndex(where: { !isSpace($0) }),
            let last = source.lastIndex(where: { !isSpace($0) }),
            first < last, source[first] == UInt8(ascii: "{"), source[last] == UInt8(ascii: "}")
        else { return nil }
        let bytes = source[source.index(after: first)..<last]
        let text = String(decoding: bytes, as: UTF8.self)
        // A byte that is no UTF-8 is another character once it is decoded.
        return text.utf8.elementsEqual(bytes) ? text : nil
    }

    /// Whether `byte` is JSON's own white space, and no other.
    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") || byte == UInt8(ascii: "\n")
            || byte == UInt8(ascii: "\r")
    }
}
