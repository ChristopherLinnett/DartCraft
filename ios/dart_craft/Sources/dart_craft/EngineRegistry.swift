import CraftBridge
import Foundation
import os

/// What the core needs of any Craft app's engine, and nothing more: the core names no Craft app. A Craft plugin
/// adapts its engine to this.
///
/// Every call throws the parent's `CraftError`, or nothing: the bridge hands any other failure to Dart as an
/// internal one.
public protocol BridgeEngine: Sendable {
  /// Runs `method` with `params`, both the engine's JSON text, and answers its JSON text.
  func request(_ method: String, params: String) async throws -> String

  /// Hands the engine one line of an MCP transport; answers the line it replies with, or nil for none.
  func mcp(_ line: String) async throws -> String?

  /// What the engine's start did about the files a killed export left behind.
  func recovery() throws -> EngineRecovery

  /// Ends the engine: every later call of it fails.
  func shutDown() async throws
}

/// One path an engine's start did not delete, and why.
public struct EngineRecoveryNote: Sendable, Equatable {
  /// The path, as text.
  public var path: String
  /// Why the start did not delete it.
  public var reason: String

  /// A note for `path`, left as it was for `reason`.
  public init(path: String, reason: String) {
    self.path = path
    self.reason = reason
  }
}

/// What an engine's start did about the files a killed export left behind.
public struct EngineRecovery: Sendable, Equatable {
  /// Listed files the killed exports wrote, now deleted, then the folders they made for them.
  public var removed: [String]
  /// Listed files still as they were, and folders that hold something the export did not write.
  public var untouched: [String]
  /// Listed paths the start refused to touch, with why.
  public var refused: [EngineRecoveryNote]
  /// Listed files and folders that could not be deleted, with why.
  public var failed: [EngineRecoveryNote]
  /// What the start found about the journal files themselves.
  public var journal: [String]

  /// A report of what the start did.
  public init(
    removed: [String] = [], untouched: [String] = [], refused: [EngineRecoveryNote] = [],
    failed: [EngineRecoveryNote] = [], journal: [String] = []
  ) {
    self.removed = removed
    self.untouched = untouched
    self.refused = refused
    self.failed = failed
    self.journal = journal
  }
}

/// Whether an engine is asked to find a GPU when it starts.
public enum EngineGpu: Sendable {
  /// Ask the platform's backend for a device.
  case preferred
  /// Render on the CPU without asking.
  case cpuOnly
}

/// How a Craft app's engine starts: the one thing a Craft plugin tells the core about its engine. It starts the
/// engine in `folders` asking for a GPU as `gpu` says, and never blocks the thread it is awaited on.
public typealias EngineStarter = @Sendable (Folders, EngineGpu) async throws -> any BridgeEngine

/// The starters of the Craft apps' engines, keyed by the app's noun (`effects`), so each plugin registers its own
/// and two plugins never overwrite one another.
///
/// The registry belongs to the process, not to a Flutter engine: a plugin registers once for every Flutter engine
/// of the process, so a detach that took a starter away would take it from the others. Nothing ever removes one.
/// A lock guards the map, because plugins register on the platform thread and a call looks one up on another.
public enum EngineRegistry {
  private static let starters = OSAllocatedUnfairLock(initialState: [String: EngineStarter]())

  /// Registers `starter` for `noun`. Registering a noun again changes nothing, so a plugin may register on every
  /// attach; a starter holds no state, so the first is as good as any.
  public static func register(_ noun: String, _ starter: @escaping EngineStarter) {
    starters.withLock { held in
      if held[noun] == nil { held[noun] = starter }
    }
  }

  /// The starter registered for `noun`, or nil.
  static func starter(for noun: String) -> EngineStarter? {
    starters.withLock { $0[noun] }
  }
}
