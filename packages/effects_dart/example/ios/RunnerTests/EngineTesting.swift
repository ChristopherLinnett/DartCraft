import Flutter
import Foundation
import Testing

@testable import dart_craft

/// What the tests over a real engine share: the engine the app's own registration starts, and the engine's commands,
/// both through the host Pigeon calls.
extension CraftBridgeHost {
    /// The noun the plugin registers its engine's starter under, which Dart's `EffectsEngine.start` names.
    static let effectsNoun = "effects"

    /// Starts an engine through the registration Dart's calls rely on, the app's own, which Flutter runs as it makes the
    /// app's Flutter engine: so this waits for it, makes no Flutter engine of its own, and fails where the app registers
    /// nothing. On a device that takes a profile build (the package's `AGENTS.md`, §6).
    func startEffects(gpu: GpuChoiceMessage) async throws -> Int64 {
        for _ in 0..<300 where EngineRegistry.starter(for: Self.effectsNoun) == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(
            EngineRegistry.starter(for: Self.effectsNoun) != nil, "the app's own Flutter engine registered the plugin")
        return try await startEngine(noun: Self.effectsNoun, options: StartMessage(folders: nil, gpu: gpu))
    }

    /// Runs the engine's command `command` with `params` through the engine's `exec`, as the Dart facade sends it, and
    /// answers the reply's object.
    @discardableResult
    func exec(
        _ command: String, _ params: [String: Any], on engine: Int64, session: Int64
    ) async throws -> [String: Any] {
        let step = try JSONSerialization.data(withJSONObject: ["command": command, "params": params])
        let reply = try await request(
            session: session, handle: engine, method: "exec", params: FlutterStandardTypedData(bytes: step))
        let bytes = try #require(reply.bytes?.data, "the reply to \(command) crossed in the message")
        return try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any], "the reply to \(command)")
    }
}
