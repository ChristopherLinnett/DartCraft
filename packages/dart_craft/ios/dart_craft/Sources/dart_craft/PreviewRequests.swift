import CraftBridge
import Foundation

/// What a Craft plugin answers for a preview of its engine. An engine that can be previewed conforms to this beside
/// `BridgeEngine`, so the object a plugin's starter answers is all the core holds; an engine that does not is
/// refused a preview by name.
///
/// A plugin whose engine's method table has a `previewRequest` conforms to none of this: it answers
/// `asPreviewingBridgeEngine()`, whose `EnginePreviewRequests` asks the engine. This is for an engine whose SDK
/// answers no such request.
///
/// The core hands a preview's source from Dart to this as it is, and passes the request this answers to the engine's
/// own `frame` as it is: whoever answers this alone knows what either holds.
public protocol PreviewRequests: Sendable {
    /// The engine request that draws `source` at `seconds` with the content's own alpha and without its background,
    /// fitted inside `width` x `height` and never above the content's own pixels, with the content's own pixel size.
    /// Called once per frame, from tasks that are never on the main actor.
    nonisolated func previewParams(source: Data, seconds: Double, width: Int, height: Int) async throws -> PreviewParams

    /// The same, where what this asks the engine, it asks on `turn`, so that a frame that is not to wait behind a long
    /// job of the engine's does not wait here either. This is the one the core calls.
    nonisolated func previewParams(source: Data, seconds: Double, width: Int, height: Int, turn: PreviewTurn)
        async throws -> PreviewParams
}

extension PreviewRequests {
    /// What requests that know no turn answer: theirs, asked as they ask it.
    public nonisolated func previewParams(
        source: Data, seconds: Double, width: Int, height: Int, turn: PreviewTurn
    ) async throws -> PreviewParams {
        try await previewParams(source: source, seconds: seconds, width: width, height: height)
    }
}

/// One frame's request as the engine's JSON text, `params`, and the pixel size of the content it draws, which sets
/// the size the texture has in use.
public struct PreviewParams: Sendable {
    /// The frame's request, as the engine's JSON text.
    public let params: String
    /// How many pixels wide the content is.
    public let contentWidth: Int
    /// How many pixels high the content is.
    public let contentHeight: Int

    /// The request `params` for content of `contentWidth` by `contentHeight` pixels.
    public init(params: String, contentWidth: Int, contentHeight: Int) {
        self.params = params
        self.contentWidth = contentWidth
        self.contentHeight = contentHeight
    }
}
