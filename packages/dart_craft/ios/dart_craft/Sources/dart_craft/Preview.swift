import CoreVideo
import CraftBridge
import Flutter
import Foundation

/// A value one task waits for and another gives, once.
final class Answer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, any Error>?
    private var waiting: [CheckedContinuation<Value, any Error>] = []

    /// Whether the value, or its failure, has been given.
    var isGiven: Bool { lock.withLock { result != nil } }

    /// Gives `result` to whoever waits and whoever asks later. A second gift is dropped.
    func give(_ result: Result<Value, any Error>) {
        let resumed = lock.withLock { () -> [CheckedContinuation<Value, any Error>] in
            guard self.result == nil else { return [] }
            self.result = result
            defer { waiting = [] }
            return waiting
        }
        for waiter in resumed { waiter.resume(with: result) }
    }

    /// The value, once it is given.
    func value() async throws -> Value {
        try await withCheckedThrowingContinuation { waiter in
            let given = lock.withLock { () -> Result<Value, any Error>? in
                if result == nil { waiting.append(waiter) }
                return result
            }
            if let given { waiter.resume(with: given) }
        }
    }
}

/// Where a preview notes the rare things that happen to it, never a frame: a trip off the screen, a pool buffer
/// made, a play's end. A test reads them, and on a device they are the log an app's developer reads a lifecycle
/// fault from.
typealias PreviewTrace = @Sendable (_ preview: Int64, _ what: String) -> Void

/// Where a preview's draws begin: a task on no actor, or a test's own, which holds a draw back from beginning.
typealias PreviewDraws = @Sendable (_ draw: @escaping @Sendable () async -> Void) -> Void

/// A task on no actor, at the priority of work the user waits to see.
let detachedDraws: PreviewDraws = { draw in Task.detached(priority: .userInitiated) { await draw() } }

/// One preview: a texture, the feed that fills it, and what Dart asked to see in it.
///
/// **Requests** are drawn one at a time, the newest wins: a request that comes while another is drawing waits, a
/// newer one replaces the one waiting, and nothing ever replaces the one being drawn.
///
/// **A long job** of the engine's, such as an export, holds no call of a preview: each call a draw makes asks not to
/// wait behind it, and is refused as busy. Whatever was asked for is then asked again, or the newest that came meanwhile
/// in its place, so it is drawn once the job has ended, and a stop or an end asked during the job finds no draw that
/// waits it out. Two calls of a draw wait behind it all the same: a plugin's request that is asked in order, and the
/// frame feed's `frame`, which takes no turn, asked just before the job began, or during it where the plugin's request
/// asked the engine nothing.
///
/// **A draw** awaits the plugin's request for a frame, has the preview's feed (`PreviewFeed`, chosen once as the
/// preview is made) fill a buffer of the texture's size in use from the preview's own pool with the frame of that
/// request, sets that buffer as the texture's newest, and tells Flutter on the main thread. Everything before that
/// runs in tasks that are on no actor, but for the GPU feed's present, which is the parent's call of the main actor.
///
/// **The generation** guards the texture. The app leaving the screen, a new size and the end of the preview each
/// move it on, and a newer request never does. A draw reads it before it renders and sets its buffer only if it
/// has not moved. What it skipped is drawn again: at the new size, or when the app is back.
///
/// **A play** is paced by a display link on a thread of its own, which counts composition frames from the vsync at
/// which it chose the first. It ends when the app leaves the screen, when it is stopped, when a frame of it cannot
/// be drawn and when the preview ends, and never starts again by itself. A frame the engine refuses as busy, behind a
/// long job, is no such failure: it is skipped, and the play and its clock go on.
///
/// Everything is told to Dart through `post`, the newest of each kind, and each call's answer is its own reply, which
/// `PreviewHost.answered` holds until what was told for its request has been sent.
final class Preview: @unchecked Sendable {
    /// How long a picture waits for Flutter to let a buffer go before the pool is asked again.
    static let bufferWaitMillis: Int64 = 50

    /// The turn every call of the engine a preview makes takes, where the call takes one.
    static let turn: PreviewTurn = .unlessBusy

    /// One thing to draw: a `show`, a frame a play chose, or what the texture held, drawn again.
    private final class Ask: @unchecked Sendable {
        let token: Int64
        let source: Data
        let seconds: Double
        /// Given the answer of `answer(_:)`, whose frame is what was drawn or nil when nothing was, or the refusal,
        /// each with the ticket it was given with; a play's frames and a redraw have none.
        let answer: Answer<Replied<PreviewAnswerMessage>>?
        let play: Play?
        /// The vsync a play chose this frame at, in microseconds.
        let chosenAtMicros: Int64
        /// Given when the request has left the preview, drawn or not.
        let left = Answer<Void>()
        /// The ticket of the last report posted for this request; nil while it has posted none. Guarded by `state`.
        var told: Int?

        init(
            token: Int64, source: Data, seconds: Double, answer: Answer<Replied<PreviewAnswerMessage>>? = nil,
            play: Play? = nil,
            chosenAtMicros: Int64 = 0
        ) {
            self.token = token
            self.source = source
            self.seconds = seconds
            self.answer = answer
            self.play = play
            self.chosenAtMicros = chosenAtMicros
        }

        /// The same picture, asked by nobody: what a new size and a return to the screen draw.
        func again() -> Ask { Ask(token: token, source: source, seconds: seconds) }

