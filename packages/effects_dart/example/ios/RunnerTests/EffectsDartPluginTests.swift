import Darwin
import Foundation
import Testing

/// The plugin's Swift is a registration and nothing else. What it does is read from what the compiler made of it,
/// the object file of its one source, through the toolchain's own `nm`, `objdump` and `swift-demangle`, so the rule
/// holds whatever the source is written as. Where the object is found is read from where this test bundle was built.
@Suite struct EffectsDartPluginTests {
    /// The starter the plugin registers, as Swift names the closure and every piece it cuts the closure into.
    private static let starter = "closure #1 @Sendable (CraftBridgeFFI.Folders, dart_craft.EngineGpu)"

    /// The function `symbol` is part of: the pieces Swift cuts an async function into, and the forwarder of a closure,
    /// are named after it.
    private static func wholeFunction(_ symbol: String) -> String {
        symbol.replacing(
            #/^(\(\d+\) (await|suspend) resume partial function for )?(partial apply forwarder for )?/#, with: "")
    }

    /// What the plugin's object refers to outside itself, each as the demangled name of what it is, up to its
    /// signature: a call, an accessor, a type.
    private func referencesOfThePlugin() throws -> Set<String> {
        let names = try demangledSymbols("-u").filter { !$0.hasPrefix("async function pointer to ") }
        return Set(names.compactMap(Self.owned))
    }

    /// `name` without its signature, when it belongs to the core's or the parent's modules.
    private static func owned(_ name: String) -> String? {
        let modules = ["dart_craft.", "CraftBridge.", "CraftBridgeEffects.", "CraftBridgeFFI."]
        let accessor = "type metadata accessor for "
        let bare = name.hasPrefix("static ") ? String(name.dropFirst("static ".count)) : name
        let subject = bare.hasPrefix(accessor) ? String(bare.dropFirst(accessor.count)) : bare
        guard modules.contains(where: { subject.hasPrefix($0) }) else { return nil }
        let cut = ["(", " :", " ->"].compactMap { bare.range(of: $0)?.lowerBound }.min() ?? bare.endIndex
        return String(bare[..<cut])
    }

    @Test func theCompiledPluginCallsTheCoreForItsRegistryAndItsAdapterAndTheParentForItsStartAndElevenCalls() throws {
        #expect(
            try referencesOfThePlugin() == [
                // The core: where an engine is registered, how a started one is handed to the bridge.
                "dart_craft.EngineRegistry.register",
                "dart_craft.EngineGpu.parentChoice.getter",
                "dart_craft.ParentEngineDoor.init",
                "dart_craft.ParentEngineDoor.asPreviewingBridgeEngine",
                // The parent: its start, the six calls of its generic door, the one that sends a request on a turn,
                // the two of its preview into a buffer, the one that hands a listener the words of its background
                // tasks and the one that starts a job a task of the system holds. The controller handed over beside
                // that one is a stored property of the engine's, which Swift reads without a symbol.
                "CraftBridgeEffects.EffectsEngine.start",
                "CraftBridgeEffects.EffectsEngine.requestJSON",
                "CraftBridgeEffects.EffectsEngine.requestJSONWithTurn",
                "CraftBridgeEffects.EffectsEngine.mcp",
                "CraftBridgeEffects.EffectsEngine.frameJSON",
                "CraftBridgeEffects.EffectsEngine.jobJSON",
                "CraftBridgeEffects.EffectsEngine.recovery",
                "CraftBridgeEffects.EffectsEngine.shutDown",
                "CraftBridgeEffects.EffectsEngine.previewShownJSON",
                "CraftBridgeEffects.EffectsEngine.endPreview",
                "CraftBridgeEffects.EffectsEngine.listenForTasks",
                "CraftBridgeEffects.EffectsEngine.jobJSONHeld",
                // What the start's own default arguments and the engine's type need.
                "CraftBridge.BackgroundPolicy.default.unsafeMutableAddressor",
                "type metadata accessor for CraftBridgeEffects.EffectsEngine",
            ])
    }

