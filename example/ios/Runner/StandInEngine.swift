import CraftBridge
import Foundation
import dart_craft

/// The noun the stand-in engine registers under.
let standInNoun = "stand-in"

/// An engine that is no Craft app's, for the bridge's own tests and the example app: it is registered through the
/// same registry a Craft plugin uses. Like the parent's engine it has one queue of its own, which runs every call
/// and resumes the caller from it.
///
/// Its methods, by the keys of their JSON parameters:
/// - `echo`: answers the parameters as they came.
/// - `fail` (`kind`, `detail`, `command`, `step`): refuses with the parent's error of that kind.
/// - `work` (`ms`): holds the engine's queue for that long.
/// - `big` (`bytes`): answers a JSON string of about that size, which it keeps.
/// - `threads`: answers whether the last `recovery` ran on the main thread, under `recoveryOnMain`, or `null`
///   before one. It is what a test on a device can read of the bridge's threads here.
/// - anything else: refuses with the `notFound` kind.
final class StandInEngine: BridgeEngine, @unchecked Sendable {
  private let queue = DispatchQueue(label: "stand-in-engine")
  private var big: [Int: String] = [:]
  private(set) var isShutDown = false
  private let recovered = NSLock()
  private var onMain: Bool?

  /// Whether the last `recovery` ran on the main thread. It is the one call of an engine that does not suspend, so
  /// it runs on the thread of the bridge's body that made it, which a body isolated to the main actor would make
  /// the main thread. An `async` call shows nothing of the kind: Swift runs it off every actor, whoever calls.
  var recoveryRanOnMain: Bool? { recovered.withLock { onMain } }

  func request(_ method: String, params: String) async throws -> String {
    try await onEngineQueue { try self.answer(method, params) }
  }

  func mcp(_ line: String) async throws -> String? {
    try await onEngineQueue { line.isEmpty ? nil : "re:" + line }
  }

  func recovery() throws -> EngineRecovery {
    recovered.withLock { onMain = Thread.isMainThread }
    return EngineRecovery(
      removed: ["removed"], untouched: ["untouched"],
      refused: [EngineRecoveryNote(path: "refused", reason: "a link")],
      failed: [EngineRecoveryNote(path: "failed", reason: "busy")], journal: ["journal"])
  }

  func shutDown() async throws {
    try await onEngineQueue { self.isShutDown = true }
  }

  private func answer(_ method: String, _ text: String) throws -> String {
    if isShutDown { throw CraftError.Internal(detail: "the engine has been shut down") }
    guard
      let params = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    else { throw CraftError.InvalidParams(detail: "the parameters are no object") }
    switch method {
    case "echo": return text
    case "fail": throw refusal(params)
    case "work":
      let ms = params["ms"] as? Int ?? 0
      Thread.sleep(forTimeInterval: Double(ms) / 1000)
      return "{\"worked\":\(ms)}"
    case "big":
      let bytes = params["bytes"] as? Int ?? 0
      if let kept = big[bytes] { return kept }
      let made = "\"" + String(repeating: "x", count: bytes) + "\""
      big[bytes] = made
      return made
    case "threads":
      let onMain = recoveryRanOnMain.map { $0 ? "true" : "false" } ?? "null"
      return "{\"recoveryOnMain\":\(onMain)}"
    default: throw CraftError.NotFound(detail: "no method \(method)")
    }
  }

  private func refusal(_ params: [String: Any]) -> any Error {
    let detail = params["detail"] as? String ?? "the detail"
    switch params["kind"] as? String {
    case "invalidParams": return CraftError.InvalidParams(detail: detail)
    case "commandFailed":
      return CraftError.CommandFailed(
        command: params["command"] as? String ?? "layer.new", detail: detail,
        step: (params["step"] as? Int).map { UInt32($0) })
    case "notFound": return CraftError.NotFound(detail: detail)
    case "unsupported": return CraftError.Unsupported(detail: detail)
    case "cancelled": return CraftError.Cancelled
    case "io": return CraftError.Io(detail: detail)
    case "gpu": return CraftError.Gpu(detail: detail)
    case "internal": return CraftError.Internal(detail: detail)
    default: return NSError(domain: "stand-in", code: 1, userInfo: [NSLocalizedDescriptionKey: "no such kind"])
    }
  }

  /// Runs `work` on the engine's queue and resumes the caller from it, as the parent's engine answers.
  private func onEngineQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { caller in
      queue.async {
        caller.resume(with: Result { try work() })
      }
    }
  }

  /// Registers the stand-in under its noun: the one thing an app's engine plugin does at attach.
  static func register() {
    EngineRegistry.register(standInNoun) { _, _ in StandInEngine() }
  }
}
