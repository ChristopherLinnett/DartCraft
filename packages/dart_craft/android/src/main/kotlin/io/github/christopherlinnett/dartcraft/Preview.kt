package io.github.christopherlinnett.dartcraft

import io.github.christopherlinnett.craftbridge.core.BusyException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicInteger

/**
 * One preview: a texture, the feed that fills it, and what Dart asked to see in it.
 *
 * **Requests** are drawn one at a time, the newest wins: a request that comes while another is drawing waits, a
 * newer one replaces the one waiting, and nothing ever replaces the one being drawn.
 *
 * **A long job** of the engine's, such as an export, holds no call of a preview: each call a draw makes asks not to
 * wait behind it, and is refused as busy. Whatever was asked for is then asked again, or the newest that came meanwhile
 * in its place, so it is drawn once the job has ended, and a stop or an end asked during the job finds no draw that
 * waits it out. Two calls of a draw wait behind it all the same: a plugin's request that is asked in order, and the
 * frame feed's `frame`, which takes no turn, asked just before the job began, or during it where the plugin's request
 * asked the engine nothing.
 *
 * **The generation** guards the surface. The platform taking the surface, a new size and the end of the preview
 * each move it on, and a newer request never does. A draw reads it before it renders and writes only if it has not
 * moved, so a render that lost a race with any of the three never lands on a newer surface. What it skipped is
 * drawn again: at the new size, or when the platform hands the surface back.
 *
 * **A play** is paced by a pacer on a thread of its own, which counts composition frames from the vsync at which
 * it chose the first. It ends when the surface is taken, when it is stopped, when a frame of it cannot be drawn
 * and when the preview ends, and never starts again by itself. A frame the engine refuses as busy, behind a long job,
 * is no such failure: it is skipped, and the play and its clock go on.
 *
 * Everything is told to Dart through [post], the newest of each kind, and each call's answer is its own reply, which
 * [PreviewHost.answered] holds until what was told for its request has been sent.
 */
