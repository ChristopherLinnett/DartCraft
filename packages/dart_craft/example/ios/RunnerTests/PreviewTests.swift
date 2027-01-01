import CoreVideo
import CraftBridge
import Flutter
import Foundation
import IOSurface
import Testing
import UIKit

@testable import Runner
@testable import dart_craft

/// The preview's native side with the stand-in engine, a stand-in texture registry, pacers the test ticks by hand
/// and a clock of its own, called as Pigeon's generated code calls it. Each draw runs where it does on a device.
///
/// A call that never answers fails its test by name, where it would otherwise hold the whole run.
@Suite(.timeLimit(.minutes(1))) struct PreviewTests {
    private let textures = FakeTextures()
    private let pacers = ManualPacers()
    private let draws = HeldDraws()
    private let pools = WatchedPools()
    private let main = HeldMain()
    private let clock = Shared<Int64>(1_000_000)
    /// Run each time a preview reads the clock, where a test set it.
    private let onNow = Shared<(@Sendable () -> Void)?>(nil)
    private let notes = Shared<[String]>([])
    private let told = Shared<[PreviewEventMessage]>([])
    /// Where a test weighs the order across what Dart's side hears: the sink writes `event` as each one arrives,
    /// and `answeredHeard` writes `answer` where a call's answer arrives. Only while a test holds it does the
    /// sink write at all: what was heard before the hold is no part of what the held send is weighed against.
    private let heard = Shared<[String]>([])
    private let weighing = Shared(false)
    private let sendsOffMain = Shared(0)
    private let tokens = Shared<Int64>(0)
    private let newest = Shared<Int64>(-1)
    private let engine = WatchedEngine()
    private let sender: PreviewEventSender
    private let previews: PreviewHost
    private let host: CraftBridgeHost
    private let handle: Int64

    private static let session: Int64 = 100
    private static let t0: Int64 = 5_000_000

    init() async throws {
        let (clock, notes, told, heard, weighing, sendsOffMain, engine, draws, onNow) =
            (clock, notes, told, heard, weighing, sendsOffMain, engine, draws, onNow)
        sender = PreviewEventSender(main: main.post)
        sender.onListen(
            withArguments: nil,
            sink: PigeonEventSink<PreviewEventMessage>({ event in
                if !Thread.isMainThread { sendsOffMain.change { $0 += 1 } }
                if let event = event as? PreviewEventMessage {
                    told.change { $0.append(event) }
                    if weighing.value { heard.change { $0.append("event") } }
                }
            }))
        previews = PreviewHost(
            textures: textures, events: sender, main: main.post, pacers: pacers,
            now: {
                onNow.value?()
                return clock.value
            },
            trace: { _, what in notes.change { $0.append(what) } }, draws: draws.begin, pools: pools.pools)
        host = CraftBridgeHost(previews: previews)
        handle = try await Self.started(engine, on: host)
    }

    private static func started(
        _ engine: any BridgeEngine, on host: CraftBridgeHost, gpu: GpuChoiceMessage = .preferred
    ) async throws -> Int64 {
        // The registry keeps what it is given, so each engine a test makes has a noun of its own.
        let noun = "preview-\(UUID().uuidString)"
        EngineRegistry.register(noun) { _, _ in engine }
        return try await host.startEngine(noun: noun, options: StartMessage(folders: nil, gpu: gpu))
    }

    private func created(_ width: Int64 = 540, _ height: Int64 = 960, of engine: Int64? = nil, session: Int64 = session)
        async throws -> PreviewMessage
    {
        let made = try await host.createPreview(
            session: session, handle: engine ?? handle, size: PreviewSizeMessage(width: width, height: height))
        newest.value = made.preview
        return made
    }

    /// How many frames the preview made last has taken as drawn, which a draw tells a moment after it sets its buffer.
    private func taken() async throws -> Int64 {
        try await host.shownPreview(preview: newest.value).shown?.drawn ?? 0
    }

    /// A stand-in source: what it draws is `width` by `height` pixels.
    private func source(_ width: Int = 1080, _ height: Int = 1920, fail: String? = nil, failAfter: Int? = nil)
        -> FlutterStandardTypedData
    {
        let failing = fail.map { #","fail":{"kind":"\#($0)","detail":"the detail"}"# } ?? ""
        let after = failAfter.map { #","failAfter":\#($0)"# } ?? ""
        return FlutterStandardTypedData(
            bytes: Data(#"{"width":\#(width),"height":\#(height)\#(failing)\#(after)}"#.utf8))
    }

    private func nextToken() -> Int64 {
        tokens.change { token -> Int64 in
            token += 1
            return token
        }
    }

    private func show(
        _ preview: PreviewMessage, _ seconds: Double, token: Int64? = nil, source: FlutterStandardTypedData? = nil
    ) async throws -> PreviewShownMessage? {
        try await host.showPreview(
            preview: preview.preview, token: token ?? nextToken(), source: source ?? self.source(), seconds: seconds
        ).shown
    }

    /// The same call in a task of its own, for a test that holds it somewhere. Its token is taken before the task
    /// starts, in the order the test asks.
    private func showing(_ preview: PreviewMessage, _ seconds: Double, source: FlutterStandardTypedData? = nil)
        -> Task<PreviewShownMessage?, any Error>
    {
        let token = nextToken()
        return Task { try await show(preview, seconds, token: token, source: source) }
    }

    /// The same show, once it has reached the preview and waits there for its answer: see `WaitingCall`.
    @available(iOS 18, *)
    private func waitingShow(_ preview: PreviewMessage, _ seconds: Double) async throws
        -> WaitingCall<PreviewShownMessage?>
    {
        let token = nextToken()
        return try await waiting("the show waits for its answer") { try await show(preview, seconds, token: token) }
    }

    /// A stop, once it has reached the preview and waits there for the frame being drawn: see `WaitingCall`.
    @available(iOS 18, *)
    private func waitingStop(_ preview: PreviewMessage) async throws -> WaitingCall<PreviewShownMessage?> {
        let token = nextToken()
        return try await waiting("the stop waits for the frame being drawn") {
            try await host.stopPreview(preview: preview.preview, token: token).shown
        }
    }

    @available(iOS 18, *)
    private func waiting<Value: Sendable>(_ what: String, _ call: @escaping @Sendable () async throws -> Value)
        async throws -> WaitingCall<Value>
    {
        let started = WaitingCall(call)
        try await eventually(what) { started.waits }
        return started
    }

    private func play(
        from: Double = 0, fps: Double = 30, rate: Double = 1, until: Double? = nil, loop: Bool = false,
        reportShown: Bool = true
    ) -> PreviewPlayMessage {
        PreviewPlayMessage(
            from: from, framesPerSecond: fps, rate: rate, until: until, loop: loop, reportShown: reportShown)
    }

    /// Starts a play and waits until its pacer is there to tick.
    private func played(
        _ preview: PreviewMessage, _ how: PreviewPlayMessage? = nil, token: Int64? = nil,
        source: FlutterStandardTypedData? = nil
    ) async throws -> Task<PreviewStartMessage, any Error> {
        let before = pacers.started.value.count
        let (token, how, source) = (token ?? nextToken(), how ?? play(), source ?? self.source())
        let answered = Shared(false)
        let started = Task {
            defer { answered.value = true }
            return try await host.playPreview(preview: preview.preview, token: token, source: source, play: how)
        }
        // A play that is refused answers at once, and has no pacer to wait for.
        try await eventually("the pacer starts") { pacers.started.value.count == before + 1 || answered.value }
        return started
    }

    private func eventually(_ what: String, _ holds: @Sendable () -> Bool) async throws {
        for _ in 0..<4000 where !holds() { try await Task.sleep(for: .milliseconds(2)) }
        if !holds() { throw Never_(what) }
    }

    /// Waits until every draw begun so far has ended: everything a callback the test advanced started is finished,
    /// so the counts read after this are of the draws there were going to be, without waiting elapsed time that a
    /// draw merely slow could outlive.
    private func noDrawsInFlight(_ what: String) async throws {
        try await eventually(what) { self.draws.started.value == self.draws.ended.value }
    }

    /// Everything told so far, once the main queue has sent what was posted to it.
    private func events() async -> [PreviewEventMessage] {
        await main.settle()
        await main.settle()
        return told.value
    }

    private func states() async -> [PreviewStateMessage] { await events().compactMap { $0.status?.state } }

    private func failure(_ body: () async throws -> Void) async -> PigeonError? {
        do { try await body() } catch { return error as? PigeonError }
        return nil
    }

    /// Parks the main thread: nothing it had been told to send runs until the test gives the semaphore back.
    /// A throw from here on leaves the main queue parked no more than the test's own scope does: a queued
    /// callback waiting on a signal the test never gets would hold every test that runs after this one.
    private func holdMain() async throws -> DispatchSemaphore {
        let free = DispatchSemaphore(value: 0)
        let busy = Shared(false)
        DispatchQueue.main.async {
            busy.value = true
            free.wait()
        }
        do {
            try await eventually("the main thread is busy") { busy.value }
        } catch {
            // The hold never arrived to hand back: let go of the queued callback on the way out. Left parked on a
            // signal no test will ever send, it holds the main queue from every test that runs after this one.
            free.signal()
            throw error
        }
        // From here the sink writes what it hears, from nothing. Armed only once the main thread stands held: a send
        // queued before the hold has run by now and is no part of what the held send is weighed against.
        heard.value = []
        weighing.value = true
        return free
    }

    /// The call on a task of its own, with the word `answer` written into `heard` where the answer arrives:
    /// where Dart's side hears it, which is what the order of a call is weighed against.
    private func answeredHeard<T>(
        _ heard: Shared<[String]>, _ call: @escaping @Sendable () async throws -> T
    ) -> Task<T, any Error> {
        Task {
            let answer = try await call()
            heard.change { $0.append("answer") }
            return answer
        }
    }

    /// Weighs a call's answer still on its way while the main thread holds: over a whole settling, none is heard.
    private func answerWaitsForMain() async throws {
        var waited = 0
        while !heard.value.contains("answer") && waited < 200 {
            try await Task.sleep(for: .milliseconds(2))
            waited += 2
        }
        #expect(
            !heard.value.contains("answer"), "the answer reached Dart's side while the main thread held the events back"
        )
    }

    /// Waits at most five seconds for `answered` to say a call has answered: one that should answer while the main
    /// thread holds does so long before, and one that waits wrongly on the held send fails its test by name rather
    /// than holding it to the suite's limit.
    private func answeredWithin(_ answered: Shared<Bool>) async throws -> Bool {
        var waited = 0
        while !answered.value && waited < 5_000 {
            try await Task.sleep(for: .milliseconds(2))
            waited += 2
        }
        return answered.value
    }

    /// Lets the held main thread send what it held, waits for the call's answer and for that send, and weighs the order
    /// heard: every event came, then the answer. The answer comes back for the test to weigh further.
    private func releaseAndWeigh<T>(_ free: DispatchSemaphore, _ answering: Task<T, any Error>) async throws -> T {
        free.signal()
        let answer = try await answering.value
        await main.settle()
        #expect(heard.value == ["event", "answer"])
        return answer
    }

    /// Waits until the shown report of the preview under `id`, the newest one where none is named, says `holds`. A draw
    /// writes that report under the lock it posts the frame's news under, so a frame seen there has had its news posted.
    private func shown(
        _ what: String, on id: Int64? = nil, _ holds: @escaping @Sendable (PreviewShownMessage?) -> Bool
    ) async throws {
        let preview = id ?? newest.value
        var asks = 4000
        while !holds((try? await host.shownPreview(preview: preview))?.shown) {
            asks -= 1
            if asks == 0 { throw Never_("\(what) on preview \(preview)") }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    /// Waits until the preview under `id`, the newest one where none is named, has put more frames into its
    /// texture than `were` had: the frame a call was waiting for has been drawn, told and all.
    private func moreFrames(than were: Int64, on id: Int64? = nil) async throws {
        try await shown("a frame beyond \(were) is drawn", on: id) { ($0?.drawn ?? 0) > were }
    }

    /// Waits until the preview under `id`, the newest one where none is named, has `seconds` shown, told and all.
    private func shownTold(_ seconds: Double, on id: Int64? = nil) async throws {
        try await shown("\(seconds) seconds are shown", on: id) { $0?.seconds == seconds }
    }

    /// Ticks the play's pacer at `micros` and waits for the frame it chose to be put into the texture.
    @discardableResult
    private func vsync(_ micros: Int64, drawsFrame: Bool = true) async throws -> Bool {
        let before = try await taken()
        let more = pacers.vsync(micros)
        if drawsFrame {
            var asks = 4000
            while try await taken() == before {
                asks -= 1
                if asks == 0 { throw Never_("the frame chosen at \(micros) is drawn") }
                try await Task.sleep(for: .milliseconds(2))
            }
            // What the frame told is sent before the next one is chosen, so no two of them share a send.
            await main.settle()
        }
        return more
    }

    /// How many frames have been put into a texture: each is announced to Flutter once.
    private func drawnCount() -> Int { textures.calls.value.filter { $0.hasPrefix("available") }.count }

    private func pixels(_ preview: PreviewMessage) -> Pixels? { textures.buffer(preview.textureId).map(Pixels.init) }

    // MARK: making one

    @Test func aPreviewRegistersATextureOfItsOwnOnTheMainThreadAndDrawsNothingYet() async throws {
        let preview = try await created(540, 960)
        #expect(preview.textureId == 41 && preview.feed == .frame)
        #expect(preview.size == PreviewSizeMessage(width: 540, height: 960))
        #expect(textures.calls.value == ["register 41"] && textures.offMain.value == 0)
        #expect(textures.buffer(41) == nil)
        #expect(await events().isEmpty)
        #expect(try await host.shownPreview(preview: preview.preview).shown == nil)
    }

    @Test func whatCannotBePreviewedIsRefusedByName() async throws {
        let plain = try await Self.started(NoPreviewEngine(), on: host)
        let unsupported = await failure { _ = try await created(of: plain) }
        let words = "the engine under handle \(plain) offers no preview: its plugin answers no preview requests"
        #expect(unsupported?.code == "unsupported" && unsupported?.message == words)
        #expect(unsupported?.details as? [String: String] == ["detail": words])
        let bare = CraftBridgeHost()
        let ofBare = try await Self.started(WatchedEngine(), on: bare)
        let noRegistry = await failure {
            _ = try await bare.createPreview(session: 1, handle: ofBare, size: PreviewSizeMessage(width: 1, height: 1))
        }
        #expect(noRegistry?.code == "unsupported")
        #expect(noRegistry?.message == "this host has no texture registry to make a preview's texture in")
        let noEngine = await failure { _ = try await created(of: 999_999) }
        #expect(noEngine?.message == "no engine is running under handle 999999")
        let calls: [() async throws -> Void] = [
            { _ = try await host.showPreview(preview: 999, token: 1, source: source(), seconds: 0) },
            { _ = try await host.playPreview(preview: 999, token: 1, source: source(), play: play()) },
            { try await host.awaitPlayEnd(preview: 999, token: 1) },
            { _ = try await host.stopPlay(preview: 999, token: 1) },
            { _ = try await host.stopPreview(preview: 999, token: 1) },
            { _ = try await host.shownPreview(preview: 999) },
            { _ = try await host.sizePreview(preview: 999, size: PreviewSizeMessage(width: 1, height: 1)) },
            { try await host.endPreview(preview: 999) },
        ]
        for call in calls {
            let error = await failure(call)
            #expect(error?.code == "unknown-preview" && error?.message == "no preview is held under id 999")
        }
    }

    // MARK: one frame

    @Test func aFrameIsCopiedIntoTheMiddleOfABufferOfTheSizeInUseAndAnnouncedOnTheMainThread() async throws {
        let preview = try await created(400, 400)
        clock.value = 1_005_000
        let shown = try await show(preview, 1.5, token: 7)
        #expect(
            shown
                == PreviewShownMessage(token: 7, seconds: 1.5, presentedMicros: 1_005_000, drawn: 1)
        )
        // The content is 1080 by 1920: fitted inside 400 by 400 it is 225 by 400, with bars at its sides.
        let picture = try #require(pixels(preview))
        #expect(picture.width == 400 && picture.height == 400)
        #expect(picture[10, 200] == [0, 0, 0, 0] && picture[390, 200] == [0, 0, 0, 0])
        #expect(picture.seconds(x: 200, y: 5) == 1.5)
        #expect(picture[87 + 56, 120] == [0, 0, 128, 128])
        #expect(picture[87 + 168, 120] == [255, 0, 0, 255])
        #expect(picture[87 + 56, 280] == [0, 64, 64, 64])
        #expect(picture[87 + 168, 280] == [0, 191, 0, 191])
        #expect(CVPixelBufferGetPixelFormatType(try #require(textures.buffer(41))) == kCVPixelFormatType_32BGRA)
        #expect(CVPixelBufferGetIOSurface(try #require(textures.buffer(41))) != nil)
        await main.settle()
        #expect(textures.calls.value == ["register 41", "available 41"] && textures.offMain.value == 0)
        let events = await events()
        #expect(events.compactMap { $0.status?.state } == [.ready])
        #expect(events.compactMap(\.shown) == [shown])
        #expect(events.compactMap { $0.stats?.drawn } == [1])
        #expect(sendsOffMain.value == 0)
        // The frame shown is held, so no request is let go of.
        #expect(
            try await host.shownPreview(preview: preview.preview) == PreviewAnswerMessage(shown: shown, released: []))
    }

    @Test(arguments: [
        [540, 960, 1080, 1920, 540, 960], [2160, 3840, 1080, 1920, 1080, 1920], [2000, 2000, 1080, 1920, 1920, 1920],
        [400, 400, 1080, 1920, 400, 400], [3840, 2160, 1080, 1920, 3413, 1920], [4000, 1000, 1920, 1080, 4000, 1000],
        [8000, 9000, 1920, 1080, 1920, 2160], [1, 1, 1080, 1920, 1, 1],
        [30_000, 17_895, 1080, 1920, 3219, 1920],
    ])
    func theSizeInUseIsTheAskedSizeScaledDownToWhereTheFittedContentIsAtItsOwnPixels(sizes: [Int]) async throws {
        let preview = try await created(Int64(sizes[0]), Int64(sizes[1]))
        // Before a frame says how large the content is, the size in use is the size asked.
        #expect(preview.size == PreviewSizeMessage(width: Int64(sizes[0]), height: Int64(sizes[1])))
        _ = try await show(preview, 0, source: source(sizes[2], sizes[3]))
        let picture = try #require(pixels(preview))
        #expect(picture.width == sizes[4] && picture.height == sizes[5])
        let told = await events().compactMap(\.size)
        let inUse = PreviewSizeMessage(width: Int64(sizes[4]), height: Int64(sizes[5]))
        #expect(told == (inUse == preview.size ? [] : [inUse]))
    }

    @Test func aContentThatChangesShapeLeavesNothingOfTheOlderPictureAroundTheNewer() async throws {
        let preview = try await created(400, 400)
        // Tall pictures first, until every buffer of the pool has held one; then wide ones into the same buffers.
        for n in 0..<4 { _ = try await show(preview, Double(n)) }
        for n in 0..<4 { _ = try await show(preview, Double(n), source: source(1920, 1080)) }
        let picture = try #require(pixels(preview))
        // The wide picture is 400 by 225, from row 87 down. Above it the tall one had its blue block.
        #expect(picture[200, 40] == [0, 0, 0, 0] && picture[200, 360] == [0, 0, 0, 0])
        #expect(picture.seconds(x: 200, y: 90) == 3)
        #expect(notes.value.filter { $0.contains("of the pool made") }.count <= PreviewBuffers.threshold)
        // A size in use that moves is a new pool, behind the same texture.
        _ = try await show(preview, 1, source: source(200, 300))
        #expect(pixels(preview).map { [$0.width, $0.height] } == [300, 300])
        #expect(textures.calls.value.filter { $0.hasPrefix("register") } == ["register 41"])
    }

    @Test func aConsumerThatHoldsEveryBufferCostsTheFrameAndNothingWaits() async throws {
        let preview = try await created()
        var held: [CVPixelBuffer] = []
        for n in 0..<PreviewBuffers.threshold {
            _ = try await show(preview, Double(n))
            held.append(try #require(textures.buffer(preview.textureId)))
        }
        #expect(Set(held.map { ObjectIdentifier($0) }).count == PreviewBuffers.threshold)
        // Every buffer of the pool is out: the frame is dropped, its request answers as one replaced, and it counts
        // there and not as drawn, since nothing of it reached the texture.
        #expect(try await show(preview, 9) == nil)
        #expect(pixels(preview)?.seconds(x: 100, y: 5) == 3)
        await main.advance(1000)
        let stats = await events().compactMap(\.stats).last
        #expect(stats?.replaced == 1 && stats?.drawn == Int64(PreviewBuffers.threshold))
        #expect(notes.value.filter { $0.contains("of the pool made") }.count == PreviewBuffers.threshold)
        held.removeAll()
        #expect(try await show(preview, 5)?.seconds == 5)
    }

    @Test func aPictureDrawnAgainWhileFlutterHoldsEveryBufferAsksNothingOfTheEngineUntilABufferIsFree() async throws {
        let preview = try await created()
        var held: [CVPixelBuffer] = []
        for n in 0..<PreviewBuffers.threshold {
            _ = try await show(preview, Double(n))
            held.append(try #require(textures.buffer(preview.textureId)))
        }
        try await eventually("every draw has ended") { self.draws.ended.value == PreviewBuffers.threshold }
        // A frame's announcement reaches the test on the main thread a moment after the draw that ends the frame:
        // the counts this test compares against must all have arrived before it takes them.
        try await eventually("every announcement has arrived") { self.drawnCount() == PreviewBuffers.threshold }
        let (frames, requests, drawn, delays) = (
            engine.frames.value, engine.requests.value, drawnCount(), main.delays.value.count
        )
        // The app leaves and comes back, so the texture's picture is drawn again: every buffer of the pool is held.
        await MainActor.run { previews.leftScreen() }
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the picture's draw has ended") { self.draws.ended.value == PreviewBuffers.threshold + 1 }
        #expect(main.delays.value.dropFirst(delays).last == Preview.bufferWaitMillis)
        // The pool is asked again after each wait, and the engine is asked for nothing while it stays full.
        for waits in 1...3 {
            await main.advance(Preview.bufferWaitMillis)
            try await eventually("the pool was asked again") {
                self.draws.ended.value == PreviewBuffers.threshold + 1 + waits
            }
        }
        try await noDrawsInFlight("every asking of the pool the waits started has ended")
        #expect(engine.frames.value == frames && engine.requests.value == requests && drawnCount() == drawn)
        // Flutter lets its buffers go, and the picture is drawn once the wait has passed.
        held.removeAll()
        await main.advance(Preview.bufferWaitMillis)
        try await eventually("the picture is drawn") { self.drawnCount() == drawn + 1 }
        try await eventually("the draw has ended") { self.draws.ended.value == PreviewBuffers.threshold + 5 }
        #expect(engine.frames.value == frames + 1 && engine.requests.value == requests + 1)
        // Nothing waits any more: no further wait is posted.
        let waited = main.delays.value.count
        await main.advance(Preview.bufferWaitMillis * 4)
        try await noDrawsInFlight("no callback the waits owed started a draw of its own")
        #expect(main.delays.value.count == waited && engine.frames.value == frames + 1)
    }

    @Test func aPictureDroppedAgainBeforeAnEarlierWaitArrivesPollsThePoolForTheNewerWaitOnly() async throws {
        let preview = try await created()
        var held: [CVPixelBuffer] = []
        for n in 0..<PreviewBuffers.threshold {
            _ = try await show(preview, Double(n))
            held.append(try #require(textures.buffer(preview.textureId)))
        }
        try await eventually("every draw has ended") { self.draws.ended.value == PreviewBuffers.threshold }
        // The app leaves and comes back: the redraw finds the pool full and waits the full wait before asking again.
        await MainActor.run { previews.leftScreen() }
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the redraw's draw has ended") { self.draws.ended.value == PreviewBuffers.threshold + 1 }
        // The app leaves and comes back again ten ms into that wait: a second picture is dropped, with a wait due
        // ten ms after the first. One wait at a time polls the pool: the newer drop's wait is now the newest.
        await main.advance(10)
        await MainActor.run { previews.leftScreen() }
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the second redraw has ended") { self.draws.ended.value == PreviewBuffers.threshold + 2 }
        // The first wait is due: the drop it waited for is no longer the newest, so it leaves the waiting alone and
        // the pool is asked nothing — not forty ms after the second drop, and the engine is asked nothing at all.
        await main.advance(40)
        try await noDrawsInFlight("the older wait's callback has finished whatever it began")
        #expect(draws.ended.value == PreviewBuffers.threshold + 2)
        #expect(engine.frames.value == PreviewBuffers.threshold && engine.requests.value == PreviewBuffers.threshold)
        // The second wait is due: it owns the waiting now and asks the pool alone, once and not twice.
        await main.advance(10)
        try await eventually("the pool was asked once") { self.draws.ended.value == PreviewBuffers.threshold + 3 }
        try await noDrawsInFlight("that one asking of the pool, and no other draw, has ended")
        #expect(draws.ended.value == PreviewBuffers.threshold + 3 && engine.frames.value == PreviewBuffers.threshold)
        // Flutter lets its buffers go: the one chain draws the picture, asking the engine for it once.
        let (frames, requests, drawn) = (engine.frames.value, engine.requests.value, drawnCount())
        held.removeAll()
        await main.advance(Preview.bufferWaitMillis)
        try await eventually("the picture is drawn") { self.drawnCount() == drawn + 1 }
        #expect(engine.frames.value == frames + 1 && engine.requests.value == requests + 1)
    }

    // MARK: the largest size a preview takes

    /// What a preview refused for its size says: the size asked, and both limits, by their numbers.
    private func tooLarge(_ width: Int, _ height: Int) -> String {
        "a preview of \(width) x \(height) pixels is refused: no side may be over 30000 pixels "
            + "and no preview over 536870912 pixels in all"
    }

    @Test(arguments: [
        [30_001, 1], [1, 30_001], [2_147_483_647, 1], [1 << 30, 1], [16_777_216, 256], [30_000, 17_896],
        [23_171, 23_171], [30_000, 30_000],
    ])
    func aSizeOverTheLimitInASideOrInAllIsRefusedByNameBeforeAPoolIsAsked(size: [Int]) async throws {
        let refused = await failure { _ = try await created(Int64(size[0]), Int64(size[1])) }
        #expect(refused?.code == "invalidParams")
        #expect(refused?.message == tooLarge(size[0], size[1]))
        #expect(refused?.details as? [String: String] == ["detail": tooLarge(size[0], size[1])])
        // Nothing was made for it: no texture, no frame and no pool.
        #expect(textures.calls.value.isEmpty && engine.frames.value == 0 && pools.asked.value.isEmpty)
        // A preview that has its pool is refused a new size the same way, and keeps the size it had.
        let preview = try await created(540, 960)
        _ = try await show(preview, 1)
        let before = pools.asked.value
        let resized = await failure {
            _ = try await host.sizePreview(
                preview: preview.preview, size: PreviewSizeMessage(width: Int64(size[0]), height: Int64(size[1])))
        }
        #expect(resized?.code == "invalidParams" && resized?.message == tooLarge(size[0], size[1]))
        _ = try await show(preview, 2)
        #expect(pools.asked.value == before && before == [PixelSize(width: 540, height: 960)])
        #expect(pixels(preview).map { [$0.width, $0.height] } == [540, 960])
    }

    @Test(arguments: [
        [30_000, 17_895, 3219, 1920], [23_170, 23_170, 1920, 1920], [30_000, 1, 30_000, 1], [1, 30_000, 1, 30_000],
    ])
    func theLargestFramesTheEngineRendersAreTakenAndNotRefused(sizes: [Int]) async throws {
        let preview = try await created(Int64(sizes[0]), Int64(sizes[1]))
        #expect(preview.size == PreviewSizeMessage(width: Int64(sizes[0]), height: Int64(sizes[1])))
        _ = try await show(preview, 1)
        #expect(pools.asked.value == [PixelSize(width: sizes[2], height: sizes[3])])
        #expect(pixels(preview).map { [$0.width, $0.height] } == [sizes[2], sizes[3]])
        // Taken again at a new size, the largest in a side and in all.
        let resized = try await host.sizePreview(
            preview: preview.preview, size: PreviewSizeMessage(width: 30_000, height: 17_895))
        #expect(resized == PreviewSizeMessage(width: 3219, height: 1920))
    }

    @Test func theLimitIsHeldToTheOneDartStates() throws {
        #expect(maxPreviewSide == 30_000 && maxPreviewPixels == 1 << 29)
        // A frame the parent's boundary carries is at most this many pixels, four bytes each; the limit is the least
        // power of two over them.
        let carried = (Int(Int32.max) - 16) / 4
        #expect(carried < maxPreviewPixels && carried >= maxPreviewPixels / 2)
    }

    /// A preview of `engine` whose texture no buffer can be made for (`givesNoBuffer`).
    private func unservable(of engine: Int64) async throws -> PreviewMessage {
        try givesNoBuffer(PixelSize(width: 7, height: 1))
        return try await created(7, 1, of: engine)
    }

    /// Has the pool a preview asks for at `size` be one CoreVideo makes and then refuses a buffer of by its size alone,
    /// taking no memory: it is made at the widest size CoreVideo can be asked for. The refusal is asked for first,
    /// where nothing is written: a system that gave the buffer would have the preview's own draw clear eight
    /// gigabytes of it.
    private func givesNoBuffer(_ size: PixelSize) throws {
        let widest = PixelSize(width: Int(Int32.max), height: 1)
        _ = try #require(throws: PreviewBufferFailure.self) {
            _ = try PreviewBuffers().take(widest)
        }
        pools.make(size, as: widest)
    }

    @Test func aPoolThatCannotMakeABufferLosesThePreviewWithTheTypedErrorAndTheNextFrameDrawnClearsIt() async throws {
        let made = try await unservable(of: try await Self.started(ScriptedEngine(), on: host))
        let error = await failure { _ = try await show(made, 0) }
        let words = "the native side failed: the pool gave no buffer (CoreVideo answered -6662)"
        #expect(error?.code == "internal" && error?.message == words)
        #expect(textures.buffer(made.textureId) == nil)
        let told = await events().compactMap(\.status).last
        #expect(told?.state == .lost && told?.failure?.kind == "internal" && told?.failure?.message == words)
        // A size the pool can serve is drawn, and the status is ready again with no error.
        _ = try await host.sizePreview(preview: made.preview, size: PreviewSizeMessage(width: 540, height: 960))
        _ = try await show(made, 1)
        let after = await events().compactMap(\.status).last
        #expect(after?.state == .ready && after?.failure == nil)
        #expect(textures.buffer(made.textureId) != nil)
    }

    @Test func aBufferFailureAfterTheEnginesEndTellsNothingMore() async throws {
        var scripted = ScriptedEngine()
        let rendering = Gate()
        scripted.rendering = rendering
        let running = try await Self.started(scripted, on: host)
        let made = try await unservable(of: running)
        let asked = showing(made, 0)
        await rendering.arrival()
        try await host.shutDown(handle: running)
        rendering.open()
        _ = try? await asked.value
        // The frame's buffer cannot be had, and the preview of an engine that has ended stays as it is.
        let told = await states()
        #expect(told.last == .unavailable && !told.contains(.lost))
    }

    @Test func whatTheEngineOrThePluginGetsWrongFailsInWords() async throws {
        let preview = try await created()
        let refused = await failure { _ = try await show(preview, 0, source: source(fail: "notFound")) }
        #expect(refused?.code == "notFound" && refused?.details as? [String: String] == ["detail": "the detail"])
        // A request the engine refuses leaves the status as it was.
        #expect(await states().isEmpty)
        var noContent = ScriptedEngine()
        noContent.params = PreviewParams(params: "{}", contentWidth: 0, contentHeight: 9)
        var endless = ScriptedEngine()
        endless.params = PreviewParams(params: "{}", contentWidth: 9, contentHeight: .max)
        var short = ScriptedEngine()
        short.picture = EngineFrame(width: 2, height: 2, format: .bgra8Premultiplied, data: Data(count: 15))
        var straight = ScriptedEngine()
        straight.picture = EngineFrame(width: 2, height: 2, format: .rgba8Straight, data: Data(count: 16))
        // Sizes whose product is past a whole number are no frame of the bytes, and end nothing.
        var enormous = ScriptedEngine()
        enormous.picture = EngineFrame(
            width: Int(UInt32.max), height: Int(UInt32.max), format: .bgra8Premultiplied, data: Data(count: 16))
        var boundless = ScriptedEngine()
        boundless.picture = EngineFrame(width: .max, height: .max, format: .bgra8Premultiplied, data: Data())
        let wrong: [(ScriptedEngine, String)] = [
            (noContent, "the plugin answered a preview's content as 0 x 9 pixels"),
            (endless, "the plugin answered a preview's content as 9 x 9223372036854775807 pixels"),
            (
                short,
                "the engine answered a preview frame that is not 2 x 2 pixels of premultiplied BGRA: 15 bytes of bgra8Premultiplied"
            ),
            (
                straight,
                "the engine answered a preview frame that is not 2 x 2 pixels of premultiplied BGRA: 16 bytes of rgba8Straight"
            ),
            (
                enormous,
                "the engine answered a preview frame that is not 4294967295 x 4294967295 pixels of premultiplied BGRA: 16 bytes of bgra8Premultiplied"
            ),
            (
                boundless,
                "the engine answered a preview frame that is not 9223372036854775807 x 9223372036854775807 pixels of premultiplied BGRA: 0 bytes of bgra8Premultiplied"
            ),
        ]
        for (scripted, words) in wrong {
            let made = try await created(of: try await Self.started(scripted, on: host))
            let error = await failure { _ = try await show(made, 0) }
            #expect(error?.code == "internal" && error?.message == words)
            #expect(textures.buffer(made.textureId) == nil)
        }
    }

    // MARK: latest wins

    @Test func aNewerRequestReplacesTheOneWaitingAndNeverTheOneBeingDrawn() async throws {
        let preview = try await created()
        let rendering = Gate()
        engine.gate.value = rendering
        let first = showing(preview, 1)
        await rendering.arrival()
        let second = showing(preview, 2)
        let third = showing(preview, 3)
        #expect(try await second.value == nil)
        engine.gate.value = nil
        rendering.open()
        #expect(try await first.value?.seconds == 1)
        #expect(try await third.value?.seconds == 3)
        #expect(pixels(preview)?.seconds(x: 100, y: 5) == 3)
        // The request that was replaced was never built, let alone rendered.
        #expect(engine.requests.value == 2 && engine.frames.value == 2)
        await main.advance(1000)
        let stats = await events().compactMap(\.stats).last
        #expect(stats?.replaced == 1 && stats?.drawn == 2)
    }

    @Test func aRequestThatArrivesAfterANewerOneIsNotDrawnOverIt() async throws {
        let preview = try await created()
        #expect(try await show(preview, 2, token: 9)?.seconds == 2)
        // The late request answers with no frame, and is let go of in that answer: nothing of the preview holds it.
        #expect(
            try await host.showPreview(preview: preview.preview, token: 3, source: source(), seconds: 1)
                == PreviewAnswerMessage(shown: nil, released: [3]))
        #expect(pixels(preview)?.seconds(x: 100, y: 5) == 2)
        #expect(try await show(preview, 3, token: 10)?.seconds == 3)
    }

    @Test func anAnswerNamesEachRequestThePreviewHasLetGoOfOnceWhenItIsNeitherShownNorDrawnAgain() async throws {
        let preview = try await created()
        func released(_ token: Int64) async throws -> [Int64] {
            try await host.showPreview(preview: preview.preview, token: token, source: source(), seconds: Double(token))
                .released
        }
        #expect(try await released(1) == [])
        // The second is shown and drawn again: the first has left both places.
        #expect(try await released(2) == [1])
        #expect(try await host.shownPreview(preview: preview.preview).released == [])
        #expect(try await released(4) == [2])
        #expect(try await host.stopPreview(preview: preview.preview, token: 5).released == [])
    }

    @Test func aShowOrAPlayThePreviewRefusesNeverBecomesItsSoNoAnswerNamesIt() async throws {
        let preview = try await created()
        _ = try await show(preview, 1, token: 1)
        // The engine refuses the frame of the second, and the first frame of the third.
        let refusedShow = await failure {
            _ = try await host.showPreview(
                preview: preview.preview, token: 2, source: source(fail: "notFound"), seconds: 2)
        }
        #expect(refusedShow?.code == "notFound")
        let refused = try await played(preview, token: 3, source: source(fail: "notFound"))
        pacers.vsync(Self.t0)
        #expect(await failure { _ = try await refused.value }?.code == "notFound")
        // The fourth reaches the preview after the stop asked after it. No answer before it or after it names one.
        #expect(try await host.stopPreview(preview: preview.preview, token: 5).released == [])
        let late = await failure {
            _ = try await host.playPreview(preview: preview.preview, token: 4, source: source(), play: play())
        }
        #expect(late?.code == "preview-play-ended")
        #expect(try await host.shownPreview(preview: preview.preview).released == [])
    }

    @Test func eachPlaysAnswerLetsGoOfThePlayBeforeItSoWhatThePreviewHoldsDoesNotGrowWithItsPlays() async throws {
        let preview = try await created()
        // Only each play's own answer is waited for: an answer to a question for the newest frame would let go too.
        var released: [[Int64]] = []
        for token: Int64 in 1...5 {
            let starting = try await played(
                preview, play(from: Double(token)), token: token, source: source(1000 + Int(token)))
            pacers.vsync(Self.t0 + token * 1_000_000)
            released.append(try await starting.value.released)
        }
        #expect(released == [[], [1], [2], [3], [4]])
        #expect(try await host.shownPreview(preview: preview.preview).released == [])
    }

    // MARK: the generation

    @available(iOS 18, *)
    @Test func leavingTheScreenOvertakesARenderWhichIsDrawnWhenTheAppIsBack() async throws {
        let preview = try await created()
        let rendering = Gate()
        engine.gate.value = rendering
        let asked = showing(preview, 1)
        await rendering.arrival()
        await MainActor.run { previews.leftScreen() }
        #expect(await states() == [.lost])
        engine.gate.value = nil
        rendering.open()
        // A request made while the app is off the screen waits with it, and the newest of them is the one drawn.
        let later = try await waitingShow(preview, 2)
        try await noDrawsInFlight("the overtaken render has ended")
        #expect(later.waits && textures.buffer(preview.textureId) == nil && drawnCount() == 0)
        let refused = await failure {
            _ = try await host.playPreview(preview: preview.preview, token: 50, source: source(), play: play())
        }
        #expect(refused?.code == "preview-lost")
        #expect(refused?.message == "the preview has no surface to play on until the app is back on the screen")
        await MainActor.run { previews.backOnScreen() }
        #expect(try await later.task.value?.seconds == 2)
        #expect(try await asked.value == nil)
        #expect(pixels(preview)?.seconds(x: 100, y: 5) == 2)
        #expect(await states() == [.lost, .ready])
        #expect(
            notes.value.contains("the app left the screen") && notes.value.contains("the app is back on the screen"))
    }

    @Test func aDrawThatBeginsOnceTheAppHasLeftAgainDrawsNothingAndTheNextReturnDrawsItAndTellsDart() async throws {
        let preview = try await created()
        _ = try await show(preview, 1.5)
        await MainActor.run { previews.leftScreen() }
        // The app comes back, and leaves again before the picture it draws again has begun.
        draws.hold()
        await MainActor.run { previews.backOnScreen() }
        await MainActor.run { previews.leftScreen() }
        draws.release()
        try await eventually("the draw has ended") { self.draws.ended.value == 2 }
        #expect(drawnCount() == 1)
        #expect(await states().last == .lost)
        clock.value = Self.t0 + 9_000_000
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the picture is drawn again") { self.draws.ended.value == 3 && self.drawnCount() == 2 }
        #expect(await states().last == .ready)
        #expect(await events().compactMap(\.shown).last?.presentedMicros == Self.t0 + 9_000_000)
    }

    @Test func aDrawThatBeginsAsTheAppLeavesLeavesTheNextReturnToDrawThePictureAndTellDart() async throws {
        let preview = try await created()
        _ = try await show(preview, 1.5)
        await MainActor.run { previews.leftScreen() }
        draws.hold()
        await MainActor.run { previews.backOnScreen() }
        // Either may come first, and a draw that does draws what it may: what both orders owe is the return's picture.
        let begun = Shared(false)
        let leaving = Task { @MainActor in
            begun.value = true
            previews.leftScreen()
        }
        try await eventually("the app is leaving") { begun.value }
        draws.release()
        await leaving.value
        try await eventually("the draw has ended") { self.draws.ended.value == 2 }
        await main.settle()
        let before = drawnCount()
        clock.value = Self.t0 + 9_000_000
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the picture is drawn again") {
            self.draws.ended.value == 3 && self.drawnCount() == before + 1
        }
        #expect(await states().last == .ready)
        #expect(await events().compactMap(\.shown).last?.presentedMicros == Self.t0 + 9_000_000)
    }

    @Test func aDrawStillBuildingItsFrameAsTheAppLeavesDrawsNothingAndTheReturnDrawsIt() async throws {
        let preview = try await created()
        let building = Gate()
        engine.requestGate.value = building
        let asked = showing(preview, 1)
        await building.arrival()
        await MainActor.run { previews.leftScreen() }
        engine.requestGate.value = nil
        building.open()
        try await eventually("the draw has ended") { self.draws.ended.value == 1 }
        // The engine's frame is asked for as soon as the request is built, so one that was not asked for was not begun.
        #expect(engine.frames.value == 0 && textures.buffer(preview.textureId) == nil)
        await MainActor.run { previews.backOnScreen() }
        #expect(try await asked.value?.seconds == 1)
        #expect(engine.frames.value == 1 && textures.buffer(preview.textureId) != nil)
    }

    @Test func aFrameAPlayChoseAsTheAppLeftDisplacesNoRequestThatWaitsAndIsNotDrawnOnTheReturn() async throws {
        let preview = try await created()
        _ = try await played(preview)
        try await vsync(Self.t0)
        // The pacer chooses its next frame on its own thread a moment before the app leaves the screen.
        let choosing = Task.detached { [pacers] in pacers.vsync(Self.t0 + 100_000) }
        try await Task.sleep(for: .milliseconds(20))
        await MainActor.run { previews.leftScreen() }
        let asked = showing(preview, 3)
        _ = await choosing.value
        try await Task.sleep(for: .milliseconds(100))
        await main.settle()
        let before = drawnCount()
        await MainActor.run { previews.backOnScreen() }
        #expect(try await asked.value?.seconds == 3)
        await main.settle()
        #expect(drawnCount() == before + 1 && pixels(preview)?.seconds(x: 100, y: 5) == 3)
    }

    @Test func aFrameAPlayChoseBeforeATripThatBeginsAfterItIsNotDrawnAndTheReturnDrawsThePicture() async throws {
        let preview = try await created()
        _ = try await played(preview)
        try await vsync(Self.t0)
        draws.hold()
        pacers.vsync(Self.t0 + 100_000)
        await MainActor.run { previews.leftScreen() }
        clock.value = Self.t0 + 9_000_000
        await MainActor.run { previews.backOnScreen() }
        draws.release()
        try await eventually("a frame is drawn on the return") {
            self.draws.ended.value == 2 && self.drawnCount() == 2
        }
        #expect(pixels(preview)?.seconds(x: 100, y: 5) == 0)
        let told = await events().compactMap(\.shown).last
        #expect(told?.seconds == 0 && told?.presentedMicros == Self.t0 + 9_000_000)
        #expect(await states().last == .ready)
    }

    @Test func aFrameAPlayChoseAndThatBeginsAfterItsStopOrAfterANewerPlayIsNotDrawn() async throws {
        let preview = try await created()
        _ = try await played(preview)
        try await vsync(Self.t0)
        draws.hold()
        pacers.vsync(Self.t0 + 100_000)
        let token = nextToken()
        let stopping = Task { try await host.stopPreview(preview: preview.preview, token: token).shown }
        try await eventually("the play has ended") { self.pacers.started.value[0].stopped.value }
        draws.release()
        #expect(try await stopping.value?.seconds == 0)
        #expect(drawnCount() == 1)
        _ = try await played(preview, play(from: 2))
        try await vsync(Self.t0)
        draws.hold()
        pacers.vsync(Self.t0 + 100_000)
        _ = try await played(preview, play(from: 4))
        pacers.vsync(Self.t0)
        draws.release()
        try await eventually("the newer play's first frame is drawn") {
            self.pixels(preview)?.seconds(x: 100, y: 5) == 4 && self.drawnCount() >= 3
        }
        #expect(drawnCount() == 3)
    }

    @Test func theAppEnteringTheBackgroundAndComingBackIsHeardFromTheSystemAndStopsBeingHeardAtTheDetach() async throws
    {
        let preview = try await created()
        _ = try await show(preview, 1.5)
        await MainActor.run { previews.followApp() }
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try await eventually("the app is known to have left") { self.notes.value.contains("the app left the screen") }
        #expect(await states().suffix(1) == [.lost])
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        try await eventually("the picture is drawn again") { self.draws.ended.value == 2 && self.drawnCount() == 2 }
        #expect(await states().suffix(2) == [.lost, .ready])
        await MainActor.run { previews.detach() }
        // The detach ends every preview, so only one the host makes afterwards shows whether it still follows the app.
        _ = try await show(try await created(), 1.5)
        let told = await events().count
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(await events().count == told)
    }

    @Test func aTextureThatComesBackIsDrawnAgainAsItWasAndOneNeverDrawnIsAsItWasMade() async throws {
        let drawn = try await created()
        _ = try await show(drawn, 1.5)
        let fresh = try await created()
        await MainActor.run { previews.leftScreen() }
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the picture is drawn again") { self.drawnCount() == 2 }
        try await eventually("both are told") { self.told.value.compactMap(\.status).count >= 5 }
        let events = await events()
        #expect(
            events.filter { $0.preview == drawn.preview }.compactMap { $0.status?.state } == [.ready, .lost, .ready])
        #expect(events.filter { $0.preview == fresh.preview }.compactMap { $0.status?.state } == [.lost, .starting])
        // The picture drawn again is reported again, as the same request put at a later moment.
        #expect(events.filter { $0.preview == drawn.preview }.compactMap { $0.shown?.drawn } == [1, 2])
    }

    @Test func aNewSizeOvertakesARenderAndAtRestDrawsTheLastRequestAgain() async throws {
        let preview = try await created(540, 960)
        _ = try await show(preview, 1)
        let rendering = Gate()
        engine.gate.value = rendering
        let asked = showing(preview, 2)
        await rendering.arrival()
        #expect(
            try await host.sizePreview(preview: preview.preview, size: PreviewSizeMessage(width: 270, height: 480))
                == PreviewSizeMessage(width: 270, height: 480))
        engine.gate.value = nil
        rendering.open()
        #expect(try await asked.value?.seconds == 2)
        // The frame rendered for the old size was not put: the texture went from the first picture to the new size.
        #expect(pixels(preview).map { [$0.width, $0.height] } == [270, 480])
        // The answer comes before the announcement of the frame, which is handed to the main thread.
        try await eventually("the picture is drawn") { self.drawnCount() == 2 }
        // At rest the last request is drawn again at the new size, and the same size again draws nothing.
        _ = try await host.sizePreview(preview: preview.preview, size: PreviewSizeMessage(width: 135, height: 240))
        try await eventually("the picture is drawn again") { self.drawnCount() == 3 }
        #expect(pixels(preview).map { [$0.width, $0.height] } == [135, 240])
        #expect(pixels(preview)?.seconds(x: 60, y: 2) == 2)
        _ = try await host.sizePreview(preview: preview.preview, size: PreviewSizeMessage(width: 135, height: 240))
        // A size asked above the content changes what is asked and not what is in use.
        #expect(
            try await host.sizePreview(preview: preview.preview, size: PreviewSizeMessage(width: 1080, height: 1920))
                == PreviewSizeMessage(width: 1080, height: 1920))
        try await eventually("the picture is drawn at the content's own size") { self.drawnCount() == 4 }
        #expect(
            try await host.sizePreview(preview: preview.preview, size: PreviewSizeMessage(width: 2160, height: 3840))
                == PreviewSizeMessage(width: 1080, height: 1920))
        try await Task.sleep(for: .milliseconds(100))
        #expect(drawnCount() == 4)
    }

    @Test func endingAPreviewOvertakesARenderAndNoFrameIsAnnouncedAfterItsTextureHasGone() async throws {
        let preview = try await created()
        _ = try await show(preview, 1)
        let rendering = Gate()
        engine.gate.value = rendering
        let asked = showing(preview, 2)
        await rendering.arrival()
        try await host.endPreview(preview: preview.preview)
        engine.gate.value = nil
        rendering.open()
        #expect(try await asked.value == nil)
        await main.settle()
        #expect(
            textures.calls.value == ["register 41", "available 41", "unregister 41"] && textures.offMain.value == 0)
        let gone = await failure { _ = try await show(preview, 3) }
        #expect(gone?.code == "unknown-preview")
    }

    @Test func endingAPreviewAnswersTheRequestThatWaitsAtOnceAndTheOneBeingDrawnWhenItIsDone() async throws {
        let preview = try await created()
        let rendering = Gate()
        engine.gate.value = rendering
        let answered = Shared(false)
        let drawn = showing(preview, 1)
        let drawing = Task {
            defer { answered.value = true }
            return try await drawn.value
        }
        await rendering.arrival()
        let replaced = showing(preview, 2)
        let waiting = showing(preview, 3)
        #expect(try await replaced.value == nil)
        try await host.endPreview(preview: preview.preview)
        #expect(try await waiting.value == nil)
        #expect(!answered.value)
        engine.gate.value = nil
        rendering.open()
        #expect(try await drawing.value == nil)
    }

    // MARK: a play

    @Test func aPlayCountsFramesFromTheVsyncItStartedAtAndAnswersThatVsync() async throws {
        let preview = try await created()
        let started = try await played(preview, play(from: 1))
        #expect(try await vsync(Self.t0))
        #expect(try await started.value.startMicros == Self.t0)
        // Half a frame later nothing new is chosen, since frames are counted towards zero; a frame later the next one
        // is.
        #expect(try await vsync(Self.t0 + 16_667, drawsFrame: false))
        try await Task.sleep(for: .milliseconds(100))
        #expect(engine.requests.value == 1)
        #expect(try await vsync(Self.t0 + 33_334))
        #expect(pixels(preview)?.seconds(x: 100, y: 5) == 1.033)
        #expect(try await vsync(Self.t0 + 1_000_000))
        #expect(engine.requests.value == 3)
        let shown = await events().compactMap(\.shown)
        #expect(shown.map(\.seconds) == [1, 31.0 / 30, 2] && shown.allSatisfy { $0.token == tokens.value })
    }

    @Test(arguments: [
        ClockCase(from: 0.49, moments: [0, 100_000], seconds: [0.5, 0.6]),
        ClockCase(rate: 0.5, moments: [0, 66_667, 1_000_000], seconds: [0, 1.0 / 30, 0.5]),
        ClockCase(rate: 2, moments: [0, 1_000_000], seconds: [0, 2]),
        ClockCase(from: 2, rate: -1, moments: [0, 33_334, 1_000_000, 9_000_000], seconds: [2, 59.0 / 30, 1, 0]),
        ClockCase(until: 1, moments: [0, 966_667, 1_000_000], seconds: [0, 29.0 / 30, 1]),
        ClockCase(
            from: 1, until: 2, loop: true, moments: [0, 966_667, 1_000_000, 2_500_000], seconds: [1, 59.0 / 30, 1, 1.5]),
        ClockCase(
            from: 2, rate: -1, until: 1, loop: true, moments: [0, 966_667, 1_000_000], seconds: [2, 31.0 / 30, 2]),
        ClockCase(from: 2, until: 1, moments: [0, 1_000_000], seconds: [2, 3]),
    ])
    func aPlayChoosesItsFramesAsThePlaybackClockDoes(of play: ClockCase) async throws {
        let preview = try await created()
        let started = try await played(
            preview, self.play(from: play.from, rate: play.rate, until: play.until, loop: play.loop))
        for after in play.moments { try await vsync(Self.t0 + after) }
        _ = try await started.value
        #expect(await events().compactMap { $0.shown?.seconds } == play.seconds)
    }

    @Test(arguments: [24_000.0 / 1001, 24, 30_000.0 / 1001, 30, 60])
    func aPlayAsksForEachFrameAtThatFramesOwnTimeToTheLastBit(at fps: Double) async throws {
        // How a play goes, then the frames of it that are ticked and the frame of the composition each chooses.
        let hour = Int64(3600 * fps)
        let looped = play(from: 7 / fps, fps: fps, until: 107 / fps, loop: true)
        let plays: [(PreviewPlayMessage, [Int64], (Int64) -> Int64)] = [
            (play(fps: fps), [0, 1, 2, 3, 7, 100, 1001, hour], { $0 }),
            (play(from: 7 / fps, fps: fps), [0, 1, 1001, hour], { 7 + $0 }),
            (play(fps: fps, rate: 2), [0, 1, 1001, hour], { $0 }),
            (play(fps: fps, rate: 0.5), [0, 1, 1001, hour], { $0 }),
            (play(from: 7 / fps, fps: fps, until: 107 / fps), [0, 99, 100], { 7 + $0 }),
            (looped, [0, 99, 100, 250], { 7 + $0 % 100 }),
        ]
        for (how, ticked, chosen) in plays {
            let preview = try await created()
            _ = try await played(preview, how)
            let before = engine.times.value.count
            for frame in ticked {
                // One microsecond into the frame, which no rounding of a clock moves out of it.
                let into = Int64(Double(frame) * 1_000_000 / (fps * how.rate)) + 1
                try await vsync(Self.t0 + (frame == 0 ? 0 : into))
            }
            #expect(Array(engine.times.value.dropFirst(before)) == ticked.map { Double(chosen($0)) / fps }, "\(how)")
            try await host.endPreview(preview: preview.preview)
        }
    }

    @Test func aPlayAtTheFurthestNumbersDartLetsThroughIsPacedAsAnyOther() async throws {
        // How a play goes, then what it asks for at the start and, at a million frames a second, an hour later.
        let looped = play(from: 1e12 - 1e9, fps: 1, rate: 1e6, until: 1e12, loop: true)
        let plays: [(PreviewPlayMessage, [Double])] = [
            (play(from: 1e12, fps: 1, rate: 1e6), [1e12, 1e12 + 3.6e9]),
            (play(from: 1e12, fps: 1, rate: -1e6, until: -1e12), [1e12, 1e12 - 3.6e9]),
            (looped, [1e12 - 1e9, 1e12 - 4e8]),
            (play(from: -1e12, fps: 1, rate: 1e6, until: 1e12), [0]),
        ]
        for (how, seconds) in plays {
            let preview = try await created()
            _ = try await played(preview, how)
            let before = engine.times.value.count
            for hour in seconds.indices { try await vsync(Self.t0 + Int64(hour) * 3_600_000_000) }
            #expect(Array(engine.times.value.dropFirst(before)) == seconds, "\(how)")
            try await host.endPreview(preview: preview.preview)
        }
    }

    @Test(arguments: [
        (0.49999999999999994, 0.0), (0.5, 1), (1.5, 2), (2.5, 3), (999_999_999_999.5, 1e12), (-0.49999999999999994, 0),
        (-0.5, -1), (-2.5, -3),
    ])
    func aStartOrAnEndBetweenTwoFramesIsTheNearerAndAHalfTheFurtherFromZero(at: Double, nearest: Double) {
        // Ten seconds of a play of a frame a second.
        func shown(from: Double = 0, rate: Double = 1, until: Double? = nil) -> Double {
            let clock = PlayClock(from: from, framesPerSecond: 1, rate: rate, until: until, loop: false)
            return clock.seconds(of: clock.frame(atMicros: 10_000_000))
        }
        #expect(shown(from: at) == nearest + 10)
        #expect(shown(rate: nearest < 0 ? -1 : 1, until: at) == min(10, max(0, nearest)))
    }

    @Test func aPlayThatReachesAnEndItHoldsWantsNoMoreVsyncsOnceItsFrameThereIsDrawn() async throws {
        let held = try await created()
        _ = try await played(held, play(until: 1))
        #expect(try await vsync(Self.t0))
        #expect(try await vsync(Self.t0 + 500_000))
        #expect(try await vsync(Self.t0 + 1_000_000))
        #expect(try await !vsync(Self.t0 + 2_000_000, drawsFrame: false))
        let looping = try await created()
        _ = try await played(looping, play(until: 1, loop: true))
        #expect(try await vsync(Self.t0))
        #expect(try await vsync(Self.t0 + 1_000_000, drawsFrame: false))
    }

    @available(iOS 18, *)
    @Test func stopEndsThePacerAnswersTheLastFrameDrawnAndIsFinal() async throws {
        let preview = try await created()
        _ = try await played(preview, play(reportShown: false))
        try await vsync(Self.t0)
        let rendering = Gate()
        engine.gate.value = rendering
        pacers.vsync(Self.t0 + 100_000)
        await rendering.arrival()
        // The stop waits for the frame of the play that is being drawn, so that its answer is final.
        let stopping = try await waitingStop(preview)
        engine.gate.value = nil
        rendering.open()
        let last = try await stopping.task.value
        #expect(last?.seconds == 0.1)
        #expect(pacers.started.value[0].stopped.value)
        // A vsync that was already on its way finds the play over, and a play that tells no frames told none.
        #expect(try await !vsync(Self.t0 + 200_000, drawsFrame: false))
        #expect(try await host.shownPreview(preview: preview.preview).shown == last)
        #expect(await events().compactMap(\.shown).isEmpty)
        // The note is made when the play ends, with the frame that was still being drawn not yet counted.
        #expect(
            notes.value.contains { $0.hasPrefix("a play ended (it was stopped): it put 1 frames into the texture") })
    }

    @Test func aFrameOfAPlayThatLeavesUndrawnLeavesWhatThePreviewLetGoOfToTheNextAnswer() async throws {
        let preview = try await created()
        let started = try await played(preview, token: 1)
        pacers.vsync(Self.t0)
        _ = try await started.value
        // A show drawn while the play goes on, whose place the play's next frame takes: the show has left both places,
        // and no answer has said so. Each step waits on its own answer or on the draws, since a question for the
        // newest frame would hand the show over.
        #expect(
            try await host.showPreview(preview: preview.preview, token: 2, source: source(), seconds: 5).released == [])
        pacers.vsync(Self.t0 + 100_000)
        try await noDrawsInFlight("the play's next frame is drawn")
        let rendering = Gate()
        engine.gate.value = rendering
        pacers.vsync(Self.t0 + 200_000)
        await rendering.arrival()
        pacers.vsync(Self.t0 + 300_000)
        // The stop ends the play, so the frame that waits leaves undrawn, with no call to answer, and the stop waits
        // for the frame being drawn.
        let stopping = Task { try await host.stopPreview(preview: preview.preview, token: 3).released }
        try await eventually("the stop ends the play") { self.pacers.started.value[0].stopped.value }
        engine.gate.value = nil
        rendering.open()
        #expect(try await stopping.value == [2])
    }

    @Test func aStopWithNothingPlayingAnswersTheLastFrameDrawnAndWaitsForNoneThatIsBeingDrawn() async throws {
        let preview = try await created()
        // Nothing drawn and nothing asked: no frame, and nothing to let go of.
        #expect(
            try await host.stopPreview(preview: preview.preview, token: nextToken())
                == PreviewAnswerMessage(shown: nil, released: []))
        let drawn = try await show(preview, 1)
        let rendering = Gate()
        engine.gate.value = rendering
        let next = showing(preview, 2)
        await rendering.arrival()
        #expect(try await host.stopPreview(preview: preview.preview, token: nextToken()).shown == drawn)
        #expect(try await host.shownPreview(preview: preview.preview).shown == drawn)
        engine.gate.value = nil
        rendering.open()
        let second = try await next.value
        #expect(second?.drawn == 2)
        #expect(try await host.stopPreview(preview: preview.preview, token: nextToken()).shown == second)
    }

    @Test func aPlayThatAStopANewerPlayALossOrAnEndComesBeforeNeverStartsAndSaysWhich() async throws {
        let ends: [(String, (PreviewMessage) async throws -> Void)] = [
            ("it was stopped", { _ = try await host.stopPreview(preview: $0.preview, token: nextToken()) }),
            ("a newer play replaced it", { _ = try await played($0) }),
            ("the app left the screen", { _ in await MainActor.run { previews.leftScreen() } }),
            ("the preview has ended", { try await host.endPreview(preview: $0.preview) }),
            ("the engine has ended", { _ in try await host.shutDown(handle: handle) }),
        ]
        for (why, end) in ends {
            let preview = try await created()
            let starting = try await played(preview)
            try await end(preview)
            let ended = await failure { _ = try await starting.value }
            #expect(
                ended?.code == "preview-play-ended"
                    && ended?.message == "the play ended before its first frame was drawn: \(why)")
            #expect(try await (try? host.shownPreview(preview: preview.preview))?.shown == nil)
            await MainActor.run { previews.backOnScreen() }
        }
    }

    /// Asks for the end of the play of `token`, which goes on, as Dart does once its start is answered, and answers the
    /// call once it waits for that end: see `WaitingCall`.
    @available(iOS 18, *)
    private func waitingEnd(_ preview: PreviewMessage, _ token: Int64) async throws -> WaitingCall<Void> {
        try await waiting("the call waits for the play's end") {
            try await host.awaitPlayEnd(preview: preview.preview, token: token)
        }
    }

    @available(iOS 18, *)
    @Test func aPlaysEndIsAnsweredOnceItIsOverWhateverEndedItAndAtOnceToWhoAsksForItLater() async throws {
        let ends: [(String, (PreviewMessage, Int64) async throws -> Void)] = [
            ("a stop", { preview, _ in _ = try await host.stopPreview(preview: preview.preview, token: nextToken()) }),
            (
                "its own stop",
                { preview, _ in _ = try await host.stopPlay(preview: preview.preview, token: tokens.value) }
            ),
            ("a newer play", { preview, _ in _ = try await played(preview) }),
            ("a trip off the screen", { _, _ in await MainActor.run { previews.leftScreen() } }),
            ("the engine's end", { _, engine in try await host.shutDown(handle: engine) }),
            ("its preview's end", { preview, _ in try await host.endPreview(preview: preview.preview) }),
        ]
        for (why, end) in ends {
            let engine = try await Self.started(WatchedEngine(), on: host)
            let preview = try await created(of: engine)
            let token = nextToken()
            let started = try await played(preview, token: token)
            try await vsync(Self.t0)
            _ = try await started.value
            let ended = try await waitingEnd(preview, token)
            // The play goes on, and its end with it: the frame after the one it was asked at is drawn.
            try await vsync(Self.t0 + 33_334)
            #expect(!ended.answered, "\(why)")
            try await end(preview, engine)
            try await ended.task.value
            if why != "its preview's end" { try await host.awaitPlayEnd(preview: preview.preview, token: token) }
            await MainActor.run { previews.backOnScreen() }
        }
    }

    @available(iOS 18, *)
    @Test func aPlaysEndIsAnsweredToEveryoneWhoAsksForItHoweverTheAskingAndTheEndMeet() async throws {
        let ends: [(String, (PreviewMessage) async throws -> Void)] = [
            ("a stop", { _ = try await host.stopPreview(preview: $0.preview, token: nextToken()) }),
            ("its own stop", { _ = try await host.stopPlay(preview: $0.preview, token: tokens.value) }),
            ("a newer play", { _ = try await played($0) }),
            ("a refused frame", { _ in _ = pacers.vsync(Self.t0 + 66_668) }),
            ("a trip off the screen", { _ in await MainActor.run { previews.leftScreen() } }),
            ("its preview's end", { try await host.endPreview(preview: $0.preview) }),
        ]
        for cycle in 0..<100 {
            let (why, end) = ends[cycle % ends.count]
            let preview = try await created(of: try await Self.started(WatchedEngine(), on: host))
            let token = nextToken()
            let small = source(64, 64, fail: "notFound", failAfter: 2)
            let started = try await played(preview, token: token, source: small)
            try await vsync(Self.t0)
            _ = try await started.value
            // No play has this number, so none of it is under way.
            try await host.awaitPlayEnd(preview: preview.preview, token: 1_000_000_000)
            let (host, ending) = (host, Shared(false))
            let ask = { @Sendable () async -> PigeonError? in
                defer { #expect(ending.value, "\(why): answered while the play went on") }
                do { try await host.awaitPlayEnd(preview: preview.preview, token: token) } catch {
                    return error as? PigeonError
                }
                return nil
            }
            // Each waits for the end before anything can end the play or its preview.
            let before = [try await waiting("the first asks", ask), try await waiting("the second asks", ask)]
            // The play goes on for a frame, in which an answer that waits for nothing comes.
            try await vsync(Self.t0 + 33_334)
            ending.value = true
            let meanwhile = [Task { await ask() }, Task { await ask() }]
            try await end(preview)
            for asked in before { #expect(try await asked.task.value == nil, "\(why)") }
            for asked in meanwhile {
                // One that asks once its preview is gone is told that, which says as much.
                let refused = await asked.value
                #expect(
                    refused == nil || why == "its preview's end" && refused?.code == "unknown-preview",
                    "\(why): \(String(describing: refused))")
            }
            if why != "its preview's end" { try await host.endPreview(preview: preview.preview) }
            await MainActor.run { previews.backOnScreen() }
        }
    }

    @available(iOS 18, *)
    @Test func aRefusalOfAnotherRequestLeavesThePlayUnderWayWhetherItLosesThePreviewOrNot() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        _ = try await show(made, 1)
        let token = nextToken()
        let started = try await played(made, token: token)
        try await vsync(Self.t0)
        _ = try await started.value
        let ended = try await waitingEnd(made, token)
        // A show the GPU refuses loses the preview, and the play's next frame finds it again.
        standIn.answers.value = [.failure(.Gpu(detail: "the device is gone"))]
        #expect(await failure { _ = try await show(made, 2) }?.code == "gpu")
        #expect(await states().last == .lost)
        try await vsync(Self.t0 + 33_334)
        #expect(await states().last == .ready)
        // Nor does the play end where the picture drawn again at a new size is refused.
        standIn.answers.value = [.failure(.NotFound(detail: "no comp"))]
        _ = try await host.sizePreview(preview: made.preview, size: PreviewSizeMessage(width: 960, height: 540))
        try await eventually("the refusal is told") { self.told.value.compactMap(\.status).last?.failure != nil }
        try await vsync(Self.t0 + 66_668)
        #expect(await events().compactMap(\.status).last?.failure == nil)
        #expect(pacers.started.value.last?.stopped.value == false && !ended.answered)
        _ = try await host.stopPreview(preview: made.preview, token: nextToken())
        try await ended.task.value
    }

    @available(iOS 18, *)
    @Test func aPlayThatStandsAtItsEndHasNotEndedUntilItIsStoppedAndAnOlderPlayHas() async throws {
        let preview = try await created()
        let older = nextToken()
        let first = try await played(preview, token: older)
        try await vsync(Self.t0)
        _ = try await first.value
        let token = nextToken()
        let started = try await played(preview, play(until: 0), token: token)
        try await vsync(Self.t0)
        _ = try await started.value
        #expect(try await !vsync(Self.t0 + 33_334, drawsFrame: false))
        let ended = try await waitingEnd(preview, token)
        try await host.awaitPlayEnd(preview: preview.preview, token: older)
        #expect(try await host.stopPreview(preview: preview.preview, token: token).shown != nil)
        #expect(!ended.answered, "a stop older than the play ends nothing of it")
        _ = try await host.stopPreview(preview: preview.preview, token: nextToken())
        try await ended.task.value
    }

    @Test func aPlaysEndIsAnsweredAfterTheStatusItEndedWithHasBeenToldHoweverLateItIsAskedFor() async throws {
        let ends: [(PreviewStateMessage, (PreviewMessage, Int64) async throws -> Void)] = [
            (.ready, { _, _ in _ = pacers.vsync(Self.t0 + 33_334) }),
            // A newer play has begun since.
            (
                .ready,
                { preview, _ in
                    let pacer = try #require(pacers.started.value.last)
                    _ = pacers.vsync(Self.t0 + 33_334)
                    try await eventually("the refusal ends the play") { pacer.stopped.value }
                    _ = try await played(preview)
                }
            ),
            (.lost, { _, _ in previews.leftScreen() }),
            (.unavailable, { _, engine in try await host.shutDown(handle: engine) }),
        ]
        for (state, end) in ends {
            let engine = try await Self.started(WatchedEngine(), on: host)
            let preview = try await created(of: engine)
            let token = nextToken()
            let started = try await played(preview, token: token, source: source(fail: "notFound", failAfter: 1))
            try await vsync(Self.t0)
            _ = try await started.value
            await main.settle()
            let free = try await holdMain()
            let pacer = try #require(pacers.started.value.last)
            let ended: Task<Void, any Error>
            do {
                try await end(preview, engine)
                try await eventually("the play ends") { pacer.stopped.value }
                // Asked for only now, as Dart asks once it has read the start's answer: the status is on its way still.
                let host = host
                ended = answeredHeard(heard) {
                    try await host.awaitPlayEnd(preview: preview.preview, token: token)
                }
                try await answerWaitsForMain()
            } catch {
                free.signal()
                throw error
            }
            try await releaseAndWeigh(free, ended)
            weighing.value = false
            let told = await events().filter { $0.preview == preview.preview }.compactMap(\.status).last
            #expect(told?.state == state && (told?.failure != nil) == (state == .ready))
            // A trip off the screen loses every preview held, and each would tell of it in the send that is weighed.
            try await host.endPreview(preview: preview.preview)
            previews.backOnScreen()
        }
    }

    @Test func aPlayStoppedWhileItsFirstFrameIsBeingDrawnStartsAtThatFrameWhichTheStopAnswers() async throws {
        let host = host
        let stops: [@Sendable (Int64) async throws -> PreviewAnswerMessage] = [
            { try await host.stopPreview(preview: $0, token: 2) }, { try await host.stopPlay(preview: $0, token: 1) },
        ]
        for stop in stops {
            let preview = try await created()
            let starting = try await played(preview, token: 1)
            let pacer = try #require(pacers.started.value.last)
            let rendering = Gate()
            engine.gate.value = rendering
            pacers.vsync(Self.t0)
            await rendering.arrival()
            let stopping = Task { try await stop(preview.preview) }
            try await eventually("the stop ends the play") { pacer.stopped.value }
            engine.gate.value = nil
            rendering.open()
            // The frame lands, so the preview holds the play: its answer says it started, where a refusal would say
            // not.
            #expect(try await starting.value.startMicros == Self.t0)
            let answer = try await stopping.value
            #expect(answer.shown?.token == 1 && answer.released == [])
            // It was over before it started, and its end is answered all the same.
            try await host.awaitPlayEnd(preview: preview.preview, token: 1)
        }
    }

    @Test func aStopOfAPlayAlreadyOverAnswersTheFrameOfItThatIsStillBeingDrawnOnceThatIsTold() async throws {
        let host = host
        let stops: [(String, @Sendable (Int64) async throws -> PreviewAnswerMessage)] = [
            ("a stop of whatever plays", { try await host.stopPreview(preview: $0, token: 4) }),
            ("the play's own stop", { try await host.stopPlay(preview: $0, token: 1) }),
        ]
        let ends: [(String, (PreviewMessage) async throws -> Void)] = [
            ("a stop", { made in Task { try await host.stopPreview(preview: made.preview, token: 2) } }),
            ("a newer play", { _ = try await played($0, token: 3) }),
        ]
        for (what, stop) in stops {
            for (why, end) in ends {
                let preview = try await created()
                _ = try await played(preview, token: 1)
                try await vsync(Self.t0)
                let pacer = try #require(pacers.started.value.last)
                let rendering = Gate()
                engine.gate.value = rendering
                pacers.vsync(Self.t0 + 100_000)
                await rendering.arrival()
                try await end(preview)
                try await eventually("\(why) ends the play") { pacer.stopped.value }
                // A second after the last statistics the next go at once, and they are all this frame tells.
                clock.value += 1_000_000
                let free = try await holdMain()
                defer { free.signal() }
                let again = answeredHeard(heard) { try await stop(preview.preview).shown }
                try await answerWaitsForMain()
                engine.gate.value = nil
                rendering.open()
                try await shownTold(0.1)
                try await answerWaitsForMain()
                #expect(try await releaseAndWeigh(free, again)?.seconds == 0.1, "\(what), after \(why)")
                weighing.value = false
            }
        }
    }

    @available(iOS 18, *)
    @Test func aStopAnswersWhenTheAppLeavesFromUnderTheFrameItWaitsFor() async throws {
        let preview = try await created()
        _ = try await played(preview, play(reportShown: false))
        try await vsync(Self.t0)
        let rendering = Gate()
        engine.gate.value = rendering
        pacers.vsync(Self.t0 + 100_000)
        await rendering.arrival()
        let stopping = try await waitingStop(preview)
        await MainActor.run { previews.leftScreen() }
        engine.gate.value = nil
        rendering.open()
        // With the app away for good the stop still answers, with the last frame that was drawn.
        try await eventually("the stop answers") { stopping.answered }
        #expect(try await stopping.task.value?.seconds == 0)
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the last frame is drawn again") { self.drawnCount() == 2 }
    }

    @Test func aFrameOfAPlayIsLateWhenItIsPutMoreThanAPlayFrameOrADisplayFrameAfterItsVsync() async throws {
        let preview = try await created()
        _ = try await played(preview, play(fps: 30))
        // The display ticks every 16.667 ms here, and a frame of the play lasts two ticks.
        clock.value = Self.t0 + 1_000
        try await vsync(Self.t0)
        try await vsync(Self.t0 + 16_667, drawsFrame: false)
        // 33.4 ms after its vsync at thirty frames a second: late. 33.3 ms: not.
        clock.value = Self.t0 + 33_334 + 33_400
        try await vsync(Self.t0 + 33_334)
        try await vsync(Self.t0 + 50_001, drawsFrame: false)
        clock.value = Self.t0 + 66_668 + 33_300
        try await vsync(Self.t0 + 66_668)
        _ = try await host.stopPreview(preview: preview.preview, token: nextToken())
        // At two hundred frames a second a play frame is 5 ms, and the display's own period is the longer.
        let t1 = Self.t0 + 4_000_000
        _ = try await played(preview, play(fps: 200))
        clock.value = t1 + 1_000
        try await vsync(t1)
        clock.value = t1 + 16_667 + 16_000
        try await vsync(t1 + 16_667)
        clock.value = t1 + 33_334 + 17_000
        try await vsync(t1 + 33_334)
        // A request that is no play's is never late, however long it took.
        _ = try await host.stopPreview(preview: preview.preview, token: nextToken())
        clock.value = t1 + 9_000_000
        _ = try await show(preview, 1)
        await main.advance(1000)
        let stats = await events().compactMap(\.stats).last
        #expect(stats?.drawn == 7 && stats?.late == 2)
    }

    @Test func aPlayEndsWhenTheAppLeavesAndANewerPlayOrAStopKeepsALateOneFromStarting() async throws {
        let preview = try await created()
        _ = try await played(preview, token: 5)
        try await vsync(Self.t0)
        _ = try await played(preview, play(from: 2), token: 6)
        #expect(pacers.started.value[0].stopped.value)
        let late = await failure {
            _ = try await host.playPreview(preview: preview.preview, token: 4, source: source(), play: play())
        }
        #expect(
            late?.code == "preview-play-ended" && late?.message == "the play was stopped or replaced before it started")
        try await vsync(Self.t0)
        await MainActor.run { previews.leftScreen() }
        #expect(pacers.started.value[1].stopped.value)
        #expect(try await !vsync(Self.t0 + 200_000, drawsFrame: false))
        await MainActor.run { previews.backOnScreen() }
        // The last frame is drawn again, and the play does not start again by itself.
        try await eventually("the last frame is drawn again") { self.drawnCount() == 3 }
        #expect(pacers.started.value.count == 2)
        _ = try await host.stopPreview(preview: preview.preview, token: 9)
        let afterStop = await failure {
            _ = try await host.playPreview(preview: preview.preview, token: 8, source: source(), play: play())
        }
        #expect(afterStop?.code == "preview-play-ended")
        // A play whose first frame the engine refuses fails as the engine's kind, and its pacer ends.
        tokens.value = 20
        let refused = try await played(preview, source: source(fail: "notFound"))
        pacers.vsync(Self.t0)
        let error = await failure { _ = try await refused.value }
        #expect(error?.code == "notFound" && pacers.started.value[2].stopped.value)
    }

    @Test func aPlayWhoseEngineRefusesItsFifthFrameEndsAndTheStatusCarriesTheRefusalUntilAFrameDraws() async throws {
        let preview = try await created()
        let started = try await played(preview, source: source(fail: "gpu", failAfter: 4))
        for frame in 0..<4 { #expect(try await vsync(Self.t0 + Int64(frame) * 33_334)) }
        _ = try await started.value
        #expect(await states() == [.ready])
        #expect(await events().compactMap(\.status).first?.failure == nil)
        // The fifth frame is the first the engine refuses: the play is over, and Dart is told why through the status.
        pacers.vsync(Self.t0 + 4 * 33_334)
        for _ in 0..<2000 where await events().compactMap(\.status).count < 2 {
            try await Task.sleep(for: .milliseconds(2))
        }
        #expect(pacers.started.value[0].stopped.value)
        let told = await events().compactMap(\.status).last
        #expect(told?.state == .ready && told?.failure?.kind == "gpu" && told?.failure?.detail == "the detail")
        #expect(drawnCount() == 4)
        // A preview that can still draw clears it with the next frame.
        _ = try await show(preview, 9)
        #expect(await states() == [.ready, .ready, .ready])
        #expect(await events().compactMap(\.status).last?.failure == nil)
    }

    @Test func theRefusalInAPreviewsStatusIsHeldToTheFailureLimitWithItsKind() async throws {
        let preview = try await created()
        let long = String(repeating: "x", count: maxFailureTextBytes * 2)
        let refusing = FlutterStandardTypedData(
            bytes: Data(#"{"width":1080,"height":1920,"fail":{"kind":"gpu","detail":"\#(long)"},"failAfter":1}"#.utf8))
        let started = try await played(preview, source: refusing)
        #expect(try await vsync(Self.t0))
        _ = try await started.value
        pacers.vsync(Self.t0 + 33_334)
        for _ in 0..<2000 where await events().compactMap(\.status).count < 2 {
            try await Task.sleep(for: .milliseconds(2))
        }
        let failure = await events().compactMap(\.status).last?.failure
        #expect(failure?.kind == "gpu")
        #expect(failure?.message.utf8.count == maxFailureTextBytes)
        #expect(failure?.detail?.utf8.count == maxFailureTextBytes)
    }

    @Test func theRefusalThatEndedAPlayIsToldEvenWhenANewerFrameIsDrawnBeforeTheMainThreadSendsIt() async throws {
        let preview = try await created()
        let started = try await played(preview, source: source(fail: "gpu", failAfter: 1))
        #expect(try await vsync(Self.t0))
        _ = try await started.value
        #expect(await states() == [.ready])
        // The main thread is busy while the play's second frame is refused and a show asked meanwhile is drawn.
        let free = DispatchSemaphore(value: 0)
        // A throw from here on leaves the main queue parked no more than this scope does: a queued callback
        // waiting on a signal the test never gets would hold every test that runs after this one.
        defer { free.signal() }
        let busy = Shared(false)
        DispatchQueue.main.async {
            busy.value = true
            free.wait()
        }
        try await eventually("the main thread is busy") { busy.value }
        let drawn = try await taken()
        pacers.vsync(Self.t0 + 33_334)
        try await eventually("the play ends") { pacers.started.value[0].stopped.value }
        let redrawn = showing(preview, 9)
        // The redrawn frame is drawn, and told, while the main thread still holds; its answer waits on the send.
        try await moreFrames(than: drawn)
        free.signal()
        let told = await events().compactMap(\.status)
        #expect(told.map { $0.failure?.kind } == [nil, "gpu", nil])
        #expect(told.map(\.state) == [.ready, .ready, .ready])
        // The answer waits for the send like everything else: it comes with what the frame had to tell.
        #expect(try await redrawn.value?.seconds == 9)
    }

    @available(iOS 18, *)
    @Test func aPlaysOwnStopEndsThatPlayAndNoOtherHoweverLateItComes() async throws {
        let preview = try await created()
        for token in Int64(1)...2 {
            let started = try await played(preview, token: token)
            try await vsync(Self.t0)
            _ = try await started.value
        }
        let ended = try await waitingEnd(preview, 2)
        // The older play is over, and the newer one plays on.
        #expect(try await host.stopPlay(preview: preview.preview, token: 1).shown?.token == 2)
        #expect(try await vsync(Self.t0 + 33_334))
        #expect(!ended.answered)
        for _ in 0..<2 { #expect(try await host.stopPlay(preview: preview.preview, token: 2).shown?.token == 2) }
        try await ended.task.value
        #expect(pacers.started.value.last?.stopped.value == true)
    }

    @available(iOS 18, *)
    @Test func aPlayWhoseOwnStopCameFirstEndsThePlayBeforeItAsItWouldHaveAndDoesNotStart() async throws {
        let preview = try await created()
        #expect(try await host.stopPlay(preview: preview.preview, token: 2).shown == nil)
        // The stop is of the play on its way alone: the one before that starts, and plays until it comes, though the
        // stop is asked again meanwhile.
        let older = try await played(preview, token: 1)
        try #require(pacers.started.value.count == 1)
        try await vsync(Self.t0)
        _ = try await older.value
        let ended = try await waitingEnd(preview, 1)
        #expect(try await host.stopPlay(preview: preview.preview, token: 2).shown?.token == 1)
        #expect(try await vsync(Self.t0 + 33_334))
        #expect(!ended.answered)
        let starting = try await played(preview, token: 2)
        // Required before an answer is waited for, which a play left under way would hold to the suite's limit.
        try #require(pacers.started.value.map(\.stopped.value) == [true])
        let stopped = await failure { _ = try await starting.value }
        #expect(
            stopped?.code == "preview-play-ended"
                && stopped?.message == "the play was stopped or replaced before it started")
        try await ended.task.value
        let newer = try await played(preview, token: 3)
        try await vsync(Self.t0)
        _ = try await newer.value
        // One that comes after a play asked after it takes no place, so it ends nothing and the newer plays on.
        _ = try await host.stopPlay(preview: preview.preview, token: 4)
        let newest = try await played(preview, token: 5)
        try await vsync(Self.t0)
        _ = try await newest.value
        let overtaken = try await played(preview, token: 4)
        #expect(await failure { _ = try await overtaken.value }?.code == "preview-play-ended")
        try #require(pacers.started.value.last?.stopped.value == false)
        #expect(try await vsync(Self.t0 + 33_334))
    }

    @Test func aStopThatReachesThePreviewAfterAPlayAskedAfterItLeavesThatPlayPlaying() async throws {
        let preview = try await created()
        _ = try await played(preview, token: 5)
        try await vsync(Self.t0)
        // Asked before the play, and answered by a task that reached the preview after the play's.
        _ = try await host.stopPreview(preview: preview.preview, token: 4)
        #expect(!pacers.started.value[0].stopped.value)
        #expect(try await vsync(Self.t0 + 100_000))
        #expect(drawnCount() == 2)
    }

    @Test func aFrameTheEngineRefusesToAShowLeavesTheStatusAsItWasAndSoDoesAPlayWhoseFirstFrameItRefuses() async throws
    {
        let preview = try await created()
        _ = try await show(preview, 1)
        _ = await failure { _ = try await show(preview, 2, source: source(fail: "gpu")) }
        let refused = try await played(preview, source: source(fail: "gpu"))
        pacers.vsync(Self.t0)
        _ = await failure { _ = try await refused.value }
        #expect(await states() == [.ready])
    }

    // MARK: what Dart is told

    @Test func theStatisticsAreToldAtOnceThenAtMostOnceASecondAndOnceMoreWhenDrawingHasStopped() async throws {
        let preview = try await created()
        _ = try await show(preview, 1)
        #expect(await events().compactMap { $0.stats?.drawn } == [1])
        clock.value += 300_000
        _ = try await show(preview, 2)
        _ = try await show(preview, 3)
        #expect(await events().compactMap { $0.stats?.drawn } == [1])
        // What is left of the second since the last time, and one timer however many frames come in it.
        #expect(main.delays.value == [700])
        clock.value += 700_000
        await main.advance(700)
        #expect(await events().compactMap { $0.stats?.drawn } == [1, 3])
        clock.value += 2_000_000
        _ = try await show(preview, 4)
        #expect(await events().compactMap { $0.stats?.drawn } == [1, 3, 4])
    }

    @Test func theRenderTimeToldIsTheMedianOfTheLastSecondsFrames() async throws {
        let preview = try await created()
        // A frame takes what the clock is moved by while the engine renders it.
        func frame(at: Int64, millis: Int64) async throws {
            clock.value = 1_000_000 + at
            let rendering = Gate()
            engine.gate.value = rendering
            let asked = showing(preview, 0)
            await rendering.arrival()
            clock.value += millis * 1000
            engine.gate.value = nil
            rendering.open()
            _ = try await asked.value
        }
        try await frame(at: 0, millis: 10)
        try await frame(at: 100_000, millis: 30)
        try await frame(at: 200_000, millis: 20)
        clock.value = 1_900_000
        await main.advance(1000)
        // A second and a half in, the last frame is the only one of its second.
        try await frame(at: 1_500_000, millis: 7)
        await main.advance(1000)
        #expect(await events().compactMap { $0.stats?.renderMillis } == [10, 20, 7])
    }

    @Test func whatAPreviewTellsIsSentOnTheMainThreadTheNewestOfEachKindInOneSend() async throws {
        let first = try await created()
        let second = try await created()
        // The main thread is busy: everything the previews tell meanwhile waits for one send.
        let free = DispatchSemaphore(value: 0)
        // A throw from here on leaves the main queue parked no more than this scope does: a queued callback
        // waiting on a signal the test never gets would hold every test that runs after this one.
        defer { free.signal() }
        let busy = Shared(false)
        DispatchQueue.main.async {
            busy.value = true
            free.wait()
        }
        try await eventually("the main thread is busy") { busy.value }
        // Each call waits on the send the way every answer does now, so they are asked in the order their
        // frames are drawn and weighed once the held main thread is given back.
        let firstShow = showing(first, 1)
        try await moreFrames(than: 0, on: first.preview)
        let secondShow = showing(first, 2)
        try await moreFrames(than: 1, on: first.preview)
        let otherShow = showing(second, 5)
        try await moreFrames(than: 0, on: second.preview)
        let lastShow = showing(first, 3)
        try await moreFrames(than: 2, on: first.preview)
        free.signal()
        let events = await events()
        #expect(events.map(\.preview) == [first.preview, second.preview])
        #expect(events.map { $0.shown?.seconds } == [3, 5])
        #expect(events.map { $0.status?.state } == [.ready, .ready])
        #expect(sendsOffMain.value == 0)
        // The answers come with the one send, in the order they were asked.
        var answered: [Double] = []
        for ask in [firstShow, secondShow, otherShow, lastShow] { answered.append(try await ask.value!.seconds) }
        #expect(answered == [1, 2, 5, 3])
        // What is told while nobody listens is dropped.
        sender.onCancel(withArguments: nil)
        _ = try await show(first, 4)
        #expect(await self.events().count == 2)
    }

    @Test func aPreviewLostAndMadeReadyAgainBeforeOneSendIsToldLostAndReadyInThatOrder() async throws {
        // A `lost` waits for its send the way a failure does: Dart is to hear that the preview left the screen
        // even when it is ready again before the main thread has sent a word of it. Once during a play, once at rest.
        for atRest in [false, true] {
            let preview = try await created()
            if atRest {
                _ = try await show(preview, 2)
            } else {
                let started = try await played(preview)
                _ = try await vsync(Self.t0)
                _ = try await started.value
            }
            let seen = await states().count
            // The main thread is busy from the moment the app leaves the screen to the one the picture is drawn
            // again: everything the preview tells meanwhile waits for one send.
            let free = DispatchSemaphore(value: 0)
            // A throw from here on leaves the main queue parked no more than this round of the loop does: a
            // queued callback waiting on a signal the test never gets would hold every test that runs after.
            defer { free.signal() }
            let gone = Shared(false)
            DispatchQueue.main.async {
                previews.leftScreen()
                gone.value = true
                free.wait()
            }
            try await eventually("the screen was left with the main thread busy after") { gone.value }
            if !atRest {
                #expect(pacers.started.value.last?.stopped.value == true)  // the play is over with the screen
            }
            // The app asks for a frame while the screen is gone, and comes back: the draw waits for it, lands on
            // the return, and the preview is ready again — all of it unheard, because nothing can send.
            let redrawn = showing(preview, 5)
            previews.backOnScreen()
            // The redrawn frame's own report is what proves its news told: a drawn frame writes what it has to
            // say and its report under one lock, so the report standing there says every post went by.
            try await shownTold(5)
            free.signal()
            // The answer waits for the send like everything else: it comes with what the preview had told.
            _ = try await redrawn.value
            let heard = await states()
            #expect(heard[seen...].elementsEqual([.lost, .ready]))
            #expect((await events()).last?.shown?.seconds == 5.0)
            // A host takes every preview of it off the screen at once: end this one before the next is made.
            try await host.endPreview(preview: preview.preview)
        }
    }

    // What a drawn frame tells waits on the main thread to send, and the call it answers is completed where the
    // frame is drawn — on a task of the pool, ahead of that send. The answer of such a call waits on the send
    // too: Dart is never to hear that a show returned before it heard the frame say it was on the screen.

    @Test func aShowsAnswerReachesDartsSideAfterTheReadyItsFrameToldTheMainThreadHeldBackUntilItIsGiven()
        async throws
    {
        let preview = try await created()
        let free = try await holdMain()
        defer { free.signal() }
        let answering = answeredHeard(heard) { try await self.show(preview, 1) }
        // The first frame is drawn, and has told its news, while the main thread still holds: the answer waits.
        try await moreFrames(than: 0)
        try await answerWaitsForMain()
        let shown = try await releaseAndWeigh(free, answering)
        #expect(shown?.seconds == 1)
        let told = await events()
        #expect(told.last?.status?.state == .ready)
        #expect(told.last?.shown != nil)
    }

    @Test func aPlaysAnswerReachesDartsSideAfterTheReadyItsFirstFrameToldTheMainThreadHeldBackUntilItIsGiven()
        async throws
    {
        let preview = try await created()
        let free = try await holdMain()
        defer { free.signal() }
        let (token, how, bytes) = (nextToken(), play(), source())
        let answering = answeredHeard(heard) {
            try await self.host.playPreview(preview: preview.preview, token: token, source: bytes, play: how)
        }
        try await eventually("the play's pacer starts") { self.pacers.started.value.count == 1 }
        pacers.vsync(Self.t0)
        // The first frame is drawn, and has told its news, while the main thread still holds: the answer waits.
        try await moreFrames(than: 0)
        try await answerWaitsForMain()
        #expect(try await releaseAndWeigh(free, answering).startMicros == Self.t0)
        #expect((await events()).last?.status?.state == .ready)
    }

    @Test func aStopsAnswerReachesDartsSideAfterTheFrameItStoppedToldTheMainThreadHeldBackUntilItIsGiven()
        async throws
    {
        let preview = try await created()
        let started = try await played(preview)
        _ = try await vsync(Self.t0)
        _ = try await started.value
        _ = try await vsync(Self.t0 + 33_334)
        let free = try await holdMain()
        defer { free.signal() }
        let drawn = try await taken()
        pacers.vsync(Self.t0 + 66_668)
        // A further frame is drawn, and has told its news, while the main thread holds: the stop's answer waits.
        try await moreFrames(than: drawn)
        let stopping = answeredHeard(heard) {
            try await self.host.stopPreview(preview: preview.preview, token: self.nextToken()).shown
        }
        // The test weighs the order itself, not the scheduler's: the stop has entered the preview — the play is
        // ended there and its pacer stood still — before the main thread is let go, and its answer is not heard
        // while the send that frame rode on is held back.
        try await eventually("the stop entered the preview before the main thread was let go") {
            self.pacers.started.value.last?.stopped.value == true
        }
        try await answerWaitsForMain()
        #expect(try await releaseAndWeigh(free, stopping)?.drawn == drawn + 1)
    }

    @Test func anUnknownPreviewIsRefusedWhileTheMainThreadIsHeldWaitingOnNoSend() async throws {
        let preview = try await created()
        let started = try await played(preview)
        _ = try await vsync(Self.t0)
        _ = try await started.value
        let free = try await holdMain()
        defer { free.signal() }
        let drawn = try await taken()
        pacers.vsync(Self.t0 + 33_334)
        // A further frame is drawn, and has told its news, while the main thread holds: anything waiting on
        // a send now would wait forever.
        try await moreFrames(than: drawn)
        // The unknown preview ran no call of its own and has no news to stand before: its refusal comes while
        // the main thread still holds, waiting on nothing another preview has on its way.
        let refused = Shared(false)
        let code = Shared<String?>(nil)
        let refusing = Task {
            let error = await failure {
                _ = try await self.host.showPreview(
                    preview: 999, token: self.nextToken(), source: self.source(), seconds: 1)
            }
            code.value = error?.code
            refused.value = true
        }
        #expect(try await answeredWithin(refused), "the unknown preview was refused while the main thread held")
        #expect(code.value == "unknown-preview")
        // A failed check above carries on to this wait: let the main thread go before waiting for the task, or a
        // refusal that waited on the held send would keep the main thread parked in the very case the test has to
        // report, and every later test would share it parked.
        free.signal()
        _ = await refusing.value
    }

    @Test func aReplyThatTellsNoEventAnswersWhileAnotherPreviewsSendIsHeldBack() async throws {
        let heldBack = try await created()
        let other = try await created()
        let playedToken = nextToken()
        let started = try await played(other, token: playedToken)
        _ = try await vsync(Self.t0)
        _ = try await started.value
        let free = try await holdMain()
        defer { free.signal() }
        // heldBack's newest news: it rides a send main cannot run, and that call's own answer comes only once
        // main is let go, so it runs in a task of its own.
        let heldReply = showing(heldBack, 2)
        try await moreFrames(than: 0, on: heldBack.preview)
        // `other` tells nothing now: a play refused on a stale token and a stop no play answers to both post no
        // report of their own, so each should answer while main still holds, waiting on nothing another preview
        // has on its way. Both waits are bounded, and main is let go before the task is awaited: a reply that
        // waited wrongly on the held send fails this test by name without leaving main parked for later tests.
        let answers = Shared<[String]>([])
        let replied = Shared(false)
        let replying = Task {
            let stale = await failure {
                _ = try await self.host.playPreview(
                    preview: other.preview, token: playedToken - 1, source: self.source(), play: self.play())
            }
            answers.change { $0.append(stale?.code ?? "no refusal") }
            let stopped = try? await self.host.stopPreview(preview: other.preview, token: playedToken)
            answers.change { $0.append((stopped?.shown).map { "\($0.drawn)" } ?? "no answer") }
            replied.value = true
        }
        #expect(try await answeredWithin(replied), "the replies that told no event answered while the main thread held")
        #expect(answers.value == ["preview-play-ended", "1"])
        free.signal()
        _ = await replying.value
        #expect(try await heldReply.value?.seconds == 2)
    }

    @Test func aStopThatMatchesNoPlayAnswersWhileItsOwnPreviewsSendIsHeldBack() async throws {
        let preview = try await created()
        let playedToken = nextToken()
        let started = try await played(preview, token: playedToken)
        _ = try await vsync(Self.t0)
        _ = try await started.value
        let free = try await holdMain()
        defer { free.signal() }
        // The play's newest news: a further frame is drawn and has told it while main holds back, and the
        // call that started the play was answered with long ago.
        let drawn = try await taken()
        pacers.vsync(Self.t0 + 33_334)
        try await moreFrames(than: drawn)
        // The stop matches no play: its token does not outrank the play's, so it posts nothing. It should
        // answer, with the frame last drawn, while the hold stands, waiting on nothing the play left on its
        // way. The wait is bounded: a stop that waited wrongly on the held send fails this test by name
        // without leaving main parked for later tests.
        let replied = Shared(false)
        let answers = Shared<[String]>([])
        let stopping = Task {
            let stopped = try? await self.host.stopPreview(preview: preview.preview, token: playedToken)
            answers.change { $0.append((stopped?.shown).map { "\($0.drawn)" } ?? "no answer") }
            replied.value = true
        }
        #expect(
            try await answeredWithin(replied),
            "the stop that matched no play answered while its own preview's send was held back")
        #expect(answers.value == ["\(drawn + 1)"])
        free.signal()
        _ = await stopping.value
    }

    @Test func aShowTheEngineRefusesIsRefusedAfterTheSizeInUseItsDrawToldTheMainThreadHeldBackUntilItIsGiven()
        async throws
    {
        let preview = try await created()
        let free = try await holdMain()
        defer { free.signal() }
        // Content of 270 by 480 sets the size in use to its own pixels before the engine is asked for the frame, and
        // the engine then refuses the frame: the new size is all the call told.
        let (token, refused) = (nextToken(), source(270, 480, fail: "gpu"))
        let refusing = answeredHeard(heard) {
            await self.failure {
                _ = try await self.host.showPreview(preview: preview.preview, token: token, source: refused, seconds: 1)
            }
        }
        try await eventually("the refused frame is asked for") { self.engine.requests.value > 0 }
        // A show asked while the refused one is being drawn is drawn only once that one has settled, and one asked
        // later after it: its frame standing says the refusal has been decided.
        let after = showing(preview, 2, source: source(270, 480))
        try await moreFrames(than: 0)
        try await answerWaitsForMain()
        #expect(try await releaseAndWeigh(free, refusing)?.code == "gpu")
        #expect(told.value.count == 1 && told.value.first?.size == PreviewSizeMessage(width: 270, height: 480))
        #expect(try await after.value?.seconds == 2)
    }

    @Test func aPlaysStartWhoseFirstFrameTellsOnlyItsStatisticsReachesDartsSideAfterThemTheMainThreadHeldBack()
        async throws
    {
        let preview = try await created()
        _ = try await show(preview, 1)
        _ = await events()
        // A second after the last statistics the next go at once. The status is ready already and the play reports
        // no frame, so the statistics are all its first frame tells.
        clock.value += 1_000_000
        let free = try await holdMain()
        defer { free.signal() }
        let (token, how, bytes) = (nextToken(), play(reportShown: false), source())
        let answering = answeredHeard(heard) {
            try await self.host.playPreview(preview: preview.preview, token: token, source: bytes, play: how)
        }
        try await eventually("the play's pacer starts") { self.pacers.started.value.count == 1 }
        pacers.vsync(Self.t0)
        try await moreFrames(than: 1)
        try await answerWaitsForMain()
        #expect(try await releaseAndWeigh(free, answering).startMicros == Self.t0)
        let event = told.value.last
        #expect(event?.stats?.drawn == 2 && event?.status == nil && event?.shown == nil)
    }

    @Test func aPlaysStartWhoseFirstFrameTellsNothingReachesDartsSideAfterAllThatWasToldAsItWasTaken() async throws {
        let preview = try await created()
        _ = try await show(preview, 1)
        _ = await events()
        let free = try await holdMain()
        defer { free.signal() }
        // The news of this show is on its way still as the play is taken. Dart takes a play's start for the end of the
        // play before it, whose refusal can be on its way as this is.
        let shown = showing(preview, 2)
        try await moreFrames(than: 1)
        // The status is ready already, the play reports no frame, and the next statistics are not due.
        let (token, how, bytes) = (nextToken(), play(reportShown: false), source())
        let answering = answeredHeard(heard) {
            try await self.host.playPreview(preview: preview.preview, token: token, source: bytes, play: how)
        }
        try await eventually("the play's pacer starts") { self.pacers.started.value.count == 1 }
        pacers.vsync(Self.t0)
        try await moreFrames(than: 2)
        try await answerWaitsForMain()
        #expect(try await releaseAndWeigh(free, answering).startMicros == Self.t0)
        #expect(try await shown.value?.seconds == 2)
        #expect(told.value.last?.shown?.seconds == 2)
    }

    @Test func aShowANewerOneReplacedIsAnsweredAfterTheStatisticsThatCountItTheMainThreadHeldBackUntilItIsGiven()
        async throws
    {
        let preview = try await created()
        let stale = nextToken()
        _ = try await show(preview, 1)
        _ = await events()
        // A second after the last statistics the next go at once.
        clock.value += 1_000_000
        let free = try await holdMain()
        defer { free.signal() }
        let posts = main.posted.value
        // Asked before the show already drawn, it reaches the preview after that one and is replaced at once: the
        // statistics that count it as replaced are all it tells.
        let replaced = answeredHeard(heard) { try await self.show(preview, 0.5, token: stale) }
        try await eventually("the statistics that count it are posted") { self.main.posted.value > posts }
        // They are posted under the preview's lock, which the replace holds until it has answered the show: a report
        // read under that lock comes only once it has.
        _ = try await host.shownPreview(preview: preview.preview)
        try await answerWaitsForMain()
        #expect(try await releaseAndWeigh(free, replaced) == nil)
        #expect(told.value.last?.stats?.replaced == 1)
    }

    @available(iOS 18, *)
    @Test func aPlaysStartWaitsOnTheSendOfItsFirstFrameNotOnThatOfAFrameDrawnBeforeTheCallReadsItsAnswer()
        async throws
    {
        let preview = try await created()
        // The call runs on an executor of the test's own: at once up to where it waits for its first frame, and from
        // there each step of it waits until the test lets it go.
        let executor = HeldExecutor()
        let (token, how, bytes) = (nextToken(), play(), source())
        let starting = Task(executorPreference: executor) {
            try await self.host.playPreview(preview: preview.preview, token: token, source: bytes, play: how)
        }
        try await eventually("the call waits for its first frame") {
            self.pacers.started.value.count == 1 && executor.idle
        }
        executor.hold()
        // The first frame is drawn and its news is sent: the start is answered, and the call that reads the answer
        // waits on the executor.
        _ = try await vsync(Self.t0)
        try await eventually("the start is answered") { executor.waiting == 1 }
        let free = try await holdMain()
        defer { free.signal() }
        // A second frame is drawn and told before the call reads its answer, and the main thread holds its send back.
        let drawn = try await taken()
        pacers.vsync(Self.t0 + 33_334)
        try await moreFrames(than: drawn)
        executor.release()
        // The start's own news went with the first frame's send: it answers whatever the second frame's send does.
        let answered = Shared(false)
        let reading = Task {
            defer { answered.value = true }
            return try await starting.value
        }
        #expect(
            try await answeredWithin(answered), "the play's start waited on the send of a frame drawn after its first")
        free.signal()
        #expect(try await reading.value.startMicros == Self.t0)
    }

    // MARK: sessions, engines and the end

    @Test func theFirstPreviewOfANewSessionEndsEveryPreviewOfTheOneBefore() async throws {
        let earlier = try await created()
        let playing = try await created()
        _ = try await played(playing)
        try await vsync(Self.t0)
        let first = try await created(session: Self.session + 1)
        #expect(
            textures.calls.value.filter { $0.hasPrefix("unregister") }.sorted() == ["unregister 41", "unregister 42"])
        #expect(textures.offMain.value == 0 && pacers.started.value[0].stopped.value)
        #expect(notes.value.contains("a new session ended 2 previews of the one before"))
        let gone = await failure { _ = try await host.shownPreview(preview: earlier.preview) }
        #expect(gone?.code == "unknown-preview")
        let second = try await created(session: Self.session + 1)
        #expect(try await show(first, 1)?.seconds == 1)
        #expect(try await show(second, 2)?.seconds == 2)
        #expect(notes.value.filter { $0.hasPrefix("a new session ended") }.count == 1)
    }

    @Test func anEngineThatIsShutDownLeavesItsPreviewsUnavailableAndADetachEndsTheRest() async throws {
        let preview = try await created()
        _ = try await played(preview)
        try await vsync(Self.t0)
        let other = try await created(of: try await Self.started(WatchedEngine(), on: host))
        try await host.shutDown(handle: handle)
        #expect(
            await events().filter { $0.preview == preview.preview }.compactMap { $0.status?.state }.last == .unavailable
        )
        #expect(pacers.started.value[0].stopped.value)
        let error = await failure { _ = try await show(preview, 2) }
        #expect(error?.code == "not-started" && error?.message == "no engine is running under handle \(handle)")
        // The newest report is still there to ask for, and the other engine's preview still draws.
        #expect(try await host.shownPreview(preview: preview.preview).shown?.seconds == 0)
        #expect(try await show(other, 3)?.seconds == 3)
        await MainActor.run { _ = host.detach() }
        #expect(textures.registered.value.isEmpty && textures.offMain.value == 0)
        let gone = await failure { _ = try await host.shownPreview(preview: other.preview) }
        #expect(gone?.code == "unknown-preview")
    }

    @Test func aFrameThatLandsAsItsEngineEndsAndASurfaceThatComesAndGoesAfterLeaveThePreviewUnavailable() async throws {
        let preview = try await created()
        _ = try await show(preview, 1)
        let rendering = Gate()
        engine.gate.value = rendering
        let asked = showing(preview, 2)
        await rendering.arrival()
        try await host.shutDown(handle: handle)
        engine.gate.value = nil
        rendering.open()
        _ = try? await asked.value
        #expect(await states().last == .unavailable)
        await MainActor.run { previews.leftScreen() }
        #expect(await states().last == .unavailable)
        await MainActor.run { previews.backOnScreen() }
        #expect(await states().last == .unavailable)
    }

    @Test func aPictureTheEngineRefusesToDrawAgainIsAskedForOnceForEachChangeOfSurface() async throws {
        let preview = try await created()
        _ = try await show(preview, 1, source: source(fail: "gpu", failAfter: 1))
        await MainActor.run { previews.leftScreen() }
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the picture is asked for again") { self.engine.frames.value == 2 }
        // Nobody asked for the picture, so its refusal is the status's error, on the state the trip left: only a frame
        // shown makes the preview ready.
        try await eventually("the refusal is told") { self.told.value.compactMap(\.status).last?.failure != nil }
        let told = await events().compactMap(\.status).last
        #expect(told?.state == .lost && told?.failure?.kind == "gpu")
        // Refused, it is not asked for again at once: only another change of the surface asks again.
        try await Task.sleep(for: .milliseconds(300))
        #expect(engine.frames.value == 2)
        await MainActor.run { previews.leftScreen() }
        await MainActor.run { previews.backOnScreen() }
        try await eventually("a new change of the surface asks again") { self.engine.frames.value == 3 }
        // The next frame drawn clears the refusal.
        _ = try await show(preview, 2)
        #expect(engine.frames.value == 4)
        let cleared = await events().compactMap(\.status).last
        #expect(cleared?.state == .ready && cleared?.failure == nil)
    }

    /// A hundred previews made, drawn, played on the display link's own thread and ended leave nothing behind: every
    /// texture registered once and let go once, and no preview, pool, pacer or pacer thread of theirs alive.
    @Test func aHundredPreviewsMadeAndEndedLeaveNothingOfTheirsBehind() async throws {
        let pacers = WatchedPacers()
        let real = PreviewHost(
            textures: textures, events: sender, main: main.post, pacers: pacers, now: monotonicMicros,
            trace: { _, _ in })
        let host = CraftBridgeHost(previews: real)
        let handle = try await Self.started(WatchedEngine(), on: host)
        let threadsBefore = pacerThreads()
        let kept = Shared<[Weak]>([])
        let small = source(64, 64)
        var asked: [Task<Void, any Error>] = []
        for cycle in 0..<100 {
            let preview = try await host.createPreview(
                session: Self.session, handle: handle, size: PreviewSizeMessage(width: 64, height: 64))
            let made = try real.preview(preview.preview)
            kept.change { $0.append(Weak(made)) }
            _ = try await host.showPreview(preview: preview.preview, token: nextToken(), source: small, seconds: 1)
            if cycle % 2 == 0 {
                let token = nextToken()
                _ = try await host.playPreview(preview: preview.preview, token: token, source: small, play: play())
                // The pacer's thread is there to count while its play runs.
                if cycle == 0 { #expect(pacerThreads() == threadsBefore + 1) }
                // Who waits for a play's end holds its preview until then, and not after.
                asked.append(Task { try await host.awaitPlayEnd(preview: preview.preview, token: token) })
            }
            try await host.endPreview(preview: preview.preview)
        }
        // Each is answered, one asked once its preview was gone by that refusal.
        for ask in asked { _ = await ask.result }
        // What a preview had left for the main thread to do later, its statistics, is done.
        await main.advance(2000)
        await main.settle()
        #expect(pacers.made.value.count == 50)
        try await eventually("every pacer's thread has ended") { pacerThreads() == threadsBefore }
        try await eventually("no pacer is left") { pacers.made.value.allSatisfy { $0.object == nil } }
        try await eventually("no preview is left") { kept.value.allSatisfy { $0.object == nil } }
        let calls = textures.calls.value
        #expect(calls.filter { $0.hasPrefix("register ") }.count == 100)
        #expect(calls.filter { $0.hasPrefix("unregister ") }.count == 100)
        #expect(Set(calls.filter { $0.hasPrefix("unregister ") }).count == 100)
        #expect(textures.registered.value.isEmpty)
    }

    // MARK: threads

    /// Nothing of a draw is on the main thread, even when the call is made from it: the request the plugin builds
    /// and the frame the engine renders are awaited in a task that is on no actor.
    @Test @MainActor func nothingOfADrawRunsOnTheMainThread() async throws {
        let onMain = Shared<[Bool]>([])
        let watching = ThreadWatchingEngine(onMain)
        let preview = try await created(of: try await Self.started(watching, on: host))
        #expect(Thread.isMainThread)
        _ = try await show(preview, 1)
        #expect(onMain.value == [false, false])
    }

    // MARK: the GPU feed

    /// A preview of an engine whose door was handed the parent's buffer preview, made against `standIn`, whose requests
    /// answer a frame request of their own, `request`, so a present of it is told from the first present's.
    private func gpuPreview(
        _ standIn: StandInBufferPreview, gpu: GpuChoiceMessage = .preferred, previewInto: Bool = true,
        endPreview: Bool = true, answersRequests: Bool = false
    ) async throws -> PreviewMessage {
        try await created(
            of: try await gpuEngine(
                standIn, gpu: gpu, previewInto: previewInto, endPreview: endPreview, answersRequests: answersRequests))
    }

    /// The engine `gpuPreview` makes its preview of, started on `host`, for a test that makes several previews of it.
    private func gpuEngine(
        _ standIn: StandInBufferPreview, gpu: GpuChoiceMessage = .preferred, previewInto: Bool = true,
        endPreview: Bool = true, answersRequests: Bool = false
    ) async throws -> Int64 {
        var requests = ScriptedEngine()
        requests.params = PreviewParams(params: Self.request, contentWidth: 2, contentHeight: 2)
        let engine = standIn.engine(
            requests: answersRequests ? nil : requests, previewInto: previewInto, endPreview: endPreview)
        return try await Self.started(engine, on: host, gpu: gpu)
    }

    private static let request = #"{"asked":"one frame"}"#

    /// How the note begins that says a preview draws frames because its GPU feed could not be set up.
    private static let setUpFailed = "the GPU preview could not be set up"

    @Test(arguments: FeedCase.all)
    func aPreviewIsMadeOnItsFeedWithNoGpuWorkAndItsFirstPresentDecidesOnceWhetherItStaysOnTheGpu(_ feedCase: FeedCase)
        async throws
    {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(
            standIn, gpu: feedCase.cpuOnly ? .cpuOnly : .preferred, previewInto: feedCase.previewInto,
            endPreview: feedCase.endPreview)
        // Making the preview asked nothing of the engine.
        #expect(made.feed == feedCase.feed && standIn.presents.value.isEmpty)
        if let first = feedCase.first { standIn.answers.value = [first.answer] }
        var firstShown: PreviewShownMessage?
        let refused = await failure { firstShown = try await show(made, 1) }
        switch feedCase.firstShow {
        case .shown: #expect(firstShown?.seconds == 1 && refused == nil)
        case .nothing: #expect(firstShown == nil && refused == nil)
        case .refused(let kind): #expect(refused?.code == kind)
        }
        // The feed the first present decided draws the next frame: a present on the GPU feed, the engine's frame else.
        #expect(try await show(made, 2)?.seconds == 2)
        #expect(standIn.presents.value.count == feedCase.presents)
        #expect(textures.buffer(made.textureId) != nil)
        #expect(notes.value.filter { $0.hasPrefix(Self.setUpFailed) }.count == (feedCase.moves ? 1 : 0))
        // The status names the feed that drew the frame shown, which a move to frames changes and `feed` does not.
        #expect(await events().compactMap(\.status).last?.feed == feedCase.drawnBy)
    }

    @Test func aPreviewIsMadeWhileItsEnginesPresentNeverAnswers() async throws {
        let standIn = StandInBufferPreview()
        let engine = try await gpuEngine(standIn)
        let first = try await created(of: engine)
        let gate = Gate()
        standIn.holding.value = gate
        let drawing = showing(first, 1)
        await gate.arrival()
        let answered = Shared(false)
        let making = Task {
            defer { answered.value = true }
            return try await created(of: engine)
        }
        let unheld = try await answeredWithin(answered)
        // A create held behind the present is let through, so the test fails by name and does not hang.
        if !unheld { gate.open() }
        #expect(unheld)
        #expect(try await making.value.feed == .gpu)
        gate.open()
        _ = try? await drawing.value
    }

    @Test func aFirstDrawAndAnEndAskedAtOnceBothSettleWhileAnEarlierEndOfTheEnginesPreviewIsHeld() async throws {
        let standIn = StandInBufferPreview()
        let engine = try await gpuEngine(standIn)
        let old = try await created(of: engine)
        let gate = Gate()
        standIn.endHolding.value = gate
        let oldEnd = Task { try await host.endPreview(preview: old.preview) }
        await gate.arrival()
        standIn.endHolding.value = nil
        let new = try await created(of: engine)
        let drawing = showing(new, 1)
        let ending = Task { try await host.endPreview(preview: new.preview) }
        let settled = Shared(false)
        Task {
            _ = try? await drawing.value
            _ = try? await ending.value
            settled.value = true
        }
        let both = try await answeredWithin(settled)
        // A pair held behind the earlier end is let through, so the test fails by name and does not hang.
        if !both { gate.open() }
        #expect(both)
        gate.open()
        try await oldEnd.value
        try await ending.value
    }

    @Test func aDrawWhosePreviewEndedBeforeItsPresentAsksNothingOfTheEngine() async throws {
        let standIn = StandInBufferPreview()
        let building = Gate()
        var requests = ScriptedEngine()
        requests.building = building
        let made = try await created(of: try await Self.started(standIn.engine(requests: requests), on: host))
        let drawing = showing(made, 1)
        await building.arrival()
        let free = try await holdMain()
        building.open()
        var ending: Task<Void, any Error>?
        do {
            // The draw has its buffer and waits for the main actor, where the parent's present is; only then is the
            // end asked, and it has closed the preview once it waits for the main thread too.
            try await eventually("the draw has its buffer") { self.notes.value.contains { $0.hasPrefix("buffer 1") } }
            let posted = main.posted.value
            ending = Task { try await host.endPreview(preview: made.preview) }
            try await eventually("the end waits for the main thread") { self.main.posted.value > posted }
        } catch {
            free.signal()
            throw error
        }
        free.signal()
        try await ending?.value
        #expect(try await drawing.value == nil)
        #expect(standIn.presents.value.isEmpty && standIn.ends.value == 1)
    }

    @Test func aDrawThatResumesAfterItsEngineEndedAsksNothingOfItAndIsRefusedAsNotStarted() async throws {
        let standIn = StandInBufferPreview()
        let building = Gate()
        var requests = ScriptedEngine()
        requests.building = building
        let engine = try await Self.started(standIn.engine(requests: requests), on: host)
        let drawing = showing(try await created(of: engine), 1)
        await building.arrival()
        try await host.shutDown(handle: engine)
        building.open()
        let refused = await failure { _ = try await drawing.value }
        #expect(refused?.code == "not-started" && standIn.presents.value.isEmpty)
    }

    @Test func aPresentThatShowedNothingAtASizeNoLongerAskedIsAskedForAgainAtTheNewSize() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        _ = try await show(made, 1)
        let gate = Gate()
        standIn.holding.value = gate
        standIn.answers.value = [.success(.skipped)]
        let drawing = showing(made, 2)
        await gate.arrival()
        standIn.holding.value = nil
        let size = try await host.sizePreview(preview: made.preview, size: PreviewSizeMessage(width: 960, height: 540))
        gate.open()
        #expect(try await drawing.value?.seconds == 2)
        #expect(size != made.size && standIn.presents.value.count == 3)
    }

    /// The parent takes the engine's GPU at once as the app leaves, ahead of a present that still waits its turn, and
    /// refuses that present for want of a device.
    @Test(arguments: [false, true])
    func aShowWhosePresentTheAppsLeavingTookTheGpuFromIsDrawnOnTheReturnAndStaysOnTheGpu(shownBefore: Bool)
        async throws
    {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        if shownBefore { _ = try await show(made, 1) }
        let drawing = Shared<Task<PreviewShownMessage?, any Error>?>(nil)
        try await leavingRefusesThePresent(of: standIn) { drawing.value = showing(made, 2) }
        await MainActor.run { previews.backOnScreen() }
        #expect(try await drawing.value?.value?.seconds == 2)
        let back = await events().compactMap(\.status).last
        #expect(back?.state == .ready && back?.feed == .gpu && back?.failure == nil)
        #expect(!notes.value.contains { $0.hasPrefix(Self.setUpFailed) })
    }

    @Test func aPlaysFrameTheAppsLeavingTookTheGpuFromTellsNoFailureAndTheReturnDrawsThePicture() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let started = try await played(made)
        try await vsync(Self.t0)
        _ = try await started.value
        try await leavingRefusesThePresent(of: standIn) { pacers.vsync(Self.t0 + 33_334) }
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the picture is drawn again") { self.drawnCount() == 2 }
        let back = await events().compactMap(\.status).last
        #expect(back?.state == .ready && back?.feed == .gpu && back?.failure == nil)
    }

    /// Has the app leave the screen while the present `ask` brings about waits in the engine, which then refuses it for
    /// want of a device, and holds the preview to what a trip off the screen tells: `lost`, with no failure.
    private func leavingRefusesThePresent(of standIn: StandInBufferPreview, _ ask: () -> Void) async throws {
        let gate = Gate()
        standIn.holding.value = gate
        standIn.answers.value = [.failure(.Gpu(detail: try #require(StandInEngine.gpuWords["noDevice"])))]
        ask()
        await gate.arrival()
        standIn.holding.value = nil
        await MainActor.run { previews.leftScreen() }
        gate.open()
        try await noDrawsInFlight("the refused present has ended")
        #expect(standIn.answers.value.isEmpty)
        let away = await events().compactMap(\.status).last
        #expect(away?.state == .lost && away?.failure == nil)
    }

    @Test func aStatusToldAsAFrameGoesIntoTheTextureNamesTheFeedThatDrewIt() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let (previews, textures, onNow) = (previews, textures, onNow)
        // The app leaves the screen just after the first frame went into the texture, before its draw has settled.
        onNow.value = {
            guard textures.buffer(made.textureId) != nil else { return }
            onNow.value = nil
            previews.leftScreen()
        }
        _ = try await show(made, 1)
        let told = await events().compactMap(\.status).last
        #expect(told?.state == .lost && told?.feed == .gpu)
    }

    @available(iOS 18, *)
    @Test func aPreviewMadeWhileTheAppIsOffTheScreenAsksNothingOfTheEngineUntilItIsBack() async throws {
        let standIn = StandInBufferPreview()
        let engine = try await gpuEngine(standIn)
        await MainActor.run { previews.leftScreen() }
        let drawing = try await waitingShow(try await created(of: engine), 1)
        try await noDrawsInFlight("the show has waited or drawn")
        #expect(drawing.waits && standIn.presents.value.isEmpty)
        await MainActor.run { previews.backOnScreen() }
        #expect(try await drawing.task.value?.seconds == 1 && standIn.presents.value.count == 1)
    }

    @Test func aPictureRefusedAsItIsDrawnAgainAtANewContentSizeIsNotAskedForAgainAtOnce() async throws {
        let standIn = StandInBufferPreview()
        let sized = Shared(PreviewParams(params: Self.request, contentWidth: 2, contentHeight: 2))
        var requests = ScriptedEngine()
        requests.sized = sized
        let made = try await created(of: try await Self.started(standIn.engine(requests: requests), on: host))
        _ = try await show(made, 1)
        // The composition's size changes while the app is away, so the picture drawn on its return is fitted anew.
        sized.value = PreviewParams(params: Self.request, contentWidth: 4, contentHeight: 4)
        standIn.answers.value = [.failure(.NotFound(detail: "no composition is active"))]
        await MainActor.run { previews.leftScreen() }
        await MainActor.run { previews.backOnScreen() }
        try await eventually("the picture is asked for again") { standIn.presents.value.count >= 2 }
        try await noDrawsInFlight("the picture drawn again has ended")
        #expect(standIn.presents.value.count == 2)
    }

    @Test func aPreviewThatMovesToFramesLeavesItsEnginesGpuPreviewsAndTheLastOneOnTheGpuLetsTheEnginesGo() async throws
    {
        let standIn = StandInBufferPreview()
        let engine = try await gpuEngine(standIn)
        let onGpu = try await created(of: engine)
        _ = try await show(onGpu, 1)
        let moving = try await created(of: engine)
        standIn.answers.value = [.failure(.Internal(detail: "the surface could not be made"))]
        #expect(try await show(moving, 1)?.seconds == 1)
        #expect(standIn.ends.value == 0)
        try await host.endPreview(preview: onGpu.preview)
        #expect(standIn.ends.value == 1)
    }

    @Test func aRequestThatCannotBeBuiltFailsItsShowAndNeverLosesTheGpuPreview() async throws {
        let standIn = StandInBufferPreview()
        var requests = ScriptedEngine()
        requests.refusal = .Gpu(detail: "the request was built for no device")
        let made = try await created(of: try await Self.started(standIn.engine(requests: requests), on: host))
        let refused = await failure { _ = try await show(made, 1) }
        #expect(refused?.code == "gpu" && standIn.presents.value.isEmpty)
        #expect(await events().compactMap(\.status).allSatisfy { $0.state != .lost })
    }

    @Test func anEngineThatEndsWhileAPreviewOfItIsMadeLeavesNoPreviewBehind() async throws {
        let standIn = StandInBufferPreview()
        let engine = try await gpuEngine(standIn)
        let posted = main.posted.value
        let free = try await holdMain()
        let making = Task { try await created(of: engine) }
        do {
            try await eventually("the preview waits for the main thread") { self.main.posted.value > posted }
            try await host.shutDown(handle: engine)
        } catch {
            free.signal()
            throw error
        }
        free.signal()
        let refusal = await failure { _ = try await making.value }
        #expect(refusal?.code == "not-started")
        #expect(textures.registered.value.isEmpty && standIn.presents.value.isEmpty)
    }

    /// How many frames the newest preview counts as replaced. The counts are told once a second, so a second passes
    /// first.
    private func replacedCount() async -> Int64? {
        await main.advance(1000)
        return await events().compactMap(\.stats).last?.replaced
    }

    /// Tells the pacer of the vsync at `micros`, whose frame `standIn` refuses as busy, as an engine that runs a long
    /// job does, and holds it to wanting the next.
    private func refusedAsBusy(_ standIn: StandInBufferPreview, at micros: Int64) async throws {
        standIn.answers.value = [.failure(.Busy(detail: "export"))]
        #expect(pacers.vsync(micros))
        try await noDrawsInFlight("the frame chosen at \(micros) has left the preview")
        #expect(standIn.answers.value.isEmpty, "the frame chosen at \(micros) was asked of the engine")
    }

    @available(iOS 18, *)
    @Test func aPlayGoesOnThroughFramesTheEngineRefusesAsBusyAndDrawsTheOneItsClockHasComeToOnceItIsNot() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let token = nextToken()
        let started = try await played(made, token: token)
        #expect(try await vsync(Self.t0))
        _ = try await started.value
        let ended = try await waitingEnd(made, token)
        // The second vsync is of the first one's frame: the engine drew none of it, so it is chosen again.
        for at: Int64 in [33_334, 50_001, 66_668] { try await refusedAsBusy(standIn, at: Self.t0 + at) }
        #expect(drawnCount() == 1)
        #expect(await replacedCount() == 3)
        #expect(try await vsync(Self.t0 + 333_340))
        #expect(try await host.shownPreview(preview: made.preview).shown?.seconds == 10.0 / 30)
        #expect(!ended.answered)
        #expect(await events().compactMap(\.status).last?.failure == nil)
        _ = try await host.stopPreview(preview: made.preview, token: nextToken())
        try await ended.task.value
    }

    @Test func aPlayAsksForTheFrameOfAnEndItHoldsUntilTheEngineIsNotBusyAndNoMoreAfter() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let started = try await played(made, play(until: 1))
        #expect(try await vsync(Self.t0))
        _ = try await started.value
        for at: Int64 in [1_000_000, 2_000_000] { try await refusedAsBusy(standIn, at: Self.t0 + at) }
        #expect(try await vsync(Self.t0 + 3_000_000))
        #expect(try await !vsync(Self.t0 + 4_000_000, drawsFrame: false))
        #expect(try await host.shownPreview(preview: made.preview).shown?.seconds == 1)
        #expect(drawnCount() == 2)
        #expect(await events().compactMap(\.status).last?.failure == nil)
    }

    @Test func aPlayWhoseFirstFrameTheEngineIsTooBusyForStartsWithTheFirstItDrawsAndNeverWhereItIsStoppedBefore()
        async throws
    {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        _ = try await show(made, 1)
        let stopped = try await played(made)
        try await refusedAsBusy(standIn, at: Self.t0)
        _ = try await host.stopPreview(preview: made.preview, token: nextToken())
        #expect(await failure { _ = try await stopped.value }?.code == "preview-play-ended")
        let started = try await played(made)
        try await refusedAsBusy(standIn, at: Self.t0)
        #expect(try await vsync(Self.t0 + 166_670))
        #expect(try await started.value.startMicros == Self.t0)
        #expect(try await host.shownPreview(preview: made.preview).shown?.seconds == 5.0 / 30)
    }

    @available(iOS 18, *)
    @Test func aFrameThatAStoppedPlayLeftWithTheEngineIsCountedNowhereWhenItIsRefusedAsBusy() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let token = nextToken()
        let started = try await played(made, token: token)
        #expect(try await vsync(Self.t0))
        _ = try await started.value
        let ended = try await waitingEnd(made, token)
        let gate = Gate()
        standIn.holding.value = gate
        standIn.answers.value = [.failure(.Busy(detail: "export"))]
        #expect(pacers.vsync(Self.t0 + 33_334))
        await gate.arrival()
        let stopping = Task { try await host.stopPreview(preview: made.preview, token: nextToken()) }
        // The play is over while the engine has its frame, for which the stop's own answer waits.
        try await ended.task.value
        gate.open()
        _ = try await stopping.value
        #expect(standIn.answers.value.isEmpty)
        #expect(await replacedCount() == 0)
        #expect(await events().compactMap(\.status).last?.failure == nil)
    }

    @Test func aPlayAtAnEndItHoldsAsksForItsFrameAgainWhenThePoolHadNoBufferForItOnceOneIsFree() async throws {
        let preview = try await created()
        let started = try await played(preview, play(fps: 4, until: 1))
        var held: [CVPixelBuffer] = []
        // The four frames before the end each take a buffer of the pool, and the test keeps every one of them,
        // as Flutter would once it has taken the newest and still holds the rest.
        for frame in 0..<3 {
            _ = try await vsync(Self.t0 + Int64(frame) * 250_000)
            held.append(try #require(textures.buffer(preview.textureId)))
        }
        _ = try await vsync(Self.t0 + 750_000)
        try await started.value
        held.append(try #require(textures.buffer(preview.textureId)))
        // The play reaches its end with every buffer held: its frame there is dropped, counted as replaced,
        // and the play is under way still.
        #expect(try await vsync(Self.t0 + 1_000_000, drawsFrame: false))
        try await noDrawsInFlight("the dropped frame of the end has left the preview")
        #expect(await replacedCount() == 1)
        // Flutter lets its buffers go: the play asks for its frame at the end again, and draws it. Once it is
        // drawn the play wants no more vsyncs.
        held.removeAll()
        _ = try await vsync(Self.t0 + 1_250_000)
        #expect(try await host.shownPreview(preview: preview.preview).shown?.seconds == 1)
        #expect(try await !vsync(Self.t0 + 1_500_000, drawsFrame: false))
        #expect(await events().compactMap(\.status).last?.failure == nil)
    }

    @Test func aPlaysRefusalAfterAFirstFrameThatShowedNothingIsToldWhileThePreviewIsStillStarting() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        standIn.answers.value = [.success(.skipped), .failure(.NotFound(detail: "no composition is active"))]
        let started = try await played(made)
        _ = pacers.vsync(Self.t0)
        _ = try await started.value
        _ = pacers.vsync(Self.t0 + 33_334)
        try await eventually("the play's refusal is told") { self.told.value.compactMap(\.status).last?.failure != nil }
        let told = await events().compactMap(\.status).last
        #expect(told?.state == .starting && told?.failure?.kind == "notFound")
    }

    @available(iOS 18, *)
    @Test func aPlayThatEndsAsTheOneBeforeItDidHasItsEndAnsweredAndTheStatusIsNotToldAgain() async throws {
        for (why, refusal) in [
            ("a refusal", CraftError.NotFound(detail: "no comp")), ("a loss", .Gpu(detail: "the device is gone")),
            ("a trip off the screen", nil),
        ] {
            let standIn = StandInBufferPreview()
            let made = try await gpuPreview(standIn)
            _ = try await show(made, 1)
            for play in 1...2 {
                let at = Self.t0 + Int64(play) * 1_000_000
                let token = nextToken()
                // Its first frame shows nothing, so the status the play before it ended with stands.
                standIn.answers.value = [.success(.skipped)]
                let started = try await played(made, token: token)
                _ = pacers.vsync(at)
                _ = try await started.value
                let ended = try await waitingEnd(made, token)
                if let refusal {
                    standIn.answers.value = [.failure(refusal)]
                    // A frame chosen while the one before it settles waits, and is drawn next.
                    _ = pacers.vsync(at + 33_334)
                } else {
                    await MainActor.run { previews.leftScreen() }
                }
                try await ended.task.value
                if refusal == nil {
                    standIn.answers.value = [.success(.skipped)]
                    await MainActor.run { previews.backOnScreen() }
                    try await noDrawsInFlight("the picture is drawn again")
                }
            }
            let told = await events().filter { $0.preview == made.preview }.compactMap(\.status)
            #expect(told.map(\.state) == [.ready, why == "a refusal" ? .ready : .lost], "\(why): \(told)")
        }
    }

    @Test func aGpuFeedsFrameIsTheEnginesPresentOfItsRequestIntoABufferOfThePoolThatTheTextureThenHolds()
        async throws
    {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let shown = try await show(made, 1)
        #expect(shown?.seconds == 1 && shown?.drawn == 1)
        let present = try #require(standIn.presents.value.last)
        // The request crossed as the text the requests answered, and the texture holds the buffer the engine drew.
        #expect(present.params == Self.request)
        let held = try #require(textures.buffer(made.textureId))
        #expect(StandInBufferPreview.surface(of: held) == present.surface)
        #expect(CVPixelBufferGetIOSurface(held) != nil)
        let drawn = Pixels(held)
        #expect(drawn[0, 0] == StandInBufferPreview.colour && drawn[drawn.width - 1, drawn.height - 1] == drawn[0, 0])
        #expect(drawnCount() == 1)
    }

    @Test func aPresentTheEngineDrewNothingOfPutsNothingIntoTheTextureAndIsCountedAsReplaced() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        _ = try await show(made, 1)
        let first = try #require(textures.buffer(made.textureId))
        standIn.answers.value = [.success(.skipped)]
        let answer = try await show(made, 2)
        // Nothing of the frame is in the texture: the picture shown before stands, and the frame is no report.
        #expect(answer == nil)
        #expect(ObjectIdentifier(try #require(textures.buffer(made.textureId))) == ObjectIdentifier(first))
        #expect(drawnCount() == 1)
        #expect(try await host.shownPreview(preview: made.preview).shown?.seconds == 1)
        await main.advance(2000)
        let stats = await events().compactMap(\.stats).last
        #expect(stats?.drawn == 1 && stats?.replaced == 1)
    }

    @Test func aRefusalOfTheGpuLosesTheGpuFeedsPreviewWithItAndTheNextFrameDrawnClearsIt() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        // The first present keeps the GPU feed; the refusal comes after it.
        _ = try await show(made, 1)
        let first = try #require(textures.buffer(made.textureId))
        standIn.answers.value = [.failure(CraftError.Gpu(detail: "no device to preview on"))]
        let error = await failure { _ = try await show(made, 2) }
        #expect(error?.code == "gpu")
        #expect(ObjectIdentifier(try #require(textures.buffer(made.textureId))) == ObjectIdentifier(first))
        let told = await events().compactMap(\.status).last
        #expect(told?.state == .lost && told?.failure?.kind == "gpu")
        _ = try await show(made, 3)
        let after = await events().compactMap(\.status).last
        #expect(after?.state == .ready && after?.failure == nil)
        #expect(standIn.presents.value.count == 3)
    }

    @Test(arguments: StandInEngine.gpuWords)
    func aPresentRefusedOnTheGpuCarriesItsReasonToItsShowAndToTheStatusOfThePreviewItLost(
        reason: String, words: String
    ) async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        _ = try await show(made, 1)
        standIn.answers.value = [.failure(.Gpu(detail: words))]
        let refused = await failure { _ = try await show(made, 2) }
        #expect(refused?.details as? [String: String] == ["detail": words, "reason": reason])
        let lost = await events().compactMap(\.status).last
        #expect(lost?.state == .lost && lost?.failure?.detail == words && lost?.failure?.reason == reason)
    }

    @Test func aBufferThatCannotBeMadeLosesAPreviewOnTheGpuWithAnErrorThatIsNoRefusalOfTheEngines() async throws {
        let standIn = StandInBufferPreview()
        let sized = Shared(PreviewParams(params: Self.request, contentWidth: 2, contentHeight: 2))
        var requests = ScriptedEngine()
        requests.sized = sized
        let made = try await created(of: try await Self.started(standIn.engine(requests: requests), on: host))
        _ = try await show(made, 1)
        // The composition grows, and the pool of the size its frame now takes gives no buffer to draw it in.
        let content = PixelSize(width: 4, height: 4)
        try givesNoBuffer(sizeInUse(asked: PixelSize(width: 540, height: 960), content: content))
        sized.value = PreviewParams(
            params: Self.request, contentWidth: content.width, contentHeight: content.height)
        let refused = await failure { _ = try await show(made, 2) }
        #expect(refused?.code == "internal" && standIn.presents.value.count == 1)
        let lost = await events().compactMap(\.status).last
        #expect(lost?.state == .lost && lost?.failure?.kind == "internal" && lost?.failure?.reason == nil)
    }

    @Test func endingAGpuFeedsPreviewLetsTheEnginesPreviewGoOnceBeforeItAnswersAndAFrameFeedsAsksNothing()
        async throws
    {
        let standIn = StandInBufferPreview()
        let gpu = try await gpuPreview(standIn)
        let frames = try await gpuPreview(standIn, gpu: .cpuOnly)
        #expect(gpu.feed == .gpu && frames.feed == .frame)
        _ = try await show(gpu, 1)
        try await host.endPreview(preview: frames.preview)
        #expect(standIn.ends.value == 0)
        // The end answers once the engine has let its preview go: nothing of it is left to happen after.
        try await host.endPreview(preview: gpu.preview)
        #expect(standIn.ends.value == 1)
        // Neither the present nor the end waits behind a long job.
        #expect(standIn.turns.value == [.unlessBusy, .unlessBusy])
    }

    /// An engine whose preview is asked something while it runs a long job: started with a GPU or without, and
    /// answering a preview's requests itself, or not, where the plugin's own ask it nothing. An engine without either is
    /// no case here: its `frame` takes no turn, and where no call before it meets the job, it waits the job out.
    struct LongJobCase: Sendable, CustomTestStringConvertible {
        let gpu: GpuChoiceMessage
        let answersRequests: Bool
        var testDescription: String { "\(gpu), \(answersRequests ? "its own requests" : "a plugin's requests")" }
        static let all = [
            LongJobCase(gpu: .preferred, answersRequests: true), LongJobCase(gpu: .preferred, answersRequests: false),
            LongJobCase(gpu: .cpuOnly, answersRequests: true),
        ]
    }

    /// Waits until `standIn`, which runs a long job, has refused a call of what waits for it, and then another.
    private func askedAgain(_ standIn: StandInBufferPreview) async throws {
        let refused = standIn.refusedBusy.value
        try await eventually("the engine is asked again while its job runs") {
            standIn.refusedBusy.value >= refused + 2
        }
    }

    @Test(arguments: LongJobCase.all)
    func aFrameAskedForDuringALongJobIsDrawnOnceTheJobHasEndedTheNewestInThePlaceOfThoseBeforeIt(
        _ engine: LongJobCase
    ) async throws {
        let standIn = StandInBufferPreview()
        // Its first frame, whose present decides the feed: a busy engine decides nothing.
        let made = try await gpuPreview(standIn, gpu: engine.gpu, answersRequests: engine.answersRequests)
        let newest = try await standIn.duringJob {
            let first = showing(made, 1)
            try await askedAgain(standIn)
            let newest = showing(made, 2)
            #expect(try await first.value == nil)
            try await askedAgain(standIn)
            #expect(standIn.presents.value.isEmpty && standIn.frames.value == 0)
            return newest
        }
        #expect(try await newest.value?.seconds == 2)
        #expect(standIn.presents.value.count + standIn.frames.value == 1)
        let told = await events().compactMap(\.status)
        #expect(told.allSatisfy { $0.failure == nil } && told.last?.feed == made.feed)
        #expect(standIn.turns.value.allSatisfy { $0 == .unlessBusy })
    }

    @Test(arguments: LongJobCase.all)
    func aStopAndAnEndAskedDuringALongJobAreAnsweredWhileItRunsAndTheEnginesPreviewGoesOnceItHasEnded(
        _ engine: LongJobCase
    ) async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn, gpu: engine.gpu, answersRequests: engine.answersRequests)
        let started = try await played(made)
        #expect(try await vsync(Self.t0))
        _ = try await started.value
        try await standIn.duringJob {
            #expect(pacers.vsync(Self.t0 + 33_334))
            let last = try await host.stopPreview(preview: made.preview, token: nextToken()).shown
            #expect(last?.seconds == 0)
            let waiting = showing(made, 2)
            try await askedAgain(standIn)
            try await host.endPreview(preview: made.preview)
            #expect(try await waiting.value == nil)
            #expect(standIn.ends.value == 0)
        }
        // The engine lets go of the buffer it drew into as soon as it can, which the frame feed never gave it.
        let ends = made.feed == .gpu ? 1 : 0
        try await eventually("the engine's preview is let go") { standIn.ends.value == ends }
        #expect(standIn.presents.value.count == ends)
    }

    @Test func aRefusalOfAnEndTheEngineWasTooBusyForIsNotedAndFailsNobodysCall() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        _ = try await show(made, 1)
        standIn.endFailures.value = [.Internal(detail: "the engine could not let its preview go")]
        try await standIn.duringJob { try await host.endPreview(preview: made.preview) }
        try await eventually("the refusal is noted") {
            self.notes.value.contains { $0.contains("long job") && $0.contains("could not let its preview go") }
        }
    }

    @Test func aPictureDrawnAgainDuringALongJobIsDrawnOnceTheJobHasEnded() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn, answersRequests: true)
        _ = try await show(made, 1)
        try await standIn.duringJob {
            await MainActor.run { previews.leftScreen() }
            await MainActor.run { previews.backOnScreen() }
            try await askedAgain(standIn)
        }
        try await eventually("the texture's picture is drawn") { standIn.presents.value.count == 2 }
        try await noDrawsInFlight("the picture drawn again has ended")
        let told = await events().compactMap(\.status)
        #expect(told.last?.state == .ready && told.allSatisfy { $0.failure == nil })
    }

    @Test func aPresentThatDrawsNothingAfterARefusalKeepsTheFailureAndOnlyAShownFrameClearsIt() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        _ = try await show(made, 1)
        standIn.answers.value = [.failure(.Gpu(detail: "the device is gone")), .success(.skipped)]
        _ = await failure { _ = try await show(made, 2) }
        #expect(await events().compactMap(\.status).last?.state == .lost)
        #expect(try await show(made, 3) == nil)
        // The engine answered and drew nothing: the texture is as it was, and so is what Dart is told of it.
        let kept = await events().compactMap(\.status).last
        #expect(kept?.state == .lost && kept?.failure?.kind == "gpu")
        _ = try await show(made, 4)
        let shown = await events().compactMap(\.status).last
        #expect(shown?.state == .ready && shown?.failure == nil)
    }

    @Test func aPictureDrawnAgainOnTheReturnThatShowsNothingLeavesThePreviewLostUntilAFrameIsShown() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        _ = try await show(made, 1)
        await MainActor.run { previews.leftScreen() }
        standIn.answers.value = [.success(.skipped)]
        await MainActor.run { previews.backOnScreen() }
        try await noDrawsInFlight("the picture drawn again has ended")
        #expect(standIn.presents.value.count == 2)
        let kept = await events().compactMap(\.status).last
        #expect(kept?.state == .lost && kept?.failure == nil)
        _ = try await show(made, 2)
        #expect(await states().last == .ready)
    }

    @Test func endingOneOfTwoGpuPreviewsOfAnEngineLeavesTheOthersPlayDrawingAndTheLastLetsTheEnginesPreviewGo()
        async throws
    {
        let standIn = StandInBufferPreview()
        let engine = try await gpuEngine(standIn)
        let first = try await created(of: engine)
        let second = try await created(of: engine)
        #expect(first.feed == .gpu && second.feed == .gpu)
        // The second's play has its first frame's buffer attached, and its draw held, as the first ends.
        let gate = Gate()
        standIn.holding.value = gate
        let started = try await played(second)
        _ = pacers.vsync(Self.t0)
        await gate.arrival()
        standIn.holding.value = nil
        try await host.endPreview(preview: first.preview)
        gate.open()
        #expect(try await started.value.startMicros == Self.t0)
        #expect(standIn.ends.value == 0 && !standIn.events.value.contains("refused"))
        // The play draws on.
        #expect(try await vsync(Self.t0 + 33_334))
        #expect(try await taken() == 2)
        try await host.endPreview(preview: second.preview)
        #expect(standIn.ends.value == 1)
    }

    @Test func aPresentUnderWayAsAGpuPreviewEndsReachesTheEngineBeforeTheEnginesPreviewIsLetGo() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let gate = Gate()
        standIn.holding.value = gate
        let drawing = showing(made, 1)
        await gate.arrival()
        standIn.holding.value = nil
        standIn.events.value = []
        let ending = Task { try await host.endPreview(preview: made.preview) }
        try await eventually("the preview's texture is let go") {
            textures.calls.value.contains("unregister \(made.textureId)")
        }
        // A hop to the main actor, the parent's, lets whatever was asked of it before come first.
        await MainActor.run {}
        gate.open()
        try await ending.value
        _ = try? await drawing.value
        #expect(standIn.events.value == ["presented", "end"])
    }

    @Test func anEndOfAGpuPreviewWaitsForItsEnginesEndThoughTheBridgeNoLongerRemembersThatEngine() async throws {
        let standIn = StandInBufferPreview()
        standIn.shutDownFailure.value = .Internal(detail: "the session did not end cleanly")
        let held = Gate()
        standIn.shutDownHolding.value = held
        let engine = try await gpuEngine(standIn)
        let made = try await created(of: engine)
        let shuttingDown = Task { try await host.shutDown(handle: engine) }
        await held.arrival()
        // As many later engines end as the bridge remembers ended engines, so it lets this one go from that memory.
        try await opening(held) {
            for _ in 0..<EndedEngines.defaultLimit {
                try await host.shutDown(handle: try await Self.started(ScriptedEngine(), on: host))
            }
        }
        let ending = Task { try await host.endPreview(preview: made.preview) }
        try await expectEndAnswersOnly(after: held, ending)
        // The engine's end answers it, its refusal included.
        let refused = await failure { try await ending.value }
        #expect(refused?.code == "internal" && refused?.message?.contains("did not end cleanly") == true)
        #expect(await failure { try await shuttingDown.value }?.code == "internal")
    }

    @Test func anEndOfAPreviewThatMovedToFramesAsItsEngineWasTakenOutAnswersAsTheEnginesEnd() async throws {
        let standIn = StandInBufferPreview()
        standIn.shutDownFailure.value = .Internal(detail: "the session did not end cleanly")
        let shutDown = Gate()
        standIn.shutDownHolding.value = shutDown
        let engine = try await gpuEngine(standIn)
        let made = try await created(of: engine)
        let present = Gate()
        standIn.holding.value = present
        standIn.answers.value = [.failure(.Internal(detail: "the surface could not be made"))]
        let drawing = showing(made, 1)
        await present.arrival()
        let shuttingDown = Task { try await host.shutDown(handle: engine) }
        await shutDown.arrival()
        // The first present fails as the engine is taken out, so the preview moves to frames.
        present.open()
        _ = try? await drawing.value
        try await opening(shutDown) { try await noDrawsInFlight("the moved draw has ended") }
        let ending = Task { try await host.endPreview(preview: made.preview) }
        try await expectEndAnswersOnly(after: shutDown, ending)
        let refused = await failure { try await ending.value }
        #expect(refused?.code == "internal" && refused?.message?.contains("did not end cleanly") == true)
        _ = await failure { try await shuttingDown.value }
    }

    @Test func anEndUnderWayAsItsPreviewMovesToFramesAnswersAsTheReleaseTheMoveAsked() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let present = Gate()
        standIn.holding.value = present
        standIn.answers.value = [.failure(.Internal(detail: "the surface could not be made"))]
        let release = Gate()
        standIn.endHolding.value = release
        standIn.endFailures.value = [.Internal(detail: "the engine could not let its preview go")]
        let drawing = showing(made, 1)
        await present.arrival()
        // The end is asked while the first present is in flight, and has let the texture go, so it waits for that draw;
        // the present then fails, and the move to frames, the last preview on the GPU feed, asks the parent to let the
        // engine's preview go.
        let ending = Task { try await host.endPreview(preview: made.preview) }
        try await opening(present, release) {
            try await eventually("the end has let the preview's texture go") {
                textures.calls.value.contains("unregister \(made.textureId)")
            }
        }
        present.open()
        await release.arrival()
        try await expectEndAnswersOnly(after: release, ending)
        let refused = await failure { try await ending.value }
        #expect(refused?.code == "internal" && refused?.message?.contains("could not let its preview go") == true)
        _ = try? await drawing.value
        #expect(standIn.ends.value == 1)
    }

    /// Requires `ending` to give no answer while `gate` holds what it depends on, then opens the gate, whatever came.
    private func expectEndAnswersOnly(after gate: Gate, _ ending: Task<Void, any Error>) async throws {
        defer { gate.open() }
        let answered = Shared(false)
        Task {
            _ = try? await ending.value
            answered.value = true
        }
        #expect(try await !answeredWithin(answered), "the end answered before what it depends on did")
    }

    /// Runs `body`, opening `gates` where it fails, so nothing a gate held is left waiting.
    private func opening(_ gates: Gate..., body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch {
            for gate in gates { gate.open() }
            throw error
        }
    }

    @Test func anEndHeldAtTheParentAsTheHostDetachesAnswersAsThatParentEnd() async throws {
        let standIn = StandInBufferPreview()
        let made = try await created(of: try await gpuEngine(standIn))
        standIn.endFailures.value = [.Internal(detail: "engine is closed")]
        let release = Gate()
        standIn.endHolding.value = release
        let ending = Task { try await host.endPreview(preview: made.preview) }
        await release.arrival()
        await MainActor.run { _ = host.detach() }
        try await expectEndAnswersOnly(after: release, ending)
        let refused = await failure { try await ending.value }
        #expect(refused?.message?.contains("engine is closed") == true)
    }

    @Test func anEndWaitingForItsDrawAsTheHostDetachesAnswersAsTheEnginesEnd() async throws {
        let standIn = StandInBufferPreview()
        standIn.shutDownFailure.value = .Internal(detail: "the session did not end cleanly")
        let made = try await gpuPreview(standIn)
        let present = Gate()
        standIn.holding.value = present
        let drawing = showing(made, 1)
        await present.arrival()
        let ending = Task { try await host.endPreview(preview: made.preview) }
        try await opening(present) {
            try await eventually("the end has let the preview's texture go") {
                textures.calls.value.contains("unregister \(made.textureId)")
            }
        }
        await MainActor.run { _ = host.detach() }
        present.open()
        _ = try? await drawing.value
        // Its draw ended after the engine was taken out, and no parent end was asked for it: the engine's end answers.
        let refused = await failure { try await ending.value }
        #expect(refused?.message?.contains("did not end cleanly") == true && standIn.ends.value == 0)
    }

    @Test func anEndWaitsForItsPreviewsPresentInFlightBeforeTheEnginesPreviewIsLetGo() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let present = Gate()
        standIn.holding.value = present
        let drawing = showing(made, 1)
        await present.arrival()
        let ending = Task { try await host.endPreview(preview: made.preview) }
        // The present can still reach the target, so the end waits for it, and asks the engine nothing meanwhile.
        try await expectEndAnswersOnly(after: present, ending)
        try await ending.value
        _ = try? await drawing.value
        #expect(standIn.ends.value == 1)
    }

    @Test func anEndWaitsForNoFrameRenderOfAPreviewThatMovedToFrames() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        let render = Gate()
        standIn.frameHolding.value = render
        standIn.answers.value = [.failure(.Internal(detail: "the surface could not be made"))]
        // The first present fails, so the preview moves to frames, and its frame of the same request is held.
        let drawing = showing(made, 1)
        await render.arrival()
        let ending = Task { try await host.endPreview(preview: made.preview) }
        let answered = Shared(false)
        Task {
            _ = try? await ending.value
            answered.value = true
        }
        let unheld = try await answeredWithin(answered)
        render.open()
        #expect(unheld, "the end waited for a frame render that holds nothing of the target's")
        // It answers as the parent's end the move asked, which let the target go.
        try await ending.value
        _ = try? await drawing.value
        #expect(standIn.ends.value == 1)
    }

    @Test func aRefusedEndOfTheEnginesPreviewFailsThePreviewsEndOnceAndNothingKeepsIt() async throws {
        let standIn = StandInBufferPreview()
        let engine = try await gpuEngine(standIn)
        let made = try await created(of: engine)
        standIn.endFailures.value = [.Internal(detail: "the engine could not let its preview go")]
        let refused = await failure { try await host.endPreview(preview: made.preview) }
        #expect(refused?.code == "internal" && refused?.message?.contains("could not let its preview go") == true)
        #expect(standIn.ends.value == 1)
        // The preview is ended: a second end is of a preview the host holds no more, and asks the engine nothing, before
        // its engine ends and after.
        let again = await failure { try await host.endPreview(preview: made.preview) }
        #expect(again?.code == "unknown-preview" && standIn.ends.value == 1)
        try await host.shutDown(handle: engine)
        let afterTheEnd = await failure { try await host.endPreview(preview: made.preview) }
        #expect(afterTheEnd?.code == "unknown-preview" && standIn.ends.value == 1)
    }

    @Test(arguments: [nil, CraftError.Internal(detail: "engine is closed")])
    func anEndWhoseParentEndWasAskedBeforeItsEngineWasTakenOutAnswersAsThatParentEnd(_ parentEnd: CraftError?)
        async throws
    {
        let standIn = StandInBufferPreview()
        // The engine's end answers the other way, so the test tells the two apart.
        standIn.shutDownFailure.value = parentEnd == nil ? .Internal(detail: "the session did not end cleanly") : nil
        standIn.endFailures.value = parentEnd.map { [$0] } ?? []
        let engine = try await gpuEngine(standIn)
        let made = try await created(of: engine)
        let release = Gate()
        standIn.endHolding.value = release
        let ending = Task { try await host.endPreview(preview: made.preview) }
        await release.arrival()
        let ended = await failure { try await host.shutDown(handle: engine) }
        try await expectEndAnswersOnly(after: release, ending)
        let answered = await failure { try await ending.value }
        #expect((answered == nil) == (parentEnd == nil) && (ended == nil) == (parentEnd != nil))
        #expect(answered.map { $0.message?.contains("engine is closed") == true } ?? true)
    }

    @Test func aNewSessionsPreviewOfAnotherEngineWaitsForNoDrawOfTheOldOnesAndTheirTexturesGoAtOnce() async throws {
        let standIn = StandInBufferPreview()
        let old = try await gpuPreview(standIn)
        let gate = Gate()
        standIn.holding.value = gate
        let drawing = showing(old, 1)
        await gate.arrival()
        standIn.holding.value = nil
        // A Dart that restarted makes a preview of another engine while the old preview's present is held.
        let answered = Shared(false)
        let other = try await Self.started(ScriptedEngine(), on: host)
        let making = Task {
            defer { answered.value = true }
            return try await created(of: other, session: Self.session + 1)
        }
        let unheld = try await answeredWithin(answered)
        // A create held behind the old draw is let through, so the test fails by name and does not hang.
        if !unheld { gate.open() }
        #expect(unheld)
        #expect(try await making.value.feed == .frame)
        #expect(textures.calls.value.contains("unregister \(old.textureId)"))
        // The old preview's end follows its own present, which is still held.
        #expect(standIn.ends.value == 0)
        gate.open()
        _ = try? await drawing.value
        try await eventually("the old engine's preview is let go") { standIn.events.value.contains("end") }
        #expect(standIn.events.value.suffix(2) == ["presented", "end"])
    }

    @Test func anOldSessionsHeldDrawHoldsBackNoFirstDrawOfANewSessionsPreviewOfTheSameEngine() async throws {
        let standIn = StandInBufferPreview()
        let engine = try await gpuEngine(standIn)
        let old = try await created(of: engine)
        let gate = Gate()
        standIn.holding.value = gate
        let drawing = showing(old, 1)
        await gate.arrival()
        standIn.holding.value = nil
        let answered = Shared(false)
        let making = Task {
            defer { answered.value = true }
            return try await show(try await created(of: engine, session: Self.session + 1), 2)
        }
        let unheld = try await answeredWithin(answered)
        // A first draw held behind the old one is let through, so the test fails by name and does not hang.
        if !unheld { gate.open() }
        #expect(unheld)
        #expect(try await making.value?.seconds == 2)
        gate.open()
        _ = try? await drawing.value
    }

    @Test func aRefusalOfAPictureDrawnAgainKeepsALostPreviewLost() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        _ = try await show(made, 1)
        standIn.answers.value = [.failure(.Gpu(detail: "the device is gone")), .failure(.NotFound(detail: "no comp"))]
        _ = await failure { _ = try await show(made, 2) }
        #expect(await events().compactMap(\.status).last?.state == .lost)
        // A new size draws the texture's picture again, which the engine refuses for the picture's own sake.
        _ = try await host.sizePreview(preview: made.preview, size: PreviewSizeMessage(width: 960, height: 540))
        try await eventually("the picture is asked for again") { standIn.answers.value.isEmpty }
        try await noDrawsInFlight("the picture drawn again has ended")
        let told = await events().compactMap(\.status).last
        #expect(told?.state == .lost && told?.failure?.kind == "notFound")
    }

    @Test func aGpuFeedNotesEachBufferItsPoolMakesTheFirstTimeItIsHandedOut() async throws {
        let standIn = StandInBufferPreview()
        let made = try await gpuPreview(standIn)
        for second in 1...6 { #expect(try await show(made, Double(second))?.seconds == Double(second)) }
        let drawnInto = standIn.presents.value.map(\.surface)
        let surfaces = Set(drawnInto)
        // The pool handed a buffer out again, which is noted no second time.
        #expect(drawnInto.count == 6 && surfaces.count < drawnInto.count)
        let noted = notes.value.filter { $0.contains("of the pool made for") }
        #expect(noted.count == surfaces.count)
    }
}