        /// Whether nobody asked for this, which a new size and a return to the screen draw.
        var isRedraw: Bool { answer == nil && play == nil }
    }

    private final class Play: @unchecked Sendable {
        let token: Int64
        let source: Data
        let clock: PlayClock
        let reportShown: Bool
        /// Given the answer of `released(_:)` beside the vsync the play started at, when its first frame is taken,
        /// shown or not, or the refusal once it has ended with none taken; either with the ticket it was given with.
        let started = Answer<Replied<PreviewStartMessage>>()
        /// Given as the play ends, whatever ends it, with the ticket of the last report the preview had posted.
        let ended = Answer<Replied<Void>>()
        /// What the play is refused with, set when it ends before its first frame is taken.
        var refusal: PigeonError?
        var pacer: (any PreviewPacer)?
        var startMicros: Int64?
        var lastVsyncMicros: Int64?
        var vsyncPeriodMicros: Int64 = 0
        var lastFrame: Int64?
        var over = false
        /// The ticket of the last report posted for any frame of this play, or for anything before it was taken; nil
        /// while there is none. Guarded by `state`.
        var told: Int?
        /// What the preview had drawn, and Flutter taken, when the play began, and the longest its pacer went between
        /// two vsyncs.
        var drawnBefore: Int64 = 0
        var takenBefore = 0
        var longestGapMicros: Int64 = 0

        init(token: Int64, source: Data, clock: PlayClock, reportShown: Bool) {
            self.token = token
            self.source = source
            self.clock = clock
            self.reportShown = reportShown
        }
    }

    private enum Outcome {
        /// `shown` says whether the buffer holds the frame: a GPU feed's engine can answer that it drew none, and the
        /// texture is then given nothing.
        case drawn(presentedMicros: Int64, renderMillis: Double, generation: Int, shown: Bool)
        /// The app left the screen, the size changed or the preview ended before the engine was asked or before the
        /// buffer was set, or before the GPU refused the frame: nothing landed.
        case skipped
        /// Flutter still held every buffer of the pool: the frame was dropped, and nothing waited. `generation` is the
        /// one the frame was drawn for.
        case dropped(generation: Int)
        /// `seen` is the generation the draw began at.
        case failed(any Error, seen: Int)
    }

    /// A failure of the feed's own, as its present or its buffer failed, apart from one of building the request.
    /// `holding` is the generation the draw was fitted to, which a refused picture drawn again is not asked for at.
    private struct FeedFailure: Error {
        let failure: any Error
        let holding: Int
    }

    let id: Int64
    let engineHandle: Int64
    /// What Dart hands to Flutter's own `Texture`. Set once, on the main thread, before the preview is answered.
    private(set) var textureId: Int64 = -1

    private let feed: any PreviewFeed
    private let requests: any PreviewRequests
    private let textures: any PreviewTextures
    private let events: PreviewEventSender
    private let main: MainThread
    private let pacers: any PreviewPacers
    private let now: @Sendable () -> Int64
    private let trace: PreviewTrace
    private let draws: PreviewDraws
    private let texture = PreviewTexture()

    /// Guards everything below.
    private let state = NSLock()
    /// Moves on when the app leaves the screen, at a new size and at the end, and never for a newer request.
    private var generation = 0
    private var asked: PixelSize
    private var inUse: PixelSize
    private var content: PixelSize?
    /// The size of the buffers the texture was last given; nil until the first draw.
    private var textureSize: PixelSize?
    private var status = PreviewStatusMessage(state: .starting, failure: nil)
    /// The feed that drew the last frame shown, which the status names; nil until one is shown.
    private var drewBy: PreviewFeedMessage?
    private var offScreen = false
    private var ended = false
    private var engineGone = false
    private var inFlight: Ask?
    private var waiting: Ask?
    /// The last request taken: the picture leaving and coming back to the screen, or a new size, draws again.
    private var last: Ask?
    /// The tokens of the calls this preview has answered that no answer has named let go of yet: see `released(_:)`.
    private var handed = Set<Int64>()
    private var drawnGeneration = -1

    /// The generation at which the texture's picture was last drawn again and the engine refused it; -1 before.
    private var redrawFailedAt = -1
    /// The generation at which the texture's picture was last drawn again and the pool had no buffer to draw it in,
    /// until `bufferWaitMillis` have passed; -1 before.
    private var redrawDroppedAt = -1

    /// Counts the waits posted for dropped redraws: only the newest wait's callback clears the waiting, so an older
    /// one never starts a second poll while a newer drop already waits on a wait of its own.
    private var bufferWait = 0
    private var shown: PreviewShownMessage?
    private var play: Play?
    /// The newest play taken, over or not: Dart asks for its end once its start is answered, by when it may be over.
    private var newest: Play?
    /// The ticket of the last report posted, for whatever; nil while none has been.
    private var posted: Int?
    /// The highest token a request came with, the highest a play came with, and the one the last stop of whatever plays
    /// came with: Dart numbers what it asks of a preview in the order it asks.
    private var newestToken: Int64 = -1
    private var newestPlay: Int64 = -1
    private var stoppedBefore: Int64 = -1
    /// The plays whose own stop came first: each is on its way, and leaves this as it comes.
    private var stoppedAhead: Set<Int64> = []
    private var counts = PreviewCounts()
    private var statsSentAtMicros: Int64?
    private var statsWaiting = false