@Suppress("LongParameterList", "TooManyFunctions")
internal class Preview(
    val id: Long,
    val engineHandle: Long,
    private val requests: PreviewRequests,
    private val surface: PreviewSurface,
    private val feed: PreviewFeed,
    asked: PixelSize,
    private val events: PreviewEventSender,
    private val main: MainThread,
    private val pacers: Pacers,
    private val scope: CoroutineScope,
    private val now: () -> Long,
    private val trace: PreviewTrace,
) : PreviewSurface.Callback {
    /** One thing to draw: a `show`, a frame a play chose, or what the texture held, drawn again. */
    private class Ask(
        val token: Long,
        val source: ByteArray,
        val seconds: Double,
        /**
         * Completed with the answer of [answer], whose frame is what was drawn or null when nothing was, or with the
         * refusal, each with the ticket it was completed with; a play's frames and a redraw have none.
         */
        val answer: CompletableDeferred<Replied<PreviewAnswerMessage>>? = null,
        val play: Play? = null,
        /** The vsync a play chose this frame at, in microseconds. */
        val chosenAtMicros: Long = 0,
    ) {
        /** Completed when the request has left the preview, drawn or not. */
        val left = CompletableDeferred<Unit>()

        /** The ticket of the last report posted for this request; null while it has posted none. Guarded by [state]. */
        var told: Long? = null

        /** The same picture, asked by nobody: what a new size and a surface handed back draw. */
        fun again() = Ask(token, source, seconds)

        /** Whether nobody asked for this, as [again] makes it: no call waits for its answer, and it is no play's frame. */
        val isRedraw get() = answer == null && play == null
    }

    private class Play(
        val token: Long,
        val source: ByteArray,
        val clock: PlayClock,
        val reportShown: Boolean,
    ) {
        /**
         * Completed, with the answer of [released] beside the vsync the play started at, when its first frame is taken,
         * shown or not, or with the refusal once it has ended with none taken; either with the ticket it was completed
         * with.
         */
        val started = CompletableDeferred<Replied<PreviewStartMessage>>()

        /** Completed as the play ends, whatever ends it, with the ticket of the last report the preview had posted. */
        val ended = CompletableDeferred<Replied<Unit>>()

        /** What the play is refused with, set when it ends before its first frame is taken. */
        var refusal: FlutterError? = null
        var pacer: Pacer? = null
        var startMicros: Long? = null
        var lastVsyncMicros: Long? = null
        var vsyncPeriodMicros = 0L
        var lastFrame: Long? = null
        var over = false

        /**
         * The ticket of the last report posted for any frame of this play, or for anything before it was taken; null
         * while there is none. Guarded by [state].
         */
        var told: Long? = null

        /** What the preview had drawn when the play began, and the longest its pacer went between two vsyncs. */
        var drawnBefore = 0L
        var longestGapMicros = 0L
    }

    private sealed interface Outcome {
        class Drawn(
            val presentedMicros: Long,
            val renderMillis: Double,
            val generation: Int,
            /** False when the surface did not show the frame that went into it: a GPU present can render one onto a surface that takes nothing of it. */
            val shown: Boolean,
        ) : Outcome

        /** The surface was taken, resized or let go before the write: nothing landed. */
        object Skipped : Outcome

        class Failed(
            val failure: Throwable,
            /** The generation the draw began at. */
            val seen: Int,
        ) : Outcome
    }

    /** Moves on at a cleanup, a new size and the end, and never for a newer request. */
    private val generation = AtomicInteger()

    /** What the surface was last sized to; null until the first draw. Guarded by the feed's lock. */
    private var surfaceSize: PixelSize? = null

    /** Guards everything below. Never taken before the feed's lock by a thread that holds it. */
    private val state = Any()
    private var asked = asked
    private var inUse = asked
    private var content: PixelSize? = null
    private var status = PreviewStatusMessage(PreviewStateMessage.STARTING, null)

    /** The feed that drew the last frame shown, which the status names; null until one is shown. */
    private var drewBy: PreviewFeedMessage? = null
    private var surfaceGone = false
    private var returned = false

    /** When the cleanup that took the surface returned, and how many writes have begun since: none should. */
    private var goneSinceMicros: Long? = null
    private var writesWhileGone = 0
    private var ended = false
    private var engineGone = false
    private var inFlight: Ask? = null
    private var waiting: Ask? = null
    /** The last request taken, shown or not: the picture a new size or a surface handed back draws again. */
    private var last: Ask? = null

    /** The tokens of the calls this preview has answered that no answer has named let go of yet: see [released]. */
    private val handed = sortedSetOf<Long>()
    private var drawnGeneration = -1

    /** The generation at which the texture's picture was last drawn again and the engine refused it; -1 before. */
    private var redrawFailedAt = -1
    private var shown: PreviewShownMessage? = null
    private var play: Play? = null

    /** The newest play taken, over or not: Dart asks for its end once its start is answered, by when it may be over. */
    private var newest: Play? = null

    /** The ticket of the last report posted, for whatever; null while none has been. */
    private var posted: Long? = null

    /**
     * The highest token a request came with, the highest a play came with, and the one the last stop of whatever plays
     * came with: Dart numbers what it asks of a preview in the order it asks.
     */
    private var newestToken = -1L
    private var newestPlay = -1L
    private var stoppedBefore = -1L

    /** The plays whose own stop came first: each is on its way, and leaves this as it comes. */
    private val stoppedAhead = mutableSetOf<Long>()
    private val counts = PreviewCounts()
    private var statsSentAtMicros: Long? = null
    private var statsWaiting = false

    /** The preview as Dart is first told of it. */
    val message: PreviewMessage
        get() = PreviewMessage(id, surface.textureId, feed.kind, synchronized(state) { inUse }.message())

    /**
     * Has the engine decide [offered], the feed this preview was made with, before Dart is told of the preview. The
     * preview watches its surface by then, as at a draw, so one the platform takes meanwhile is known to have gone.
     * One it took before the engine is asked is not offered: the first draw asks, once the surface is back.
     */
    suspend fun decide(offered: OfferedFeed) {
        // Read with the surface's state, as a draw reads it: after a cleanup the moved generation would pass for current.
        val seen = synchronized(state) { if (surfaceGone) null else generation.get() } ?: return
        offered.decide { generation.get() == seen }
        // The cleanup may not have waited the attach out, and no draw follows here to let its slot go.
        if (generation.get() != seen) offered.settle(SETTLE_MILLIS)
    }

    // ---- what Dart asks

    /**
     * Draws [source] at [seconds], and answers what was drawn, or no frame when a newer request replaced it or the
     * surface showed nothing of it.
     */
    suspend fun show(
        token: Long,
        source: ByteArray,
        seconds: Double,
    ): Replied<PreviewAnswerMessage> {
        val answer = CompletableDeferred<Replied<PreviewAnswerMessage>>()
        submit(Ask(token, source, seconds, answer))
        return answer.await()
    }

    /**
     * Plays [source] as [how] says, and answers the vsync it started at once its first frame is taken, shown or not, or
     * its refusal: see [Play.started].
     */
    suspend fun play(
        token: Long,
        source: ByteArray,
        how: PreviewPlayMessage,
    ): Replied<PreviewStartMessage> {
        val starting = Play(token, source, PlayClock(how.from, how.framesPerSecond, how.rate, how.until, how.loop), how.reportShown)
        synchronized(state) {
            val overtaken = token < stoppedBefore || token < newestPlay
            // Taken in whatever comes of the play, so that a stop of it finds that it has come.
            newestPlay = maxOf(newestPlay, token)
            val stopped = stoppedAhead.remove(token)
            refuseGone()
            if (surfaceGone) {
                throw FlutterError("preview-lost", "the preview has no surface to play on until the app is back on the screen", null)
            }
            if (!overtaken) {
                newestToken = maxOf(newestToken, token)
                // One its own stop came before ends the play it replaces too: the stop is of no play but its own.
                play?.let { end(it, "a newer play replaced it") }
            }
            // The calls of one channel are answered on many threads, so a play can arrive after the stop or the
            // play that was asked after it. Its token says so, and it does not start.
            if (overtaken || stopped) {
                throw FlutterError("preview-play-ended", "the play was stopped or replaced before it started", null)
            }
            play = starting
            newest = starting
            // Dart takes this play's start for the end of the play before it, so what that one ended with is told first.
            starting.told = posted
            starting.drawnBefore = counts.drawn
            // Started under the lock, so that whatever ends the play finds the pacer it has to stop.
            starting.pacer = pacers.start { micros -> onVsync(starting, micros) }
        }
        return starting.started.await()
    }

    /**
     * Answers once the play of [token] has ended. One that is not the newest is over, and its answer waits for all the
     * preview had posted by now, since the status it ended with may be on its way still.
     */
    suspend fun playEnd(token: Long): Replied<Unit> {
        val (asked, told) =
            synchronized(state) {
                refuseEnded()
                newest?.takeIf { it.token == token } to posted
            }
        return asked?.ended?.await() ?: Replied(Result.success(Unit), told)
    }

    /**
     * Stops whatever play was asked before the stop, as [stopIf] does. [token] is higher than that of every request Dart
     * made before the stop, and lower than that of every request made after it: a play asked after the stop can reach
     * the preview before it, and is not the stop's to end.
     */
    suspend fun stop(token: Long): Replied<PreviewAnswerMessage> =
        stopIf({ stoppedBefore = maxOf(stoppedBefore, token) }) { it.token < token }

    /** Stops the play of [token] and no other, as [stopIf] does. It can reach the preview before that play does. */
    suspend fun stopPlay(token: Long): Replied<PreviewAnswerMessage> =
        stopIf({ if (token > newestPlay) stoppedAhead += token }) { it.token == token }

    /**
     * Ends the play under way where [isMeant] says that it is the stop's, waits for the frame being drawn where that is a
     * frame of a play that is over, whatever ended it, and answers the last frame drawn. What the stop says of the plays
     * still on their way is [remember]ed first.
     */
    private suspend fun stopIf(
        remember: () -> Unit,
        isMeant: (Play) -> Boolean,
    ): Replied<PreviewAnswerMessage> {
        val (stopped, drawing) =
            synchronized(state) {
                refuseEnded()
                remember()
                val stopped = play?.takeIf(isMeant)?.also { end(it, "it was stopped") }
                stopped to inFlight?.takeIf { it.play?.over == true }
            }
        drawing?.left?.await()
        // It answers after what the play whose frame it waited for had told by then, or the play it ended where it waited
        // for none; one that did neither has nothing to wait for.
        return synchronized(state) { Replied(Result.success(answer(shown)), (drawing?.play ?: stopped)?.told) }
    }

    /** The last frame drawn, or no frame. */
    fun shown(): PreviewAnswerMessage =
        synchronized(state) {
            refuseEnded()
            answer(shown)
        }

    /** Asks a texture of [size], and answers the size in use from now on. */
    fun resize(size: PixelSize): PreviewSizeMessage {
        val target =
            feed.locked {
                val target =
                    synchronized(state) {
                        refuseEnded()
                        asked = size
                        (content?.let { sizeInUse(size, it) } ?: size).also { inUse = it }
                    }
                // A surface nothing has drawn into yet is sized by its first draw, once the content's size is known.
                if (surfaceSize != null && surfaceSize != target) {
                    size(target)
                    generation.incrementAndGet()
                }
                target
            }
        redrawIfStale()
        return target.message()
    }

    // ---- what the platform does to the surface (main thread)

    override fun onSurfaceCleanup() {
        val began = now()
        synchronized(state) {
            // Moved under the lock the surface's state is read under: a draw that begins after this finds the surface
            // gone, and one that began before finds the generation moved when it comes to write.
            generation.incrementAndGet()
            if (ended) return
            surfaceGone = true
            // An engine that has ended is what the preview is told of, and the surface has nothing to add to it.
            if (!engineGone) tell(PreviewStateMessage.LOST, null)
            play?.let { end(it, "the platform took the surface") }
        }
        // A write under way finishes, and every later one finds the generation moved. This is the main thread, so the
        // wait is cut short whatever holds the surface, and whatever the engine is doing.
        val free = feed.settle(SETTLE_MILLIS)
        val returning = now()
        synchronized(state) { if (goneSinceMicros == null) goneSinceMicros = returning }
        trace.note(id, "cleanup waited ${(returning - began) / MICROS_IN_A_MILLI} ms for a write${if (free) "" else ", and gave up"}")
    }

    override fun onSurfaceAvailable() {
        synchronized(state) {
            if (ended) return
            surfaceGone = false
            returned = true
            trace.note(id, "the surface is back: $writesWhileGone writes began while it was gone")
            goneSinceMicros = null
            writesWhileGone = 0
            // A preview that has drawn nothing has nothing to draw again: it is as it was made.
            if (last == null && waiting == null && inFlight == null && !engineGone) tell(PreviewStateMessage.STARTING, null)
        }
        redrawIfStale()
    }

    // ---- the end

    /** The engine this preview draws from has ended: nothing more can be drawn. */
    fun engineEnded() {
        synchronized(state) {
            if (ended || engineGone) return
            engineGone = true
            tell(PreviewStateMessage.UNAVAILABLE, null)
            play?.let { end(it, "the engine has ended") }
            waiting?.let { leave(it, notStarted(engineHandle)) }
            waiting = null
        }
    }

    /**
     * Ends the preview: nothing is drawn or told from here on. [release], on the main thread, lets the texture go.
     */
    fun close() {
        synchronized(state) {
            if (ended) return
            ended = true
            play?.let { end(it, "the preview has ended") }
            waiting?.let { leave(it, null) }
            waiting = null
        }
        generation.incrementAndGet()
        feed.settle(SETTLE_MILLIS)
        events.forget(id)
    }

    /** Lets the texture go. Called on the main thread, after [close]. */
    fun release() {
        surface.setCallback(null)
        surface.release()
    }

    // ---- requests

    private fun submit(ask: Ask) {
        if (synchronized(state) { queue(ask) }) scope.launch { drawFrom(ask) }
    }

    /**
     * Takes [ask] in, and answers whether it is to be drawn now: otherwise it waits, or is replaced or answered. Called
     * under [state].
     */
    private fun queue(ask: Ask): Boolean {
        if (ended) return false.also { leave(ask, null) }
        if (engineGone) return false.also { leave(ask, notStarted(engineHandle)) }
        if (ask.play == null) {
            // A request that arrives after a newer one was overtaken on the way: the newer one stands.
            if (ask.token < newestToken) return false.also { replace(ask) }
            newestToken = ask.token
        }
        if (inFlight != null || surfaceGone) {
            waiting?.let { replace(it) }
            waiting = ask
            return false
        }
        inFlight = ask
        return true
    }

    /** Draws what waits, or what the texture held if its surface has changed since, when nothing is being drawn. */
    private fun redrawIfStale() {
        val ask =
            synchronized(state) {
                if (inFlight != null) return
                next().also { inFlight = it } ?: return
            }
        scope.launch { drawFrom(ask) }
    }

    /** What to draw next: the request that waits, or the texture's own picture when its surface is a newer one. */
    private fun next(): Ask? {
        if (ended || engineGone || surfaceGone) return null
        return waiting?.also { waiting = null } ?: last?.takeIf { drawnGeneration != generation.get() && redrawFailedAt != generation.get() }?.again()
    }

    private suspend fun drawFrom(first: Ask) {
        var ask: Ask? = first
        while (ask != null) {
            val seen = generation.get()
            val outcome =
                try {
                    draw(ask)
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (
                    @Suppress("TooGenericExceptionCaught") failure: Throwable,
                ) {
                    Outcome.Failed(failure, seen)
                }
            ask = settle(ask, outcome)
        }
    }

    private suspend fun draw(ask: Ask): Outcome {
        val began = now()
        // A draw begins a moment after it was chosen, on another thread: read with the surface's state, under the lock a
        // cleanup moves the generation under, so one that begins once the surface is gone writes nothing and waits for
        // the surface to come back, where it would otherwise take the moved generation for its own. The surface can have
        // gone and come back by then, which only a play's frame must not outlive: its play is over.
        val (seen, fitting) =
            synchronized(state) {
                if (surfaceGone || ended || ask.play?.over == true) null else generation.get() to asked
            } ?: return skipped()
        val request = requests.previewParams(ask.source, ask.seconds, fitting.width, fitting.height, feed.turn)
        if (request.contentWidth <= 0 || request.contentHeight <= 0) {
            val words = "the plugin answered a preview's content as ${request.contentWidth} x ${request.contentHeight} pixels"
            throw FlutterError("internal", words, mapOf("detail" to words))
        }
        val content = PixelSize(request.contentWidth, request.contentHeight)
        val target = sizeInUse(fitting, content)
        // The content's size sets the size in use before the frame is drawn.
        val holding =
            feed.locked {
                // A request built for a size that is no longer asked is drawn again for the one that is.
                if (generation.get() != seen || synchronized(state) { asked } != fitting) return@locked null
                if (surfaceSize == target) return@locked seen
                size(target)
                // A cleanup takes no feed lock to move the generation, so it can come while the surface is being sized:
                // the move made here is then refused, where adding to it would take the cleanup's as this draw's own.
                (seen + 1).takeIf { generation.compareAndSet(seen, it) }
            } ?: return skipped()
        synchronized(state) {
            this.content = content
            if (inUse != target && asked == fitting) {
                inUse = target
                if (!ended) post(event(size = target.message()), ask)
            }
        }
        val wrote = feed.draw(request.params, target) { generation.get() == holding } ?: return skipped()
        val presented = now()
        val first =
            synchronized(state) {
                // Held against the clock, not against the generation that guards the write: a check of the guard.
                goneSinceMicros?.let { if (presented - wrote.millis > it) writesWhileGone++ }
                returned.also { returned = false }
            }
        if (first) trace.note(id, "the first write after the surface came back took ${wrote.millis / MICROS_IN_A_MILLI} ms")
        return Outcome.Drawn(presented, (presented - began) / MICROS_IN_A_MILLI, holding, wrote.shown)
    }

    private fun skipped(): Outcome {
        trace.note(id, "a frame was not written: its surface was taken, resized or let go while it was drawn")
        return Outcome.Skipped
    }

    /** Sizes the surface to [target]; whoever does moves the generation on. Called under the feed's lock. */
    private fun size(target: PixelSize) {
        surface.setSize(target)
        surfaceSize = target
    }

    /** Takes [outcome] as what became of [ask], and answers what to draw next. */
    private fun settle(
        ask: Ask,
        outcome: Outcome,
    ): Ask? =
        synchronized(state) {
            when (outcome) {
                // A cleanup moves the generation without taking the feed's lock, and waits a write under way for
                // its own limit only: a write whose guard passed before the move and wrote through it landed on a
                // surface the platform is giving up, whose buffers go with it. Such a frame stands in the texture
                // no more, so it waits as a frame never written waits, and the draw that repeats it when the
                // surface is back answers it: an answer that reports a frame reports one the texture holds.
                is Outcome.Drawn ->
                    if (generation.get() == outcome.generation) {
                        drew(ask, outcome)
                    } else {
                        trace.note(id, "a frame landed as the surface was taken: it waits for the surface to come back")
                        undrawn(ask)
                    }
                is Outcome.Skipped -> undrawn(ask)
                is Outcome.Failed -> failed(ask, outcome.failure, outcome.seen)
            }
            next().also { inFlight = it }
        }

    /** [ask] is in the texture no more: its frame never landed, or the surface it landed on was given up through
     * it. It waits to be drawn again — at a new size, when the surface is back, or when a long job lets the engine
     * draw — unless the preview or its engine has ended, or a newer request waits. */
    private fun undrawn(ask: Ask) {
        when {
            ended -> leave(ask, null)
            // The engine has ended while this ask was under way: nothing will draw it again, so it is refused
            // as the end refuses the asks it finds waiting. Nothing else settles it, and a parked one waits
            // for a draw that can never come.
            engineGone -> leave(ask, notStarted(engineHandle))
            // Its `stop` is waiting for it, and the surface it would be drawn on may never come back.
            ask.play?.over == true -> leave(ask, null)
            waiting == null -> waiting = ask
            else -> replace(ask)
        }
    }

    private fun drew(
        ask: Ask,
        drawn: Outcome.Drawn,
    ) {
        val playing = ask.play
        if (drawn.shown) {
            drewBy = feed.kind
            val late =
                playing != null &&
                    drawn.presentedMicros - ask.chosenAtMicros > maxOf(playing.clock.periodMicros, playing.vsyncPeriodMicros.toDouble())
            counts.drew(drawn.presentedMicros, drawn.renderMillis, late)
        } else if (!ask.isRedraw) {
            // The present rendered the frame onto a surface that showed nothing of it: it waits with the frames that
            // did not arrive. What nobody asked for, a redraw, is not counted, as [replace] leaves it uncounted too.
            counts.replaced()
        }
        last = ask
        // A frame the surface showed is the preview's newest report: the store's own, the event posted, and the
        // answer of the request it names. A present that showed nothing is no one's report: the picture still
        // shown keeps its own, and its request answers with no frame, though it is the picture drawn again.
        val report =
            if (drawn.shown) {
                PreviewShownMessage(ask.token, ask.seconds, drawn.presentedMicros, counts.drawn)
                    .also { shown = it }
            } else {
                null
            }
        drawnGeneration = drawn.generation
        if (!ended) {
            // Only a frame the surface showed makes the preview ready, and clears a failure: a present that showed
            // nothing leaves the texture, and so the status, as they were. Nor does a frame that landed just before the
            // platform took the surface.
            if (drawn.shown && !surfaceGone && !engineGone) tell(PreviewStateMessage.READY, null, ask)
            // The answer of `stop` is final: a frame of a play that has ended is told to nobody, and a frame
            // the surface showed nothing of is told to nobody whatever asked it.
            if (report != null && (playing == null || (playing.reportShown && !playing.over))) post(event(shown = report), ask)
            statsChanged(ask)
        }
        // A play starts at its first frame taken, whatever the surface showed of it: a surface that shows nothing of
        // any frame would otherwise leave the play's answer waiting for as long as the play runs, and for ever once it
        // reaches an end it holds.
        if (playing != null && !playing.started.isCompleted) {
            val start = playing.startMicros ?: ask.chosenAtMicros
            playing.started.complete(Replied(Result.success(PreviewStartMessage(start, released(playing.token))), playing.told))
        }
        ask.answer?.complete(Replied(Result.success(answer(report, ask.token)), ask.told))
        ask.left.complete(Unit)
    }

    private fun failed(
        ask: Ask,
        failure: Throwable,
        seen: Int,
    ) {
        if (failure is BusyException) return passOver(ask)
        val error = failure.toFlutterError()
        // A surface that cannot be written changes the state. A request the engine refuses fails by itself, which is
        // all a `show` has to say; a play that was under way has no call left to fail, so the refusal that ended it
        // is the status's error, and the next frame shown clears it.
        if (failure is SurfaceLost && !ended && !engineGone) tell(PreviewStateMessage.LOST, error, ask)
        ask.play?.let {
            val ongoing = it.started.isCompleted && !it.over
            if (ongoing && failure !is SurfaceLost && !ended && !engineGone && !surfaceGone) told(error, ask)
            end(it, "a frame of it could not be drawn: ${error.message}", error)
        }
        if (ask.isRedraw) {
            // Drawn again only when the surface changes again, never at once: an engine that keeps refusing would
            // otherwise be asked for the same picture as fast as it can refuse.
            redrawFailedAt = seen
            // Nobody asked for this picture, so the status is the one place its refusal can be told, as a play's is,
            // and the next frame shown clears it.
            if (failure !is SurfaceLost && !ended && !engineGone && !surfaceGone) told(error, ask)
            trace.note(id, "the texture's picture could not be drawn again: ${error.message}")
        }
        leave(ask, if (ended) null else error)
    }

    /**
     * The engine ran nothing of [ask], because a long job held it. A frame of a play is skipped, and the play goes on:
     * the pacer's next vsync chooses the frame its clock has come to, which is this one again where the play has chosen
     * none since. Anything else waits to be asked again, unless a newer request does, and is next at once: the engine
     * refuses each ask at the job's next report, which is what paces them. Called under [state].
     */
    private fun passOver(ask: Ask) {
        val playing = ask.play
        if (playing == null || playing.over) return undrawn(ask)
        if (playing.lastFrame?.let(playing.clock::secondsOf) == ask.seconds) playing.lastFrame = null
        replace(ask)
    }

    /**
     * Tells [error] as the status's, keeping the state the preview has, for [serving]: only a frame shown makes a
     * preview ready, so a refusal leaves a lost preview lost and a ready one ready, each with the refusal to say why.
     * Called under [state].
     */
    private fun told(
        error: FlutterError,
        serving: Ask,
    ) = tell(status.state, error, serving)

    /** Completes [ask] as left undrawn: failed with [error], or replaced when there is none. */
    private fun leave(
        ask: Ask,
        error: FlutterError?,
    ) {
        ask.answer?.complete(Replied(if (error == null) Result.success(answer(null, ask.token)) else Result.failure(error), ask.told))
        ask.play?.let(::refuse)
        ask.left.complete(Unit)
    }

    /** What a call is answered with: [frame], where it has one, and what [released] lets go of. Called under [state]. */
    private fun answer(
        frame: PreviewShownMessage?,
        asked: Long? = null,
    ) = PreviewAnswerMessage(frame, released(asked))

    /**
     * The requests let go of, as the bridge's `PreviewAnswerMessage` defines them: [asked], the token of the call
     * answered where it has one, is handed over first, so a refused call's never is; then every token handed over
     * that is no longer [shown], [last], [play], [inFlight] or [waiting] is let go of. Called under [state].
     */
    private fun released(asked: Long?): List<Long> {
        asked?.let { handed += it }
        val held = setOf(shown?.token, last?.token, play?.token, inFlight?.token, waiting?.token)
        return handed.filterNot(held::contains).also { handed.removeAll(it.toSet()) }
    }

    /** [ask] was overtaken before it was drawn. What nobody asked, a redraw, is not counted. */
    private fun replace(ask: Ask) {
        if (!ask.isRedraw) {
            counts.replaced()
            statsChanged(ask)
        }
        leave(ask, null)
    }

    // ---- a play

    /** Tells [playing] of the vsync at [micros], on the pacer's thread, and answers whether it wants the next. */
    private fun onVsync(
        playing: Play,
        micros: Long,
    ): Boolean {
        val (ask, more) =
            synchronized(state) {
                if (playing.over) return false
                val start = playing.startMicros ?: micros.also { playing.startMicros = it }
                playing.lastVsyncMicros?.let {
                    playing.vsyncPeriodMicros = micros - it
                    playing.longestGapMicros = maxOf(playing.longestGapMicros, micros - it)
                }
                playing.lastVsyncMicros = micros
                val frame = playing.clock.frameAt(micros - start)
                if (frame == playing.lastFrame) return wantsMore(playing, frame)
                playing.lastFrame = frame
                // Chosen and queued under one hold of the lock: a play that ends between the two would have its frame
                // take the place of a request that waits.
                val chosen =
                    Ask(playing.token, playing.source, playing.clock.secondsOf(frame), play = playing, chosenAtMicros = micros)
                chosen.takeIf { queue(it) } to wantsMore(playing, frame)
            }
        ask?.let { scope.launch { drawFrom(it) } }
        return more
    }

    /**
     * Whether [playing] wants the vsync after one that shows [frame]. One that has reached an end it stays at has
     * nothing more to choose once its frame there has left the preview: until then the engine may refuse that frame as
     * busy, and it is chosen again. Called under [state].
     */
    private fun wantsMore(
        playing: Play,
        frame: Long,
    ) = !playing.clock.staysAt(frame) || inFlight?.play === playing || waiting?.play === playing

    /**
     * Ends [playing] for [why]: its pacer stops, the frame of it that waits is dropped, and Dart is answered that it has
     * ended, after what the preview was told of it, which comes before this. Called under [state].
     */
    private fun end(
        playing: Play,
        why: String,
        error: FlutterError? = null,
    ) {
        if (playing.over) return
        playing.over = true
        playing.pacer?.stop()
        if (play === playing) play = null
        waiting?.takeIf { it.play === playing }?.let {
            waiting = null
            leave(it, null)
        }
        if (!playing.started.isCompleted) {
            playing.refusal = error ?: FlutterError("preview-play-ended", "the play ended before its first frame was drawn: $why", null)
            // A frame of it that is being drawn may still land, and start it: it is refused once that frame has left.
            if (inFlight?.play !== playing) refuse(playing)
        }
        playing.ended.complete(Replied(Result.success(Unit), posted))
        trace.note(
            id,
            "a play ended ($why): it put ${counts.drawn - playing.drawnBefore} frames into the texture, and the longest gap " +
                "between its vsyncs was ${playing.longestGapMicros / MICROS_IN_A_MILLI} ms",
        )
    }

    /** Refuses [playing] if it has ended before its first frame was taken. Called under [state]. */
    private fun refuse(playing: Play) {
        playing.refusal?.let { playing.started.complete(Replied(Result.failure(it), playing.told)) }
    }

    // ---- what Dart is told

    private fun event(
        status: PreviewStatusMessage? = null,
        shown: PreviewShownMessage? = null,
        stats: PreviewStatsMessage? = null,
        size: PreviewSizeMessage? = null,
    ) = PreviewEventMessage(id, status, shown, stats, size)

    /**
     * Hands [event] to the sender, the one way this preview tells Dart anything, and keeps the ticket of the send that
     * carries it on [serving], the request whose draw told it, and on that request's play; which answers wait on it is
     * [PreviewHost.answered]'s rule. Called under [state], where every answer is completed too, so no report is posted
     * between an answer and the ticket it is completed with; a later post never has a lower ticket, so the one kept
     * last is the highest.
     */
    private fun post(
        event: PreviewEventMessage,
        serving: Ask?,
    ) {
        val ticket = events.post(event)
        posted = ticket
        serving?.let {
            it.told = ticket
            it.play?.told = ticket
        }
    }

    /** Sets the status and tells Dart when it changed, for [serving] where a request's draw is what changed it. */
    private fun tell(
        to: PreviewStateMessage,
        error: FlutterError?,
        serving: Ask? = null,
    ) {
        val next = PreviewStatusMessage(to, error?.toPreviewFailure(), drewBy)
        if (next == status) return
        status = next
        post(event(status = next), serving)
    }

    /**
     * Tells Dart the statistics at most once a second: at once when a second has passed since the last time, for the
     * request [serving] whose draw changed them, and otherwise when it has, for no request, which is also what tells
     * them once drawing has stopped. Called under [state].
     */
    private fun statsChanged(serving: Ask?) {
        if (statsWaiting) return
        val wait = statsSentAtMicros?.let { (it + STATS_INTERVAL_MICROS - now()).coerceAtLeast(0) } ?: 0
        if (wait == 0L) return sendStats(serving)
        statsWaiting = true
        main.post((wait + MICROS_IN_A_MILLI.toLong() - 1) / MICROS_IN_A_MILLI.toLong()) {
            synchronized(state) {
                statsWaiting = false
                if (!ended) sendStats(null)
            }
        }
    }

    private fun sendStats(serving: Ask?) {
        val at = now()
        statsSentAtMicros = at
        post(event(stats = counts.message(at)), serving)
    }

    private fun refuseEnded() {
        if (ended) throw unknownPreview(id)
    }

    private fun refuseGone() {
        refuseEnded()
        if (engineGone) throw notStarted(engineHandle)
    }

    private companion object {
        /**
         * The longest the main thread waits for a write under way when the surface is taken or the preview ends. A
         * write is a clear and one bitmap, and a GPU feed's present is a few milliseconds when the engine is free; past
         * this the surface is given up, and the write that still holds it fails or lands on a surface nobody shows.
         * Android reports an app that does not answer after about five seconds of a blocked main thread, so nothing on
         * that thread waits longer than this for the engine.
         */
        const val SETTLE_MILLIS = 50L
        const val STATS_INTERVAL_MICROS = 1_000_000L
        const val MICROS_IN_A_MILLI = 1000.0
    }
}

private fun PixelSize.message() = PreviewSizeMessage(width.toLong(), height.toLong())

/** The failure as a status carries it: the parts of the report a refused call crosses with. */
internal fun FlutterError.toPreviewFailure(): PreviewFailureMessage {
    val parts = details as? Map<*, *>
    return PreviewFailureMessage(
        kind = code,
        message = message ?: code,
        detail = parts?.get("detail") as? String,
        command = parts?.get("command") as? String,
        step = (parts?.get("step") as? Number)?.toLong(),
        reason = parts?.get("reason") as? String,
    )
}

/** The refusal of a call that names a preview this host does not hold: one that ended, or was never made. */
internal fun unknownPreview(id: Long) = FlutterError("unknown-preview", "no preview is held under id $id", null)

/**
 * What a preview call comes to, its answer or its refusal, with the ticket of the last report posted for its request
 * by then, or null where it had posted none: both are fixed as the call is completed, under the preview's lock, and
 * [PreviewHost.answered] waits on the ticket before the outcome reaches Dart.
 */
internal class Replied<T>(
    val outcome: Result<T>,
    val ticket: Long?,
)