/// What decides a preview's feed: how its engine was started, which of the two calls of the parent's preview into a
/// buffer its door was handed, and what the engine answers the first present with.
struct FeedCase: Sendable, CustomTestStringConvertible {
    /// What the first present answers: drawn and shown when the case says nothing.
    enum First: Sendable {
        case skipped
        case refused(kind: String)

        var answer: Result<Presented, CraftError> {
            switch self {
            case .skipped: .success(.skipped)
            case .refused(kind: "gpu"): .failure(.Gpu(detail: "no device to preview on"))
            case .refused(kind: "invalidParams"): .failure(.InvalidParams(detail: "the buffer is no 32-bit BGRA"))
            case .refused(kind: "internal"): .failure(.Internal(detail: "the surface could not be made"))
            case .refused: .failure(.NotFound(detail: "no composition is active"))
            }
        }
    }

    /// What the first show comes to.
    enum Show: Sendable {
        case shown
        case nothing
        case refused(String)
    }

    var what: String
    var cpuOnly = false
    var previewInto = true
    var endPreview = true
    var first: First?
    var feed: PreviewFeedMessage
    var firstShow = Show.shown
    /// The presents the engine is asked for over two shows.
    var presents: Int
    /// Whether the first present moves the preview to the frame feed.
    var moves = false
    /// The feed that draws the frames shown.
    var drawnBy: PreviewFeedMessage { moves ? .frame : feed }