    /// Used by the one draw in flight and its feed, and by nothing else.
    private let buffers: PreviewBuffers

    init(
        id: Int64, engineHandle: Int64, feed: any PreviewFeed, requests: any PreviewRequests,
        textures: any PreviewTextures, asked: PixelSize, events: PreviewEventSender, main: @escaping MainThread,
        pacers: any PreviewPacers, now: @escaping @Sendable () -> Int64, trace: @escaping PreviewTrace,
        draws: @escaping PreviewDraws, pools: @escaping PoolMaker = corePools
    ) {
        self.id = id
        self.engineHandle = engineHandle
        self.feed = feed
        self.requests = requests
        self.textures = textures
        self.asked = asked
        inUse = asked
        self.events = events
        self.main = main
        self.pacers = pacers
        self.now = now
        self.trace = trace
        self.draws = draws
        buffers = PreviewBuffers(pools: pools)
    }

    /// Registers the texture. Called on the main thread, before anything is drawn.
    func register() {
        textureId = textures.register(texture)
    }

    /// The preview as Dart is first told of it.
    var message: PreviewMessage {
        PreviewMessage(preview: id, textureId: textureId, feed: feed.kind, size: state.withLock { inUse }.message)
    }

    // MARK: what Dart asks

    /// Draws `source` at `seconds`, and answers what was drawn, or no frame when a newer request replaced it.
    func show(token: Int64, source: Data, seconds: Double) async throws -> Replied<PreviewAnswerMessage> {
        let answer = Answer<Replied<PreviewAnswerMessage>>()
        submit(Ask(token: token, source: source, seconds: seconds, answer: answer))
        return try await answer.value()
    }

    /// Plays `source` as `how` says, and answers the vsync it started at once its first frame is taken, shown or not, or
    /// its refusal: see `Play.started`.
    func play(token: Int64, source: Data, how: PreviewPlayMessage) async throws -> Replied<PreviewStartMessage> {
        let starting = Play(
            token: token, source: source,
            clock: PlayClock(
                from: how.from, framesPerSecond: how.framesPerSecond, rate: how.rate, until: how.until, loop: how.loop),
            reportShown: how.reportShown)
        try state.withLock {
            let overtaken = token < stoppedBefore || token < newestPlay
            // Taken in whatever comes of the play, so that a stop of it finds that it has come.
            newestPlay = max(newestPlay, token)
            let stopped = stoppedAhead.remove(token) != nil
            try refuseGone()
            if offScreen {
                throw PigeonError(
                    code: "preview-lost",
                    message: "the preview has no surface to play on until the app is back on the screen",
                    details: nil)
            }
            if !overtaken {
                newestToken = max(newestToken, token)
                // One its own stop came before ends the play it replaces too: the stop is of no play but its own.
                if let playing = play { end(playing, "a newer play replaced it") }
            }
            // The calls of one channel are answered on many threads, so a play can arrive after the stop or the play
            // that was asked after it. Its token says so, and it does not start.
            if overtaken || stopped {
                throw PigeonError(
                    code: "preview-play-ended", message: "the play was stopped or replaced before it started",
                    details: nil)
            }
            play = starting
            newest = starting
            // Dart takes this play's start for the end of the play before it, so what that one ended with is told first.
            starting.told = posted
            starting.drawnBefore = counts.drawn
            starting.takenBefore = texture.buffersTaken
            // Started under the lock, so that whatever ends the play finds the pacer it has to stop.
            starting.pacer = pacers.start { [weak self] micros in self?.onVsync(starting, micros) ?? false }
        }
        return try await starting.started.value()
    }

    /// Answers once the play of `token` has ended. One that is not the newest is over, and its answer waits for all the
    /// preview had posted by now, since the status it ended with may be on its way still.
    func playEnd(token: Int64) async throws -> Replied<Void> {
        let (asked, told) = try state.withLock { () -> (Play?, Int?) in
            try refuseEnded()
            return (newest?.token == token ? newest : nil, posted)
        }
        return try await asked?.ended.value() ?? Replied(result: .success(()), ticket: told)
    }

    /// Stops whatever play was asked before the stop, as `stopIf` does. `token` is higher than that of every request
    /// Dart made before the stop, and lower than that of every request made after it: a play asked after the stop can
    /// reach the preview before it, and is not the stop's to end.
    func stop(token: Int64) async throws -> Replied<PreviewAnswerMessage> {
        try await stopIf({ $0.token < token }, remembering: { stoppedBefore = max(stoppedBefore, token) })
    }

    /// Stops the play of `token` and no other, as `stopIf` does. It can reach the preview before that play does.
    func stopPlay(token: Int64) async throws -> Replied<PreviewAnswerMessage> {
        try await stopIf({ $0.token == token }, remembering: { if token > newestPlay { stoppedAhead.insert(token) } })
    }

