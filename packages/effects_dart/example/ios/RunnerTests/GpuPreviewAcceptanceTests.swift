import CoreVideo
import CraftBridge
import CraftBridgeEffects
import Flutter
import Foundation
import Testing
import os

@testable import dart_craft

/// The readback of `preview_test.dart` with the engine's GPU preferred, held where iOS alone runs: that test runs on
/// both platforms and asks neither which it is on, so it takes a preview that starts on frames, as Android's may. On
/// iOS an engine with its GPU preferred starts its preview on the GPU feed and draws the frame read back there, and
/// this fails by name where it does not. The scene is made through what the Dart test's calls reach natively: the
/// plugin's registration of the engine, which the app's own Flutter engine runs, and the host and the preview the
/// core's plugin makes, called as Pigeon calls them. Its figures and the pixels the texture is held to are the ones the
/// Dart test reads, from the one asset both read.
///
/// Beside it, the same engine refuses a preview's frame because no surface is attached, and what the call and the lost
/// preview's status carry names the reason the parent reads in that refusal.
@Suite(.timeLimit(.minutes(2))) struct GpuPreviewAcceptanceTests {
    /// The noun the plugin registers its engine's starter under, which Dart's `EffectsEngine.start` names.
    private static let noun = "effects"

    @Test func aPreviewOfAnEngineWithItsGpuPreferredStartsOnTheGpuFeedAndItsTextureHoldsTheScene() async throws {
        let scene = try SceneFigures.read()
        // The registration Dart's calls rely on is the app's own, which Flutter runs as it makes the app's Flutter
        // engine, so the case waits for it, makes no Flutter engine of its own, and fails where the app registers
        // nothing. On a device that takes a profile build (the package's `AGENTS.md`, §6).
        for _ in 0..<300 where EngineRegistry.starter(for: Self.noun) == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(
            EngineRegistry.starter(for: Self.noun) != nil, "the app's own Flutter engine registered the plugin")
        let textures = KeptTextures()
        let plugin = DartCraftPlugin(textures: textures)
        let told = Told()
        plugin.previewSender.onListen(
            withArguments: nil, sink: PigeonEventSink<PreviewEventMessage>({ told.hear($0 as? PreviewEventMessage) }))
        let host = plugin.host
        let session = try await host.beginSession().session
        let engine = try await host.startEngine(noun: Self.noun, options: StartMessage(folders: nil, gpu: .preferred))

        let made = try await exec(
            "comp.new", ["width": scene.width, "height": scene.height], on: engine, of: host, session: session)
        let comp = try #require(made["comp"] as? Int, "the made composition: \(made)")
        _ = try await exec(
            "layer.newSolid", ["color": scene.solid.color, "width": scene.solid.width, "height": scene.solid.height],
            on: engine, of: host, session: session)
        let preview = try await host.createPreview(
            session: session, handle: engine,
            size: PreviewSizeMessage(width: Int64(scene.width), height: Int64(scene.height)))
        try #require(preview.feed == .gpu, "the preview of an engine with its GPU preferred starts on the GPU feed")
        let source = FlutterStandardTypedData(bytes: try JSONSerialization.data(withJSONObject: ["comp": comp]))
        let answer = try await host.showPreview(
            preview: preview.preview, token: 1, source: source, seconds: scene.shownAt)
        #expect(answer.shown?.seconds == scene.shownAt)
        // The show is answered once what it told is sent, so its frame's status is here.
        #expect(told.statuses.last.flatMap(\.feed) == .gpu, "the feed that drew the frame read below")

        let buffer = try #require(textures.newest(preview.textureId), "the texture holds the shown frame")
        #expect(CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA)
        #expect(CVPixelBufferGetWidth(buffer) == scene.width && CVPixelBufferGetHeight(buffer) == scene.height)
        scene.expectPixel(
            try pixel(of: buffer, x: scene.width / 2, y: scene.height / 2), scene.pixels.solid, "the middle")
        scene.expectPixel(try pixel(of: buffer, x: 0, y: 0), scene.pixels.nothing, "the corner")

        try await host.endPreview(preview: preview.preview)
        try await host.shutDown(handle: engine)
    }

    /// The bridge has the engine attach a buffer and present into it in one call, so no preview of it presents with no
    /// surface. The engine's door here is the plugin's but for that call, which, once the first frame has kept the
    /// preview on the GPU, presents into a slot of the engine's own that has been let go.
    @Test func aFramePresentedWithNoSurfaceAttachedIsRefusedWithTheReasonNoSurface() async throws {
        let noun = "effects-no-surface"
        EngineRegistry.register(noun) { folders, gpu in
            let engine = try await EffectsEngine.start(folders: folders, gpu: gpu.parentChoice)
            let isFirst = OSAllocatedUnfairLock(initialState: true)
            return ParentEngineDoor(
                request: engine.requestJSON, mcp: engine.mcp, frame: engine.frameJSON(params:format:),
                job: engine.jobJSON, recovery: engine.recovery, shutDown: engine.shutDown,
                previewInto: { params, buffer, turn in
                    let first = isFirst.withLock { first in
                        defer { first = false }
                        return first
                    }
                    if first { return try await engine.previewShownJSON(params: params, into: buffer, turn: turn) }
                    let slot = try await engine.attachPreviewSlot(buffer, turn: turn)
                    try await slot.detach(turn: turn)
                    return try await slot.presentShown(params: params, turn: turn)
                }, endPreview: engine.endPreview(turn:)
            ).asPreviewingBridgeEngine()
        }
        let plugin = DartCraftPlugin(textures: KeptTextures())
        let told = Told()
        plugin.previewSender.onListen(
            withArguments: nil, sink: PigeonEventSink<PreviewEventMessage>({ told.hear($0 as? PreviewEventMessage) }))
        let host = plugin.host
        let session = try await host.beginSession().session
        let engine = try await host.startEngine(noun: noun, options: StartMessage(folders: nil, gpu: .preferred))
        _ = try await exec("comp.new", ["width": 64, "height": 64], on: engine, of: host, session: session)
        let preview = try await host.createPreview(
            session: session, handle: engine, size: PreviewSizeMessage(width: 64, height: 64))
        let source = FlutterStandardTypedData(bytes: Data("{}".utf8))
        #expect(try await host.showPreview(preview: preview.preview, token: 1, source: source, seconds: 0).shown != nil)
        let refused = await #expect(throws: PigeonError.self) {
            _ = try await host.showPreview(preview: preview.preview, token: 2, source: source, seconds: 0)
        }
        #expect(refused?.code == "gpu")
        #expect((refused?.details as? [String: any Sendable])?["reason"] as? String == "noSurface")
        // The show is answered once what it told is sent, so the status of its loss is here.
        #expect(told.statuses.last?.state == .lost && told.statuses.last?.failure?.reason == "noSurface")
        try await host.endPreview(preview: preview.preview)
        try await host.shutDown(handle: engine)
    }

    /// Runs the engine's command `command` with `params` through the engine's `exec`, as the Dart facade sends it, and
    /// answers the reply's object.
    private func exec(
        _ command: String, _ params: [String: Any], on engine: Int64, of host: CraftBridgeHost, session: Int64
    ) async throws -> [String: Any] {
        let step = try JSONSerialization.data(withJSONObject: ["command": command, "params": params])
        let reply = try await host.request(
            session: session, handle: engine, method: "exec", params: FlutterStandardTypedData(bytes: step))
        let bytes = try #require(reply.bytes?.data, "the reply to \(command) crossed in the message")
        return try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any], "the reply to \(command)")
    }

    /// The pixel at `x`, `y` of a 32-bit BGRA `buffer`.
    private func pixel(of buffer: CVPixelBuffer, x: Int, y: Int) throws -> SceneFigures.Pixel {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer), "the texture's buffer has its bytes in memory")
        let at = base.advanced(by: y * CVPixelBufferGetBytesPerRow(buffer) + x * 4).assumingMemoryBound(to: UInt8.self)
        return SceneFigures.Pixel(b: Int(at[0]), g: Int(at[1]), r: Int(at[2]), a: Int(at[3]))
    }
}