    var testDescription: String { what }

    static let all = [
        FeedCase(what: "an engine on the GPU that draws its first present", feed: .gpu, presents: 2),
        FeedCase(
            what: "one whose first present draws nothing", first: .skipped, feed: .gpu, firstShow: .nothing, presents: 2
        ),
        FeedCase(
            what: "one that refuses the first present's frame", first: .refused(kind: "notFound"), feed: .gpu,
            firstShow: .refused("notFound"), presents: 2),
        FeedCase(
            what: "one with no device for its first present", first: .refused(kind: "gpu"), feed: .gpu, presents: 1,
            moves: true),
        FeedCase(
            what: "one that refuses the first present's buffer", first: .refused(kind: "invalidParams"), feed: .gpu,
            presents: 1, moves: true),
        FeedCase(
            what: "one that fails its first present within", first: .refused(kind: "internal"), feed: .gpu, presents: 1,
            moves: true),
        FeedCase(what: "an engine started on the CPU", cpuOnly: true, feed: .frame, presents: 0),
        FeedCase(what: "a door with no buffer preview", previewInto: false, feed: .frame, presents: 0),
        FeedCase(what: "a door with no end to its buffer preview", endPreview: false, feed: .frame, presents: 0),
    ]
}

/// An engine that says which thread each of a draw's two calls of it began on.
private struct ThreadWatchingEngine: BridgeEngine, PreviewRequests {
    let onMain: Shared<[Bool]>
    let inner = StandInEngine()