    @Test func theCompiledPluginDeclaresOneTypeAndNoStateAndNoEngine() throws {
        let defined = try demangledSymbols("-U")
        // The plugin is the one type of the module, and answers the core as no engine and no preview.
        #expect(
            defined.filter { $0.hasPrefix("nominal type descriptor for ") } == [
                "nominal type descriptor for effects_dart.EffectsDartPlugin"
            ])
        #expect(defined.filter { $0.hasPrefix("protocol conformance descriptor") }.isEmpty)
        // No global or static of its own: Swift writes one as an addressor and a one-time initialisation.
        #expect(
            defined.filter { $0.contains("one-time initialization") || $0.contains("unsafeMutableAddressor") }.isEmpty)
        // The starter keeps nothing: a closure that captured anything would be made with a context, which Swift
        // writes as a forwarder of its own.
        #expect(defined.filter { $0.hasPrefix("partial apply forwarder for " + Self.starter) }.isEmpty)
        #expect(defined.contains { $0.hasPrefix(Self.starter) })
    }

    @Test func theStarterCallsTheParentForItsStartAloneAndHandsTheDoorOverUncalled() throws {
        // A method handed over by its name is called from the implicit closure Swift writes for it, which is no piece
        // of the starter, so a request the starter made itself, or a reply it read, would be a call here.
        let called = try referencesOfTheStarter()
        #expect(
            called == [
                "dart_craft.EngineGpu.parentChoice.getter",
                "dart_craft.ParentEngineDoor.init",
                "dart_craft.ParentEngineDoor.asPreviewingBridgeEngine",
                "CraftBridgeEffects.EffectsEngine.start",
                "type metadata accessor for CraftBridgeEffects.EffectsEngine",
            ])
    }

    @Test func theCompiledPluginHoldsNoCodeButItsRegistrationAndTheMethodsItHandsOver() throws {
        // A person's closure is `closure #n`, and a method handed over by its name is an `implicit closure` Swift
        // writes; so a wrapper of a door's call, which could name a method of the engine in a string no symbol shows,
        // and a helper of any kind, are code this list does not hold. A method of the main actor's handed over, as the
        // buffer preview and its end are, is reached through the accessor Swift writes for the main actor's executor.
        let made = [
            "implicit closure #", "outlined ", "merged ", "ltmp", "default argument 2 of static CraftBridgeEffects",
            "lazy protocol witness table accessor for type Swift.MainActor and conformance Swift.MainActor : Swift.Actor",
        ]
        let own = [
            Self.starter,
            "static effects_dart.EffectsDartPlugin.register(",
            "@objc static effects_dart.EffectsDartPlugin.register(",
            "effects_dart.EffectsDartPlugin.init()",
            "@objc effects_dart.EffectsDartPlugin.init()",
            "effects_dart.EffectsDartPlugin.__allocating_init()",
            "effects_dart.EffectsDartPlugin.__deallocating_deinit",
            "type metadata accessor for effects_dart.EffectsDartPlugin",
        ]
        let code = try codeSymbols()
        #expect(code.contains { $0.hasPrefix(own[0]) })
        #expect(code.filter { name in !(made + own).contains { name.hasPrefix($0) } } == [])
    }

    /// What the plugin's object defines as code, each as the function it is part of.
    private func codeSymbols() throws -> [String] {
        try symbolLines("-U").compactMap { line in
            let words = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard words.count == 3, words[1] == "t" || words[1] == "T" else { return nil }
            return Self.wholeFunction(String(words[2]))
        }
    }

    /// What the starter's own code refers to in the core and the parent, each as `owned` names it: the target of every
    /// relocation `objdump` lists within the starter and its pieces. An async call refers to the function and to its
    /// async function pointer, which name the same call.
    private func referencesOfTheStarter() throws -> Set<String> {
        let object = try pluginObject()
        let command =
            "/usr/bin/xcrun objdump --disassemble --reloc --no-show-raw-insn '\(object)' | /usr/bin/xcrun swift-demangle"
        let pointer = "async function pointer to "
        var inStarter = false
        var found = Set<String>()
        for line in try run(command).split(separator: "\n").map(String.init) {
            if let function = line.wholeMatch(of: #/[0-9a-f]+ <(.+)>:/#)?.1 {
                inStarter = Self.wholeFunction(String(function)).hasPrefix(Self.starter)
            } else if inStarter, line.contains("_RELOC_"), let target = line.split(separator: "\t").last {
                let called = target.hasPrefix(pointer) ? String(target.dropFirst(pointer.count)) : String(target)
                if let owned = Self.owned(called) { found.insert(owned) }
            }
        }
        return found
    }

    /// The demangled symbols `nm` gives for the plugin's object with `option`: `-u` the ones it needs, `-U` the
    /// ones it defines.
    private func demangledSymbols(_ option: String) throws -> [String] {
        try symbolLines(option).map { line in
            // `nm` puts an address and a letter before a defined symbol's name.
            let words = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            let defined = option == "-U" && words.count == 3 && words[1].count == 1
            return defined ? String(words[2]) : line.trimmingCharacters(in: .whitespaces)
        }
    }

    /// The lines `nm` prints for the plugin's object with `option`, each symbol demangled.
    private func symbolLines(_ option: String) throws -> [String] {
        let object = try pluginObject()
        let command = "/usr/bin/xcrun nm \(option) '\(object)' | /usr/bin/xcrun swift-demangle"
        return try run(command).split(separator: "\n").map(String.init)
    }

    /// The object the build of this very test made of the plugin's source. Its place is worked out and never searched
    /// for: a build folder also holds the objects of the app's other builds, for a device or in release, which can be
    /// older than the source.
    private func pluginObject() throws -> String {
        let paths = ProcessInfo.processInfo.environment["DYLD_LIBRARY_PATH"] ?? ""
        let first = try #require(paths.split(separator: ":").first, "Xcode named no products folder to the test")
        let products = URL(filePath: String(first))
        #if arch(arm64)
            let architecture = "arm64"
        #else
            let architecture = "x86_64"
        #endif
        let object = products.deletingLastPathComponent().deletingLastPathComponent().appending(
            path: "Intermediates.noindex/effects_dart.build/\(products.lastPathComponent)/effects_dart.build"
                + "/Objects-normal/\(architecture)/EffectsDartPlugin.o")
        let path = object.path(percentEncoded: false)
        try #require(FileManager.default.fileExists(atPath: path), "no compiled plugin at \(path)")
        return path
    }
}