    /// Ends the play under way where `isMeant` says that it is the stop's, waits for the frame being drawn where that is
    /// a frame of a play that is over, whatever ended it, and answers the last frame drawn. What the stop says of the
    /// plays still on their way is remembered first.
    private func stopIf(_ isMeant: (Play) -> Bool, remembering remember: () -> Void) async throws
        -> Replied<PreviewAnswerMessage>
    {
        let (stopped, drawing) = try state.withLock { () -> (Play?, Ask?) in
            try refuseEnded()
            remember()
            let stopped = play.flatMap { isMeant($0) ? $0 : nil }
            if let stopped { end(stopped, "it was stopped") }
            return (stopped, inFlight?.play?.over == true ? inFlight : nil)
        }
        try await drawing?.left.value()
        // It answers after what the play whose frame it waited for had told by then, or the play it ended where it waited
        // for none; one that did neither has nothing to wait for.
        return state.withLock { Replied(result: .success(answer(shown)), ticket: (drawing?.play ?? stopped)?.told) }
    }

    /// The last frame drawn, or no frame.
    func newestShown() throws -> PreviewAnswerMessage {
        try state.withLock {
            try refuseEnded()
            return answer(shown)
        }
    }

    /// Asks a texture of `size`, and answers the size in use from now on.
    func resize(_ size: PixelSize) throws -> PreviewSizeMessage {
        let target = try state.withLock { () -> PixelSize in
            try refuseEnded()
            asked = size
            let target = content.map { sizeInUse(asked: size, content: $0) } ?? size
            inUse = target
            // A texture nothing has drawn into yet is sized by its first draw, once the content's size is known.
            if let textureSize, textureSize != target {
                self.textureSize = target
                generation += 1
            }
            return target
        }
        redrawIfStale()
        return target.message
    }

    // MARK: the app leaving the screen and coming back (main thread)

    /// The app has left the screen: nothing is drawn until it is back, and a play ends.
    func leftScreen() {
        state.withLock {
            if ended { return }
            generation += 1
            offScreen = true
            // An engine that has ended is what the preview is told of, and leaving the screen has nothing to add to it.
            if !engineGone { tell(.lost, nil) }
            if let playing = play { end(playing, "the app left the screen") }
        }
        trace(id, "the app left the screen")
    }

    /// The app is coming back: what waits is drawn, or what the texture held is drawn again.
    func backOnScreen() {
        state.withLock {
            if ended { return }
            offScreen = false
            // A preview that has drawn nothing has nothing to draw again: it is as it was made.
            if last == nil && waiting == nil && inFlight == nil && !engineGone { tell(.starting, nil) }
        }
        trace(id, "the app is back on the screen")
        redrawIfStale()
    }

    // MARK: the end

    /// The engine this preview draws from has ended: nothing more can be drawn.
    func engineEnded() {
        state.withLock {
            if ended || engineGone { return }
            engineGone = true
            tell(.unavailable, nil)
            if let playing = play { end(playing, "the engine has ended") }
            if let ask = waiting { leave(ask, notStarted(engineHandle)) }
            waiting = nil
        }
    }

    /// Ends the preview: nothing is drawn or told from here on. `release`, on the main thread, lets the texture go.
    func close() {
        state.withLock {
            if ended { return }
            ended = true
            generation += 1
            if let playing = play { end(playing, "the preview has ended") }
            if let ask = waiting { leave(ask, nil) }
            waiting = nil
        }
        events.forget(id)
    }

    /// Lets the texture go. Called on the main thread, once, after `close`. No frame is announced after it: a
    /// frame's announcement is handed to the main thread under the lock `close` takes, so every one of them is in the
    /// main thread's queue before this is.
    func release() {
        textures.unregister(textureId)
    }

    /// The engine's own preview this preview's feed draws through, which its end may have to let go of; nil for the
    /// frame feed.
    var engineGpu: GpuPreview? { feed.engineGpu }

    /// Waits for the draw that was under way as the preview ended, if any, to leave it: after that nothing of this
    /// preview reaches the engine, since an ended preview begins no draw. Called after `close`.
    func drawEnded() async {
        let drawing = state.withLock { inFlight?.left }
        _ = try? await drawing?.value()
    }

    // MARK: requests

    private func submit(_ ask: Ask) {
        if state.withLock({ queue(ask) }) { draw(from: ask) }
    }

    /// Takes `ask` in, and answers whether it is to be drawn now: otherwise it waits, or is replaced or answered.
    /// Called under `state`.
    private func queue(_ ask: Ask) -> Bool {
        if ended {
            leave(ask, nil)
            return false
        }
        if engineGone {
            leave(ask, notStarted(engineHandle))
            return false
        }
        if ask.play == nil {
            // A request that arrives after a newer one was overtaken on the way: the newer one stands.
            if ask.token < newestToken {
                replace(ask)
                return false
            }
            newestToken = ask.token
        }
        if inFlight != nil || offScreen {
            if let overtaken = waiting { replace(overtaken) }
            waiting = ask
            return false
        }
        inFlight = ask
        return true
    }

    /// The wait for a free buffer is over: the picture a full pool dropped is asked for again, which asks the pool
    /// first. A wait holds the waiting only while nothing newer has posted one: an older callback finds a newer drop
    /// owns the waiting and leaves the pool to that drop's own wait, so the pool is polled once per drop alone.
    private func bufferWaited(_ wait: Int) {
        let ours = state.withLock { () -> Bool in
            guard wait == bufferWait else { return false }
            redrawDroppedAt = -1
            return true
        }
        if ours { redrawIfStale() }
    }

    /// Draws what waits, or what the texture held if it has changed since, when nothing is being drawn.
    private func redrawIfStale() {
        let ask = state.withLock { () -> Ask? in
            if inFlight != nil { return nil }
            inFlight = next()
            return inFlight
        }
        if let ask { draw(from: ask) }
    }

