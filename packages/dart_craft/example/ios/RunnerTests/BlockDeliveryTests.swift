import CraftBridge
import Flutter
import Foundation
import Testing

@testable import Runner
@testable import dart_craft

/// The addresses a call took from a session of its own on its way through, so a case can name them with no free.
private final class Took {
    var addresses: [Int64] = []

    /// This many blocks' own map, each standing at no free.
    var standing: [Int64: Int] { Dictionary(uniqueKeysWithValues: addresses.map { ($0, 0) }) }
}

/// Who owns a block on its way to Dart, at every moment: the call that made it, the delivery it was offered to, or the
/// Dart that took it. The counting memory says how often each block was given back natively, and what Dart took is
/// Dart's to give back, so a block taken and given back here has been freed twice.
@Suite struct BlockDeliveryTests: HostTesting {
    private let memory = CountingMemory()
    private let delivery = begunDelivery()
    private let races = 500

    private func big() -> FlutterStandardTypedData { json(#"{"bytes":\#(nativeReplyBytes)}"#) }

    /// What the memory has given back at this moment: the whole map from address to how often it was given back,
    /// with every named address in it — one not yet freed reads 0, so it is told from one never given to the memory
    /// at all — and every other address it saw too. An expectation equal to it is therefore nothing more given back
    /// than the addresses it names, each just the times it names: a size, a sum, or one address alone answers none
    /// of that.
    private func freed(in memory: CountingMemory, _ named: [Int64] = []) -> [Int64: Int] {
        var snapshot = Dictionary(uniqueKeysWithValues: named.map { ($0, 0) })
        for (block, count) in memory.frees { snapshot[Int64(Int(bitPattern: block))] = count }
        return snapshot
    }

    /// A host of this test's own delivery and memory, and the handle of its stand-in engine.
    private func started() async throws -> (host: CraftBridgeHost, handle: Int64) {
        let host = host(memory: memory, delivery: delivery)
        return (host, try await host.startEngine(noun: standInNoun, options: options))
    }

    /// A call of the host under `handle` that answers with a block, of `session`, and `took` for what it takes on
    /// its way.
    private typealias Call = (Int64, Took) async throws -> Int64

    private typealias Carrying = (name: String, call: Call)

    /// Every call that can be answered with a block, each answering where its block is and naming in `took` every
    /// block it made and took on its way, so a case can tell what the call did with its own first answer.
    private func carrying(_ host: CraftBridgeHost, _ handle: Int64) -> [Carrying] {
        let report = String(repeating: "x", count: nativeReplyBytes / 5 + 1)
        EngineRegistry.register("long-report") { _, _ in ReportingEngine(report) }
        func frame(_ session: Int64, _ format: FrameFormatMessage) async throws -> Int64 {
            try await host.frame(
                session: session, handle: handle, params: json(#"{"width":5,"height":3}"#), format: format
            ).address
        }
        let request: Call = { session, _ in
            try await host.request(session: session, handle: handle, method: "big", params: self.big()).address
        }
        let mcp: Call = { session, _ in
            let line = self.json(String(repeating: "x", count: nativeReplyBytes))
            return try #require(try await host.mcp(session: session, handle: handle, line: line)).address
        }
        let runJob: Call = { session, _ in
            let job = try await host.reserveJob()
            return try await host.runJob(
                session: session, handle: handle, job: job, method: "big", params: self.big()
            ).address
        }
        let awaitJob: Call = { session, took in
            let job = try await host.reserveJob()
            // The job's first answer goes to a session of its own, so only the one that joined it is counted.
            let started = self.delivery.begin().session
            let first = try await host.runJob(
                session: started, handle: handle, job: job, method: "big", params: self.big())
            #expect(self.delivery.take(session: started, block: first.address))
            took.addresses.append(first.address)
            return try await host.awaitJob(session: session, job: job).address
        }
        let videoFrame: Call = { session, _ in try await frame(session, .bgra8Premultiplied) }
        let pngFrame: Call = { session, _ in try await frame(session, .png) }
        let recovery: Call = { session, _ in
            let reporting = try await host.startEngine(noun: "long-report", options: self.options)
            let report = try await host.recovery(session: session, handle: reporting)
            return try #require(report.carried).address
        }
        return [
            ("request", request),
            ("mcp", mcp),
            ("runJob", runJob),
            ("awaitJob", awaitJob),
            ("frame", videoFrame),
            ("a PNG frame", pngFrame),
            ("recovery", recovery),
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
        let takenAddress = Int64(Int(bitPattern: taken))
        let leftAddress = Int64(Int(bitPattern: left))
        for block in [taken, left] {
            let address = Int64(Int(bitPattern: block))
            #expect(BlockDelivery.process.offer(session: begun.session, block: address, memory: memory))
        }
        #expect(take(begun.session, takenAddress) == 1)
        #expect(take(begun.session, takenAddress) == 0)
        end(UnsafeMutableRawPointer(bitPattern: Int(begun.session)))
        #expect(freed(in: memory, [takenAddress]) == [takenAddress: 0, leftAddress: 1])
        #expect(take(begun.session, leftAddress) == 0)
    }

    // MARK: what Dart takes

    @Test func aBlockThatDartTakesIsDartsWhateverEndsAfterwards() async throws {
        let (host, handle) = try await started()
        for (name, call) in carrying(host, handle) {
            let session = delivery.begin().session
            let took = Took()
            let block = try await call(session, took)
            #expect(delivery.take(session: session, block: block), "\(name)")
            var standing = took.standing
            standing[block] = 0
            #expect(freed(in: memory, took.addresses + [block]) == standing, "\(name)")
            delivery.end(session: session)
            #expect(freed(in: memory, took.addresses + [block]) == standing, "\(name)")
        }
        await host.detach().value
        #expect(freed(in: memory).isEmpty)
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
        var freedBefore: [Int64: Int] = [:]
        for (name, call) in carrying(host, handle) {
            let session = delivery.begin().session
            let took = Took()
            let block = try await call(session, took)
            // What earlier rounds gave back stands in every map: none of it may move, and this round's own block,
            // taken aside, is nothing before the end and once after it, which the whole map says and no count of
            // one address could — one freed before the end and again at it would read two, not one more.
            var standing = freedBefore
            for address in took.addresses { standing[address] = 0 }
            standing[block] = 0
            #expect(freed(in: memory, took.addresses + [block]) == standing, "\(name)")
            delivery.end(session: session)
            var ended = standing
            ended[block] = 1
            #expect(freed(in: memory, took.addresses + [block]) == ended, "\(name)")
            delivery.end(session: session)
            #expect(freed(in: memory, took.addresses + [block]) == ended, "\(name)")
            #expect(!delivery.take(session: session, block: block), "\(name)")
            freedBefore[block] = 1
        }
    }

    @Test func theEndOfOneSessionGivesBackNothingOfAnotherWhichStillTakesItsOwn() async throws {
        let (host, handle) = try await started()
        let other = delivery.begin().session
        let ours = try await block(host, handle, for: theSession)
        let theirs = try await block(host, handle, for: other)
        delivery.end(session: other)
        #expect(freed(in: memory, [ours, theirs]) == [ours: 0, theirs: 1])
        #expect(delivery.take(session: theSession, block: ours))
        #expect(freed(in: memory, [ours, theirs]) == [ours: 0, theirs: 1])
    }

    @Test func aSessionThatBeginsGivesBackNothingOfTheOnesBeforeIt() async throws {
        let (host, handle) = try await started()
        let ours = try await block(host, handle, for: theSession)
        _ = try await host.beginSession()
        #expect(freed(in: memory, [ours]) == [ours: 0])
        #expect(delivery.take(session: theSession, block: ours))
    }

    @Test func eachBlockGoesBackToTheMemoryItCameFrom() async throws {
        let (first, ofFirst) = try await started()
        let theirs = CountingMemory()
        let second = host(memory: theirs, delivery: delivery)
        let ofSecond = try await second.startEngine(noun: standInNoun, options: options)
        let ours = try await block(first, ofFirst, for: theSession)
        let ofTheirs = try await block(second, ofSecond, for: theSession)
        delivery.end(session: theSession)
        #expect(freed(in: memory, [ours]) == [ours: 1])
        #expect(freed(in: theirs, [ofTheirs]) == [ofTheirs: 1])
    }

    // MARK: the answer no Dart is left for

    @Test func anAnswerMadeForASessionThatHasEndedIsRefusedAndItsBlockGivenBackOnce() async throws {
        let (host, handle) = try await started()
        for (name, call) in carrying(host, handle) {
            let session = delivery.begin().session
            delivery.end(session: session)
            let took = Took()
            let before = freed(in: memory)
            let madeBefore = Set(memory.blocks.keys.map { Int64(Int(bitPattern: $0)) })
            let error = await failure { _ = try await call(session, took) }
            #expect(error?.code == "not-started", "\(name)")
            let made = name.contains("frame") ? "frame was rendered" : "reply was made"
            #expect(error?.message == "the Dart isolate this \(made) for has ended", "\(name)")
            // A joined job took its first answer on its way, so it is named with no free; the block the refusal
            // gives back is the one new to the memory that Dart did not take — its own address, and no other.
            let new = Set(memory.blocks.keys.map { Int64(Int(bitPattern: $0)) }).subtracting(madeBefore)
            let left = new.subtracting(Set(took.addresses))
            try #require(left.count == 1, "\(name)")
            let refused = try #require(left.first)
            var expected = before.merging(took.standing) { $1 }
            expected[refused] = 1
            #expect(freed(in: memory, took.addresses + [refused]) == expected, "\(name)")
        }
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
        #expect(freed(in: memory, [lost]) == [lost: 1])
        #expect(try await held(host) == [job])
        let next = try await host.awaitJob(session: theSession, job: job).address
        #expect(next != lost)
        #expect(delivery.take(session: theSession, block: next))
        try await host.forgetJob(job: job)
        #expect(try await held(host).isEmpty)
        delivery.end(session: theSession)
        #expect(freed(in: memory, [lost, next]) == [lost: 1, next: 0])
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
        #expect(freed(in: memory, [ours, theirs]) == [ours: 0, theirs: 1])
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
            // The whole map, not its size: a removal that gave a block of this answer back, or one its session
            // gives back again later, moves the map by more than the removal of a job alone ever should.
            let before = freed(in: memory)
            try await end(engine, job)
            #expect(try await !held(host).contains(job), "\(name)")
            #expect(freed(in: memory, [sent, left]) == before.merging([sent: 0, left: 0]) { $1 }, "\(name)")
            #expect(delivery.take(session: theSession, block: sent), "\(name)")
            delivery.end(session: other)
            #expect(freed(in: memory, [sent, left]) == before.merging([sent: 0, left: 1]) { $1 }, "\(name)")
        }
    }

    // MARK: the detach

    @Test func aDetachGivesBackNoBlockThatWasSentWhichItsDartCanStillTake() async throws {
        let (host, handle) = try await started()
        let taken = try await block(host, handle, for: theSession)
        let left = try await block(host, handle, for: theSession)
        await host.detach().value
        #expect(freed(in: memory, [taken, left]) == [taken: 0, left: 0])
        #expect(delivery.take(session: theSession, block: taken))
        delivery.end(session: theSession)
        #expect(freed(in: memory, [taken, left]) == [taken: 0, left: 1])
    }

    @Test func everyAnswerOnItsWayWhenTheEngineGoesNoneTakenHasItsAddressFreedOnceAsItsSessionEnds() async throws {
        // The order of a Flutter engine that ends while answers are on their way to its Dart: each is handed over,
        // the detach runs, the session ends, and every address is freed once, none twice and none kept.
        let (host, handle) = try await started()
        let took = Took()
        var blocks: [(name: String, block: Int64)] = []
        for (name, call) in carrying(host, handle) {
            blocks.append((name, try await call(theSession, took)))
        }
        let every = blocks.map(\.block) + took.addresses
        await host.detach().value
        var standing = Dictionary(uniqueKeysWithValues: every.map { ($0, 0) })
        #expect(freed(in: memory, every) == standing)
        delivery.end(session: theSession)
        for block in blocks.map(\.block) { standing[block] = 1 }
        #expect(freed(in: memory, every) == standing)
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
            #expect(freed(in: memory, [address]) == [address: taken ? 0 : 1])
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
            #expect(freed(in: memory, [address]) == [address: offered ? 1 : 0])
        }
    }
}
