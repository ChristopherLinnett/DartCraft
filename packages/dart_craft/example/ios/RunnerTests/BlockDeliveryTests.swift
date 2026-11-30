import CraftBridge
import Flutter
import Foundation
import Testing

@testable import Runner
@testable import dart_craft

/// Who owns a block on its way to Dart, at every moment: the call that made it, the delivery it was offered to, or the
/// Dart that took it. The counting memory says how often each block was given back natively, and what Dart took is
/// Dart's to give back, so a block taken and given back here has been freed twice.
@Suite struct BlockDeliveryTests: HostTesting {
    private let memory = CountingMemory()
    private let delivery = begunDelivery()
    private let races = 500

    private func big() -> FlutterStandardTypedData { json(#"{"bytes":\#(nativeReplyBytes)}"#) }

    private func frees(_ block: Int64) -> Int {
        UnsafeMutableRawPointer(bitPattern: Int(block)).flatMap { memory.frees[$0] } ?? 0
    }

    /// A host of this test's own delivery and memory, and the handle of its stand-in engine.
    private func started() async throws -> (host: CraftBridgeHost, handle: Int64) {
        let host = host(memory: memory, delivery: delivery)
        return (host, try await host.startEngine(noun: standInNoun, options: options))
    }

    private typealias Carrying = (name: String, call: (Int64) async throws -> Int64)

    /// Every call that can be answered with a block, each answering where its block is.
    private func carrying(_ host: CraftBridgeHost, _ handle: Int64) -> [Carrying] {
        let report = String(repeating: "x", count: nativeReplyBytes / 5 + 1)
        EngineRegistry.register("long-report") { _, _ in ReportingEngine(report) }
        func frame(_ session: Int64, _ format: FrameFormatMessage) async throws -> Int64 {
            try await host.frame(
                session: session, handle: handle, params: json(#"{"width":5,"height":3}"#), format: format
            ).address
        }
        return [
            (
                "request",
                { try await host.request(session: $0, handle: handle, method: "big", params: self.big()).address }
            ),
            (
                "mcp",
                {
                    let line = self.json(String(repeating: "x", count: nativeReplyBytes))
                    return try #require(try await host.mcp(session: $0, handle: handle, line: line)).address
                }
            ),
            (
                "runJob",
                {
                    let job = try await host.reserveJob()
                    return try await host.runJob(
                        session: $0, handle: handle, job: job, method: "big", params: self.big()
                    ).address
                }
            ),
            (
                "awaitJob",
                {
                    let job = try await host.reserveJob()
                    // The job's first answer goes to a session of its own, so only the one that joined it is counted.
                    let started = self.delivery.begin().session
                    let first = try await host.runJob(
                        session: started, handle: handle, job: job, method: "big", params: self.big())
                    #expect(self.delivery.take(session: started, block: first.address))
                    return try await host.awaitJob(session: $0, job: job).address
                }
            ),
            ("frame", { try await frame($0, .bgra8Premultiplied) }),
            ("a PNG frame", { try await frame($0, .png) }),
            (
                "recovery",
                {
                    let reporting = try await host.startEngine(noun: "long-report", options: self.options)
                    let report = try await host.recovery(session: $0, handle: reporting)
                    return try #require(report.carried).address
                }
            ),
        ]
    }

    /// One block that a call of `session` was answered with.
    private func block(_ host: CraftBridgeHost, _ handle: Int64, for session: Int64) async throws -> Int64 {
        try await host.request(session: session, handle: handle, method: "big", params: big()).address
    }

    // MARK: a session

    @Test func eachSessionHasANumberOfItsOwnAndTheTwoFunctions() async throws {
        let host = host(memory: memory, delivery: delivery)
        let first = try await host.beginSession()
        let second = try await host.beginSession()
        #expect(first.session > 0 && second.session > 0)
        #expect(first.session != second.session)
        #expect(first.take != 0 && first.end != 0 && first.take != first.end)
        #expect(second.take == first.take && second.end == first.end)
    }

    @Test func theNumberOfASessionThatHasEndedIsNotGivenAgain() {
        let first = delivery.begin().session
        delivery.end(session: first)
        #expect(delivery.begin().session != first)
    }

    @Test func theTwoFunctionsAreTheProcessesOwnDelivery() throws {
        let begun = BlockDelivery.process.begin()
        let take = unsafeBitCast(
            try #require(UnsafeRawPointer(bitPattern: Int(begun.take))),
            to: (@convention(c) (Int64, Int64) -> Int32).self)
        let end = unsafeBitCast(
            try #require(UnsafeRawPointer(bitPattern: Int(begun.end))),
            to: (@convention(c) (UnsafeMutableRawPointer?) -> Void).self)
        let taken = try #require(memory.allocate(1))
        let left = try #require(memory.allocate(1))
        for block in [taken, left] {
            let address = Int64(Int(bitPattern: block))
            #expect(BlockDelivery.process.offer(session: begun.session, block: address, memory: memory))
        }
        #expect(take(begun.session, Int64(Int(bitPattern: taken))) == 1)
        #expect(take(begun.session, Int64(Int(bitPattern: taken))) == 0)
        end(UnsafeMutableRawPointer(bitPattern: Int(begun.session)))
        #expect(memory.frees == [left: 1])
        #expect(take(begun.session, Int64(Int(bitPattern: left))) == 0)
    }

    // MARK: what Dart takes

    @Test func aBlockThatDartTakesIsDartsWhateverEndsAfterwards() async throws {
        let (host, handle) = try await started()
        for (name, call) in carrying(host, handle) {
            let session = delivery.begin().session
            let block = try await call(session)
            #expect(delivery.take(session: session, block: block), "\(name)")
            delivery.end(session: session)
            #expect(frees(block) == 0, "\(name)")
        }
        await host.detach().value
        #expect(memory.frees.isEmpty)
    }

    @Test func aBlockIsTakenOnce() async throws {
        let (host, handle) = try await started()
        let block = try await block(host, handle, for: theSession)
        #expect(delivery.take(session: theSession, block: block))
        #expect(!delivery.take(session: theSession, block: block))
    }

    @Test func aBlockIsTakenByTheSessionItWasMadeForAndByNoOther() async throws {
        let (host, handle) = try await started()
        let other = delivery.begin().session
        let block = try await block(host, handle, for: theSession)
        #expect(!delivery.take(session: other, block: block))
        #expect(!delivery.take(session: theSession, block: block + 1))
        #expect(delivery.take(session: theSession, block: block))
    }

    // MARK: what Dart did not take

    @Test func aBlockThatDartDidNotTakeGoesBackAsItsSessionEndsOnce() async throws {
        let (host, handle) = try await started()
        for (name, call) in carrying(host, handle) {
            let session = delivery.begin().session
            let block = try await call(session)
            let before = frees(block)
            delivery.end(session: session)
            #expect(frees(block) == before + 1, "\(name)")
            delivery.end(session: session)
            #expect(frees(block) == before + 1, "\(name)")
            #expect(!delivery.take(session: session, block: block), "\(name)")
        }
    }

    @Test func theEndOfOneSessionGivesBackNothingOfAnotherWhichStillTakesItsOwn() async throws {
        let (host, handle) = try await started()
        let other = delivery.begin().session
        let ours = try await block(host, handle, for: theSession)
        let theirs = try await block(host, handle, for: other)
        delivery.end(session: other)
        #expect(frees(theirs) == 1 && memory.frees.count == 1)
        #expect(delivery.take(session: theSession, block: ours))
        #expect(memory.frees.count == 1)
    }

    @Test func aSessionThatBeginsGivesBackNothingOfTheOnesBeforeIt() async throws {
        let (host, handle) = try await started()
        let ours = try await block(host, handle, for: theSession)
        _ = try await host.beginSession()
        #expect(memory.frees.isEmpty)
        #expect(delivery.take(session: theSession, block: ours))
    }

    @Test func eachBlockGoesBackToTheMemoryItCameFrom() async throws {
        let (first, ofFirst) = try await started()
        let theirs = CountingMemory()
        let second = host(memory: theirs, delivery: delivery)
        let ofSecond = try await second.startEngine(noun: standInNoun, options: options)
        _ = try await block(first, ofFirst, for: theSession)
        _ = try await block(second, ofSecond, for: theSession)
        delivery.end(session: theSession)
        #expect(Array(memory.frees.values) == [1] && Set(memory.frees.keys) == Set(memory.blocks.keys))
        #expect(Array(theirs.frees.values) == [1] && Set(theirs.frees.keys) == Set(theirs.blocks.keys))
    }

    // MARK: the answer no Dart is left for

    @Test func anAnswerMadeForASessionThatHasEndedIsRefusedAndItsBlockGivenBackOnce() async throws {
        let (host, handle) = try await started()
        for (name, call) in carrying(host, handle) {
            let session = delivery.begin().session
            delivery.end(session: session)
            let before = memory.frees.values.reduce(0, +)
            let error = await failure { _ = try await call(session) }
            #expect(error?.code == "not-started", "\(name)")
            let made = name.contains("frame") ? "frame was rendered" : "reply was made"
            #expect(error?.message == "the Dart isolate this \(made) for has ended", "\(name)")
            #expect(memory.frees.values.reduce(0, +) == before + 1, "\(name)")
        }
        #expect(Set(memory.frees.values) == [1])
    }

    @Test func anAnswerWithNoBlockNeedsNoSession() async throws {
        let (host, handle) = try await started()
        let reply = try await host.request(session: 987_654, handle: handle, method: "echo", params: json("{}"))
        #expect(text(reply) == "{}")
    }

    // MARK: a job's answer, which is held until it is heard, and the blocks of it, which are not

    /// A job of the engine under `handle` that has ended, whose answer its own Dart took and did not say it heard.
    private func ended(_ host: CraftBridgeHost, _ handle: Int64) async throws -> Int64 {
        let job = try await host.reserveJob()
        let started = delivery.begin().session
        let reply = try await host.runJob(
            session: started, handle: handle, job: job, method: "big", params: big())
        #expect(delivery.take(session: started, block: reply.address))
        return job
    }

    /// The jobs `host` holds.
    private func held(_ host: CraftBridgeHost) async throws -> [Int64] { try await host.listJobs().map(\.job) }

    @Test func aJoinedAnswerThatReachedNoDartGoesBackAndTheNextDartThatJoinsHasABlockOfItsOwn() async throws {
        let (host, handle) = try await started()
        let job = try await ended(host, handle)
        let gone = delivery.begin().session
        let lost = try await host.awaitJob(session: gone, job: job).address
        delivery.end(session: gone)
        #expect(frees(lost) == 1 && memory.frees.count == 1)
        #expect(try await held(host) == [job])
        let next = try await host.awaitJob(session: theSession, job: job).address
        #expect(next != lost)
        #expect(delivery.take(session: theSession, block: next))
        try await host.forgetJob(job: job)
        #expect(try await held(host).isEmpty)
        delivery.end(session: theSession)
        #expect(frees(lost) == 1 && memory.frees.count == 1)
    }

    @Test func twoDartsThatJoinAJobAreEachAnsweredWithABlockOfTheirOwn() async throws {
        let (host, handle) = try await started()
        let job = try await ended(host, handle)
        let other = delivery.begin().session
        let ours = try await host.awaitJob(session: theSession, job: job).address
        let theirs = try await host.awaitJob(session: other, job: job).address
        #expect(ours != theirs)
        #expect(!delivery.take(session: theSession, block: theirs))
        #expect(delivery.take(session: theSession, block: ours))
        delivery.end(session: other)
        #expect(frees(theirs) == 1 && memory.frees.count == 1)
    }

    @Test func aJobLetGoOfWhateverLetsGoOfItLeavesTheBlocksOfItsAnswerAsTheyAre() async throws {
        let (host, _) = try await started()
        // As many answers nobody heard as a host keeps.
        let newerAnswers = 16
        let ends: [(name: String, end: (Int64, Int64) async throws -> Void)] = [
            ("it was heard", { _, job in try await host.forgetJob(job: job) }),
            ("its engine ended", { engine, _ in try await host.shutDown(handle: engine) }),
            (
                "newer answers pushed it out",
                { engine, _ in for _ in 0..<newerAnswers { _ = try await self.ended(host, engine) } }
            ),
        ]
        for (name, end) in ends {
            let engine = try await host.startEngine(noun: standInNoun, options: options)
            let job = try await ended(host, engine)
            let other = delivery.begin().session
            let sent = try await host.awaitJob(session: theSession, job: job).address
            let left = try await host.awaitJob(session: other, job: job).address
            let before = memory.frees.count
            try await end(engine, job)
            #expect(try await !held(host).contains(job), "\(name)")
            #expect(memory.frees.count == before, "\(name)")
            #expect(delivery.take(session: theSession, block: sent), "\(name)")
            delivery.end(session: other)
            #expect(frees(left) == 1 && memory.frees.count == before + 1, "\(name)")
        }
    }

    // MARK: the detach

    @Test func aDetachGivesBackNoBlockThatWasSentWhichItsDartCanStillTake() async throws {
        let (host, handle) = try await started()
        let taken = try await block(host, handle, for: theSession)
        let left = try await block(host, handle, for: theSession)
        await host.detach().value
        #expect(memory.frees.isEmpty)
        #expect(delivery.take(session: theSession, block: taken))
        delivery.end(session: theSession)
        #expect(frees(taken) == 0 && frees(left) == 1)
    }

    @Test func everyAnswerOnItsWayWhenTheEngineGoesNoneTakenHasItsAddressFreedOnceAsItsSessionEnds() async throws {
        // The order of a Flutter engine that ends while answers are on their way to its Dart: each is handed over,
        // the detach runs, the session ends, and every address is freed once, none twice and none kept.
        let (host, handle) = try await started()
        var blocks: [(name: String, block: Int64)] = []
        for (name, call) in carrying(host, handle) {
            blocks.append((name, try await call(theSession)))
        }
        await host.detach().value
        #expect(memory.frees.isEmpty)
        delivery.end(session: theSession)
        for (name, block) in blocks {
            #expect(frees(block) == 1, "\(name)")
        }
        #expect(memory.frees.count == blocks.count)
    }

    @Test func aTakeAndAnEndAtTheSameMomentLeaveOneOwnerWhicheverComesFirst() async throws {
        for _ in 0..<races {
            let memory = CountingMemory()
            let raced = begunDelivery()
            let block = try #require(memory.allocate(1))
            let address = Int64(Int(bitPattern: block))
            #expect(raced.offer(session: theSession, block: address, memory: memory))
            async let took = raced.take(session: theSession, block: address)
            async let ended: Void = raced.end(session: theSession)
            let (taken, _) = await (took, ended)
            #expect((memory.frees[block] ?? 0) == (taken ? 0 : 1))
        }
    }

    @Test func anOfferAndAnEndAtTheSameMomentLeaveOneOwnerWhicheverComesFirst() async throws {
        for _ in 0..<races {
            let memory = CountingMemory()
            let raced = begunDelivery()
            let block = try #require(memory.allocate(1))
            let address = Int64(Int(bitPattern: block))
            async let taken = raced.offer(session: theSession, block: address, memory: memory)
            async let ended: Void = raced.end(session: theSession)
            let (offered, _) = await (taken, ended)
            #expect((memory.frees[block] ?? 0) == (offered ? 1 : 0))
        }
    }
}