    /// What to draw next: the request that waits, or the texture's own picture when it is no longer what it shows.
    /// Called under `state`.
    private func next() -> Ask? {
        if ended || engineGone || offScreen { return nil }
        if let ask = waiting {
            waiting = nil
            return ask
        }
        // A picture the pool had no buffer for waits out `bufferWaitMillis`, and is not asked for in the meantime.
        let waiting = redrawFailedAt == generation || redrawDroppedAt == generation
        return drawnGeneration != generation && !waiting ? last?.again() : nil
    }

    /// Draws `first` and whatever follows it, in a task that is on no actor.
    private func draw(from first: Ask) {
        draws { [self] in
            var ask: Ask? = first
            while let drawing = ask {
                let outcome: Outcome
                let seen = state.withLock { generation }
                do { outcome = try await draw(drawing) } catch { outcome = .failed(error, seen: seen) }
                ask = settle(drawing, outcome)
            }
        }
    }

    private func draw(_ ask: Ask) async throws -> Outcome {
        let began = now()
        // A draw begins a moment after it was chosen, on another thread: read with whether the app is on the screen,
        // under the lock leaving it moves the generation under, so one that begins once the app has left draws
        // nothing and waits for its return, where it would otherwise take the moved generation for its own. The app can
        // have left and come back by then, which only a play's frame must not outlive: its play is over.
        let begun = state.withLock {
            offScreen || ended || engineGone || ask.play?.over == true ? nil : (generation, asked)
        }
        guard let begun else { return .skipped }
        let (seen, fitting) = begun
        // A picture drawn again goes into the texture's own size, which is known, so the pool is asked before the engine:
        // while Flutter holds every buffer, nothing is rendered for a picture that has nowhere to go.
        var spare: (buffer: CVPixelBuffer, size: PixelSize)?
        if ask.isRedraw, let size = state.withLock({ textureSize }) {
            guard let buffer = try buffers.take(size) else { return .dropped(generation: seen) }
            spare = (buffer, size)
        }
        let request = try await requests.previewParams(
            source: ask.source, seconds: ask.seconds, width: fitting.width, height: fitting.height, turn: Self.turn)
        // A side past a texture's own limit would be past a whole number's too once it is multiplied to fit it.
        let sides = 1...Int(Int32.max)
        guard sides.contains(request.contentWidth), sides.contains(request.contentHeight) else {
            let words =
                "the plugin answered a preview's content as \(request.contentWidth) x \(request.contentHeight) pixels"
            throw PigeonError(code: "internal", message: words, details: ["detail": words])
        }
        let content = PixelSize(width: request.contentWidth, height: request.contentHeight)
        let target = sizeInUse(asked: fitting, content: content)
        // The content's size sets the size in use before the frame is drawn.
        let holding = state.withLock { () -> Int? in
            // A request built for a size that is no longer asked is drawn again for the one that is.
            if generation != seen || asked != fitting { return nil }
            self.content = content
            if textureSize != target {
                textureSize = target
                generation += 1
            }
            if inUse != target {
                inUse = target
                if !ended { post(event(size: target.message), serving: ask) }
            }
            return generation
        }
        guard let holding else { return .skipped }
        let spared = spare.flatMap { $0.size == target ? $0.buffer : nil }
        // Read again by the feed in the step that asks the engine, so a draw the preview's end, the app leaving or a new
        // size overtook asks nothing of it.
        let current: DrawCurrent = { [self] in state.withLock { isCurrent(holding) } }
        let filled: FilledBuffer?
        do {
            filled = try await feed.fill(request.params, size: target, spare: spared, from: buffers, current: current)
        } catch is DrawNoLongerCurrent {
            return .skipped
        } catch {
            throw FeedFailure(failure: error, holding: holding)
        }
        guard let filled else { return .dropped(generation: holding) }
        // What the present comes to is decided in one step, from the state as it is now: a draw no longer current is
        // drawn again, or settled, as a skipped one is, whether the engine drew its frame or not. A frame shown goes
        // into the texture with the feed that drew it; one the engine drew none of puts nothing there.
        let stands = state.withLock { () -> Bool in
            guard isCurrent(holding) else { return false }
            if filled.shown {
                texture.set(filled.buffer)
                drewBy = filled.by
                // Flutter takes a new frame's announcement on the platform thread alone. It is handed over here, under
                // the lock, so that it is in that thread's queue before anything that ends the preview can be.
                main(0) { [textures, textureId] in textures.frameAvailable(textureId) }
            }
            return true
        }
        guard stands else { return .skipped }
        let presented = now()
        return .drawn(
            presentedMicros: presented, renderMillis: Double(presented - began) / 1000, generation: holding,
            shown: filled.shown)
    }

    /// Whether a draw fitted to `holding` may still ask the engine or put a frame in the texture: the preview has not
    /// ended, the app is on the screen, the engine has not ended, and nothing moved the generation. Called under
    /// `state`.
    private func isCurrent(_ holding: Int) -> Bool {
        !ended && !offScreen && !engineGone && generation == holding
    }