    init(_ onMain: Shared<[Bool]>) { self.onMain = onMain }

    func request(_ method: String, params: String) async throws -> String { "{}" }
    func mcp(_ line: String) async throws -> String? { nil }
    func recovery() throws -> EngineRecovery { EngineRecovery() }
    func shutDown() async throws {}

    func frame(params: String, format: EngineFrameFormat) async throws -> EngineFrame {
        onMain.change { $0.append(Thread.isMainThread) }
        return try await inner.frame(params: params, format: format)
    }

    func previewParams(source: Data, seconds: Double, width: Int, height: Int) async throws -> PreviewParams {
        onMain.change { $0.append(Thread.isMainThread) }
        return try await inner.previewParams(source: source, seconds: seconds, width: width, height: height)
    }
}

/// How a play is asked, the moments after its start it is ticked at, and the time of the frame each tick chooses.
struct ClockCase: Sendable, CustomTestStringConvertible {
    var from = 0.0
    var rate = 1.0
    var until: Double?
    var loop = false
    var moments: [Int64]
    var seconds: [Double]

    var testDescription: String { "from \(from) at \(rate) until \(until.map { "\($0)" } ?? "no end") looping \(loop)" }
}

/// What a test waited for and never saw.
private struct Never_: Error, CustomStringConvertible {
    let description: String
    init(_ what: String) { description = "never: \(what)" }
}