/// Why a command could not be run or did not succeed.
private struct CommandFailure: Error, CustomStringConvertible {
    let description: String
}

/// What `command` printed, run by `sh` as a process of its own.
private func run(_ command: String) throws -> String {
    var ends: [Int32] = [0, 0]
    guard pipe(&ends) == 0 else { throw CommandFailure(description: "no pipe for `\(command)`") }
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    posix_spawn_file_actions_adddup2(&actions, ends[1], 1)
    posix_spawn_file_actions_addclose(&actions, ends[0])
    defer { posix_spawn_file_actions_destroy(&actions) }
    var process: pid_t = 0
    let arguments: [UnsafeMutablePointer<CChar>?] = [strdup("sh"), strdup("-c"), strdup(command), nil]
    defer {
        for argument in arguments { free(argument) }
    }
    let started = posix_spawn(&process, "/bin/sh", &actions, nil, arguments, environ)
    close(ends[1])
    guard started == 0 else { throw CommandFailure(description: "sh did not start: \(started)") }
    var text = Data()
    var chunk = [UInt8](repeating: 0, count: 65536)
    while true {
        let count = read(ends[0], &chunk, chunk.count)
        if count <= 0 { break }
        text.append(contentsOf: chunk[0..<count])
    }
    close(ends[0])
    var status: Int32 = 0
    waitpid(process, &status, 0)
    guard status == 0 else { throw CommandFailure(description: "`\(command)` failed with status \(status)") }
    return String(decoding: text, as: UTF8.self)
}