    /// Takes `outcome` as what became of `ask`, and answers what to draw next.
    private func settle(_ ask: Ask, _ outcome: Outcome) -> Ask? {
        state.withLock {
            switch outcome {
            case .drawn(let presentedMicros, let renderMillis, let generation, let shown):
                drew(ask, presentedMicros, renderMillis, generation, shown: shown)
            case .skipped:
                undrawn(ask)
            case .dropped(let generation):
                // Counted with the requests that were replaced when somebody asked for it: the frame was not drawn.
                // A frame of a play under way is chosen again at the next vsync, as one the engine was too busy for:
                // nothing of it reached the preview, and the next choice is this frame while the play stays here.
                if let playing = ask.play, !playing.over { skipUndrawn(ask, playing) }
                replace(ask)
                if ask.isRedraw {
                    // Nothing asked for this picture, so it waits for Flutter to let a buffer go and asks the pool
                    // again, never the engine, until one is free. The pool's own notice of a free buffer is not posted
                    // in the iOS simulator, where the tests run, so the wait is a poll of the pool alone.
                    redrawDroppedAt = generation
                    bufferWait += 1
                    let waited = bufferWait
                    main(Self.bufferWaitMillis) { [weak self] in self?.bufferWaited(waited) }
                }
            case .failed(let failure, let seen):
                failed(ask, failure, seen)
            }
            inFlight = next()
            return inFlight
        }
    }

    /// Nothing of `ask` landed. It waits to be drawn again, at the new size, when the app is back or when a long job
    /// lets the engine draw, unless the preview, its play or its engine has ended, or a newer request waits. Called
    /// under `state`.
    private func undrawn(_ ask: Ask) {
        // A frame of a play that has ended has its `stop` waiting for it, and the app may never come back.
        if ended || ask.play?.over == true {
            leave(ask, nil)
        } else if engineGone {
            // The engine ended under the draw, which asks nothing of it again.
            leave(ask, notStarted(engineHandle))
        } else if waiting == nil {
            waiting = ask
        } else {
            replace(ask)
        }
    }

    private func drew(
        _ ask: Ask, _ presentedMicros: Int64, _ renderMillis: Double, _ generation: Int, shown isShown: Bool
    ) {
        let playing = ask.play
        // A frame the texture took is the preview's newest report: the one kept, the event posted, and the answer of
        // the request it names. A frame the engine drew none of is no one's report: the picture still shown keeps its
        // own, and its request answers with no frame, though it is the picture drawn again.
        var report: PreviewShownMessage?
        if isShown {
            let late =
                playing.map {
                    Double(presentedMicros - ask.chosenAtMicros)
                        > max($0.clock.periodMicros, Double($0.vsyncPeriodMicros))
                } ?? false
            counts.drew(atMicros: presentedMicros, millis: renderMillis, isLate: late)
            report = PreviewShownMessage(
                token: ask.token, seconds: ask.seconds, presentedMicros: presentedMicros, drawn: counts.drawn)
            shown = report
        } else if ask.answer != nil || ask.play != nil {
            // The engine drew none of the frame: it is counted with the frames that did not arrive. What nobody asked
            // for, a redraw, is not counted, as `replace` leaves it uncounted too.
            counts.replacedOne()
        }
        last = ask
        drawnGeneration = generation
        if !ended {
            // Only a frame the texture took makes the preview ready, and clears a failure: one the engine drew none of
            // leaves the texture, and so the status, as they were. Nor does a frame that landed just as the app left.
            if isShown && !offScreen && !engineGone { tell(.ready, nil, serving: ask) }
            // The answer of `stop` is final: a frame of a play that has ended is told to nobody.
            if let report, playing.map({ $0.reportShown && !$0.over }) ?? true {
                post(event(shown: report), serving: ask)
            }
            statsChanged(serving: ask)
        }
        if let playing, !playing.started.isGiven {
            let start = PreviewStartMessage(
                startMicros: playing.startMicros ?? ask.chosenAtMicros, released: released(playing.token))
            playing.started.give(.success(Replied(result: .success(start), ticket: playing.told)))
        }
        ask.answer?.give(.success(Replied(result: .success(answer(report, asked: ask.token)), ticket: ask.told)))
        ask.left.give(.success(()))
    }

    private func failed(_ ask: Ask, _ thrown: any Error, _ seen: Int) {
        let fromFeed = (thrown as? FeedFailure)?.failure
        let failure = fromFeed ?? thrown
        if case .Busy? = failure as? CraftError { return passOver(ask) }
        // A picture drawn again is refused at the generation it was fitted to, or, failing before that, began at.
        let attempted = (thrown as? FeedFailure)?.holding ?? seen
        let error = crossing(failure)
        // A buffer that cannot be had, or drawn into, changes the state, as does a present the feed says loses it; a
        // failure to build the request is never a loss. A request the engine refuses fails by itself, which is all a
        // `show` has to say; a play that was under way has no call left to fail, so the refusal that ended it is the
        // status's error, and the next frame shown clears it.
        let lost = failure is PreviewBufferFailure || fromFeed.map(feed.loses) == true
        if lost && !ended && !engineGone { tell(.lost, error, serving: ask) }
        if let playing = ask.play {
            let ongoing = playing.started.isGiven && !playing.over
            if ongoing && !lost && !ended && !engineGone && !offScreen { told(error, serving: ask) }
            end(playing, "a frame of it could not be drawn: \(error.message ?? error.code)", error)
        }
        if ask.isRedraw {
            // Drawn again only when the surface changes again, never at once: an engine that keeps refusing would
            // otherwise be asked for the same picture as fast as it can refuse.
            redrawFailedAt = attempted
            // Nobody asked for this picture, so the status is the one place its refusal can be told, as a play's is,
            // and the next frame shown clears it.
            if !lost && !ended && !engineGone && !offScreen { told(error, serving: ask) }
            trace(id, "the texture's picture could not be drawn again: \(error.message ?? error.code)")
        }
        leave(ask, ended ? nil : error)
    }