/// The scene of the preview's integration tests, and the pixels its readback is held to, as the app's asset holds
/// them: `preview_scene.dart` reads the same file from the app's assets, and this from the app's bundle, where Flutter
/// put it.
struct SceneFigures: Decodable {
    struct Solid: Decodable {
        let color: String
        let width: Int
        let height: Int
    }

    /// One pixel as it reads back: blue, green, red and alpha, each colour multiplied by its alpha.
    struct Pixel: Decodable, CustomStringConvertible {
        let b: Int
        let g: Int
        let r: Int
        let a: Int

        var description: String { "(b: \(b), g: \(g), r: \(r), a: \(a))" }
    }

    struct Pixels: Decodable {
        let solid: Pixel
        let nothing: Pixel
    }

    let width: Int
    let height: Int
    let solid: Solid
    let shownAt: Double
    let pixels: Pixels
    let tolerance: Int

    /// The asset `preview_scene.dart` names `sceneAsset`.
    static let asset = "assets/preview_scene.json"

    static func read() throws -> SceneFigures {
        let key = FlutterDartProject.lookupKey(forAsset: asset)
        let file = try #require(Bundle.main.url(forResource: key, withExtension: nil), "the app holds \(asset)")
        return try JSONDecoder().decode(SceneFigures.self, from: Data(contentsOf: file))
    }

    /// Holds each channel of `read` to `wanted` within the scene's tolerance, naming `what` was read.
    func expectPixel(_ read: Pixel, _ wanted: Pixel, _ what: String) {
        for (channel, have, want) in [
            ("b", read.b, wanted.b), ("g", read.g, wanted.g), ("r", read.r, wanted.r),
            ("a", read.a, wanted.a),
        ] {
            #expect(abs(have - want) <= tolerance, "\(what)'s \(channel): \(read)")
        }
    }
}

/// Flutter's texture registry as the core's plugin is handed it, which keeps each texture registered, so the test
/// reads back what a preview put in it. Flutter calls it on the main thread only, as the plugin does.
final class KeptTextures: NSObject, FlutterTextureRegistry, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [Int64: any FlutterTexture] = [:]
    private var next: Int64 = 0

    func register(_ texture: any FlutterTexture) -> Int64 {
        lock.withLock {
            next += 1
            kept[next] = texture
            return next
        }
    }

    func textureFrameAvailable(_ textureId: Int64) {}

    func unregisterTexture(_ textureId: Int64) { lock.withLock { kept[textureId] = nil } }

    /// The newest buffer the texture under `id` was given.
    func newest(_ id: Int64) -> CVPixelBuffer? {
        lock.withLock { kept[id] }?.copyPixelBuffer()?.takeRetainedValue()
    }
}

/// The statuses the previews told, in the order they were sent.
final class Told: @unchecked Sendable {
    private let lock = NSLock()
    private var heard: [PreviewStatusMessage] = []

    func hear(_ event: PreviewEventMessage?) {
        guard let status = event?.status else { return }
        lock.withLock { heard.append(status) }
    }

    var statuses: [PreviewStatusMessage] { lock.withLock { heard } }
}