    /// The engine ran nothing of `ask`, because a long job held it. A frame of a play is skipped, and the play goes on:
    /// the pacer's next vsync chooses the frame its clock has come to, which is this one again where the play has
    /// chosen none since. Anything else waits to be asked again, unless a newer request does, and is next at once: the
    /// engine refuses each ask at the job's next report, which is what paces them. Called under `state`.
    private func passOver(_ ask: Ask) {
        guard let playing = ask.play, !playing.over else { return undrawn(ask) }
        skipUndrawn(ask, playing)
        replace(ask)
    }

    /// Lets the pacer choose `ask`'s frame again: nothing of it reached the preview, so nothing stands between it and
    /// the next request, which is this frame while the play's clock has not moved on. Called under `state`.
    private func skipUndrawn(_ ask: Ask, _ playing: Play) {
        if playing.lastFrame.map(playing.clock.seconds(of:)) == ask.seconds { playing.lastFrame = nil }
    }

    /// Tells `error` as the status's, keeping the state the preview has, for `serving`: only a frame shown makes a
    /// preview ready, so a refusal leaves a lost preview lost and a ready one ready, each with the refusal to say why.
    /// Called under `state`.
    private func told(_ error: PigeonError, serving: Ask) {
        tell(status.state, error, serving: serving)
    }

    /// Completes `ask` as left undrawn: failed with `error`, or replaced when there is none.
    private func leave(_ ask: Ask, _ error: PigeonError?) {
        // An answer is made only for a call that waits for it: making one hands over the tokens the preview let go of,
        // and one nobody is given would hand them to nobody.
        ask.answer?.give(
            .success(
                Replied(result: error.map { .failure($0) } ?? .success(answer(nil, asked: ask.token)), ticket: ask.told)
            ))
        if let playing = ask.play { refuse(playing) }
        ask.left.give(.success(()))
    }

    /// What a call is answered with: `frame`, where it has one, and what `released(_:)` lets go of. Called under
    /// `state`.
    private func answer(_ frame: PreviewShownMessage?, asked: Int64? = nil) -> PreviewAnswerMessage {
        PreviewAnswerMessage(shown: frame, released: released(asked))
    }

    /// The requests let go of, as the bridge's `PreviewAnswerMessage` defines them: `asked`, the token of the call
    /// answered where it has one, is handed over first, so a refused call's never is; then every token handed over
    /// that is no longer `shown`, `last`, `play`, `inFlight` or `waiting` is let go of. Called under `state`.
    private func released(_ asked: Int64?) -> [Int64] {
        if let asked { handed.insert(asked) }
        let held = Set([shown?.token, last?.token, play?.token, inFlight?.token, waiting?.token].compactMap { $0 })
        let released = handed.subtracting(held).sorted()
        handed.subtract(released)
        return released
    }

    /// `ask` was overtaken before it was drawn. What nobody asked, a redraw, is not counted.
    private func replace(_ ask: Ask) {
        if ask.answer != nil || ask.play != nil {
            counts.replacedOne()
            statsChanged(serving: ask)
        }
        leave(ask, nil)
    }

    // MARK: a play

    /// Tells `playing` of the vsync at `micros`, on the pacer's thread, and answers whether it wants the next.
    private func onVsync(_ playing: Play, _ micros: Int64) -> Bool {
        let (ask, more) = state.withLock { () -> (Ask?, Bool) in
            if playing.over { return (nil, false) }
            let start = playing.startMicros ?? micros
            playing.startMicros = start
            if let before = playing.lastVsyncMicros {
                playing.vsyncPeriodMicros = micros - before
                playing.longestGapMicros = max(playing.longestGapMicros, micros - before)
            }
            playing.lastVsyncMicros = micros
            let frame = playing.clock.frame(atMicros: micros - start)
            if frame == playing.lastFrame { return (nil, wantsMore(playing, frame)) }
            playing.lastFrame = frame
            // Chosen and queued under one hold of the lock: a play that ends between the two would have its frame take
            // the place of a request that waits.
            let chosen = Ask(
                token: playing.token, source: playing.source, seconds: playing.clock.seconds(of: frame), play: playing,
                chosenAtMicros: micros)
            return (queue(chosen) ? chosen : nil, wantsMore(playing, frame))
        }
        if let ask { draw(from: ask) }
        return more
    }

    /// Whether `playing` wants the vsync after one that shows `frame`. One that has reached an end it stays at has
    /// nothing more to choose once its frame there has left the preview: until then the engine may refuse that frame as
    /// busy, and it is chosen again. Called under `state`.
    private func wantsMore(_ playing: Play, _ frame: Int64) -> Bool {
        !playing.clock.stays(at: frame) || inFlight?.play === playing || waiting?.play === playing
    }

    /// Ends `playing` for `why`: its pacer stops, the frame of it that waits is dropped, and Dart is answered that it has
    /// ended, after what the preview was told of it, which comes before this. Called under `state`.
    private func end(_ playing: Play, _ why: String, _ error: PigeonError? = nil) {
        if playing.over { return }
        playing.over = true
        playing.pacer?.stop()
        // The pacer holds what it tells, which is this play: let go, the two are freed together.
        playing.pacer = nil
        if play === playing { play = nil }
        if let ask = waiting, ask.play === playing {
            waiting = nil
            leave(ask, nil)
        }
        if !playing.started.isGiven {
            playing.refusal =
                error
                ?? PigeonError(
                    code: "preview-play-ended", message: "the play ended before its first frame was drawn: \(why)",
                    details: nil)
            // A frame of it that is being drawn may still land, and start it: it is refused once that frame has left.
            if inFlight?.play !== playing { refuse(playing) }
        }
        playing.ended.give(.success(Replied(result: .success(()), ticket: posted)))
        trace(
            id,
            "a play ended (\(why)): it put \(counts.drawn - playing.drawnBefore) frames into the texture, Flutter took up "
                + "\(texture.buffersTaken - playing.takenBefore) buffers meanwhile, and the longest gap between its vsyncs was "
                + "\(Double(playing.longestGapMicros) / 1000) ms")
    }

    /// Refuses `playing` if it has ended before its first frame was taken. Called under `state`.
    private func refuse(_ playing: Play) {
        if let refusal = playing.refusal {
            playing.started.give(.success(Replied(result: .failure(refusal), ticket: playing.told)))
        }
    }

    // MARK: what Dart is told

    private func event(
        status: PreviewStatusMessage? = nil, shown: PreviewShownMessage? = nil, stats: PreviewStatsMessage? = nil,
        size: PreviewSizeMessage? = nil
    ) -> PreviewEventMessage {
        PreviewEventMessage(preview: id, status: status, shown: shown, stats: stats, size: size)
    }

    /// Hands `event` to the sender, the one way this preview tells Dart anything, and keeps the ticket of the send that
    /// carries it on `serving`, the request whose draw told it, and on that request's play; which answers wait on it is
    /// `PreviewHost.answered`'s rule. Called under `state`, where every answer is given too, so no report is posted
    /// between an answer and the ticket it is given with; a later post never has a lower ticket, so the one kept last
    /// is the highest.
    private func post(_ event: PreviewEventMessage, serving: Ask?) {
        let ticket = events.post(event)
        posted = ticket
        serving?.told = ticket
        serving?.play?.told = ticket
    }

    /// Sets the status and tells Dart when it changed, for `serving` where a request's draw is what changed it.
    private func tell(_ to: PreviewStateMessage, _ error: PigeonError?, serving: Ask? = nil) {
        let next = PreviewStatusMessage(state: to, failure: error.map(previewFailure), feed: drewBy)
        if next == status { return }
        status = next
        post(event(status: next), serving: serving)
    }

    /// Tells Dart the statistics at most once a second: at once when a second has passed since the last time, for the
    /// request `serving` whose draw changed them, and otherwise when it has, for no request, which is also what tells
    /// them once drawing has stopped. Called under `state`.
    private func statsChanged(serving: Ask?) {
        if statsWaiting { return }
        let wait = statsSentAtMicros.map { max(0, $0 + 1_000_000 - now()) } ?? 0
        if wait == 0 {
            sendStats(serving: serving)
            return
        }
        statsWaiting = true
        main((wait + 999) / 1000) { [self] in
            state.withLock {
                statsWaiting = false
                if !ended { sendStats(serving: nil) }
            }
        }
    }

    private func sendStats(serving: Ask?) {
        let at = now()
        statsSentAtMicros = at
        post(event(stats: counts.message(nowMicros: at)), serving: serving)
    }

    private func refuseEnded() throws {
        if ended { throw unknownPreview(id) }
    }

    private func refuseGone() throws {
        try refuseEnded()
        if engineGone { throw notStarted(engineHandle) }
    }
}

extension PixelSize {
    fileprivate var message: PreviewSizeMessage { PreviewSizeMessage(width: Int64(width), height: Int64(height)) }
}

/// The failure as a status carries it: the parts of the report a refused call crosses with.
func previewFailure(_ error: PigeonError) -> PreviewFailureMessage {
    let parts = error.details as? [String: Any]
    return PreviewFailureMessage(
        kind: error.code, message: error.message ?? error.code, detail: parts?["detail"] as? String,
        command: parts?["command"] as? String, step: (parts?["step"] as? NSNumber)?.int64Value,
        reason: parts?["reason"] as? String)
}

/// The refusal of a call that names a preview this host does not hold: one that ended, or was never made.
func unknownPreview(_ id: Int64) -> PigeonError {
    PigeonError(code: "unknown-preview", message: "no preview is held under id \(id)", details: nil)
}

/// What a preview call comes to, its answer or its refusal, with the ticket of the last report posted for its request
/// by then, or nil where it had posted none: both are fixed as the call is given its answer, under the preview's lock,
/// and `PreviewHost.answered` waits on the ticket before the outcome reaches Dart.
struct Replied<Value: Sendable>: Sendable {
    let result: Result<Value, any Error>
    let ticket: Int?
}

/// The refusal of a call that names an engine this host does not hold: one that has ended, or never started.
func notStarted(_ handle: Int64) -> PigeonError {
    PigeonError(code: "not-started", message: "no engine is running under handle \(handle)", details: nil)
}
