import CraftBridge
import Foundation
import os

/// The jobs one host runs: long calls of its engines that report progress, can be stopped, and outlive the Dart
/// that started them.
///
/// A job is run under an id Dart reserved first, so Dart knows the job before anything is reported about it, and a
/// cancel that arrives before the job's own call finds something to cancel. A job is held here from its start until
/// Dart says it has heard its answer, not only while it runs: the call that ran a job answers a Dart that may have
/// restarted meanwhile, and the answer of an export must not be lost with it. Every call that asks for a held job's
/// answer is given the same one.
final class HostJobs: Sendable {
    private enum Held: Sendable {
        /// `cancelled` says whether a cancel came before the job began: refusing that reservation is the bridge's own.
        /// `said` is what was said of the system's hold on the job by then, each a word that one holds it or does not.
        case reserved(cancelled: Bool, said: [Bool])
        case running(handle: Int64, method: String, work: Task<String, any Error>, hold: SystemHold)
        /// Held only for its answer, which is what `work` ended with.
        case ended(handle: Int64, method: String, work: Task<String, any Error>)
    }

    /// One count for the process, so an id is never two jobs' even across Flutter engines and restarts of Dart.
    private static let nextJob = OSAllocatedUnfairLock(initialState: Int64(0))

    /// How many answers nobody has heard a host keeps. Dart says it has heard the answer of a job it started as soon
    /// as it arrives, and of one it found here once something there listened to it, so answers wait here only while
    /// Dart restarts and takes its jobs up again, and far fewer jobs than this end in that moment.
    static let keptAnswers = 16

    private let jobs = OSAllocatedUnfairLock(initialState: [Int64: Held]())
    private let events: JobEventSender
    private let engineOf: @Sendable (Int64) throws -> any BridgeEngine

    /// The jobs that report through `events` and run on the engine `engineOf` finds for a handle.
    init(events: JobEventSender, engineOf: @escaping @Sendable (Int64) throws -> any BridgeEngine) {
        self.events = events
        self.engineOf = engineOf
    }

    /// An id no other job has, held for the job Dart is about to run.
    func reserve() -> Int64 {
        let job = Self.nextJob.withLock { next -> Int64 in
            next += 1
            return next
        }
        jobs.withLock { $0[job] = .reserved(cancelled: false, said: []) }
        return job
    }

    /// Runs `method` on the engine under `handle` as the job `job`, held by a task of the system from its start where
    /// `systemHeld` says so, and answers what the job ends with.
    func run(handle: Int64, job: Int64, method: String, params: String, systemHeld: Bool) async throws -> String {
        let work = try jobs.withLock { held -> Task<String, any Error> in
            guard case .reserved(let cancelled, let said) = held[job] else {
                throw PigeonError(code: "unknown-job", message: "no job is reserved under id \(job)", details: nil)
            }
            // The reservation is used up whatever comes next: an id is one job's, once.
            held[job] = nil
            if cancelled { throw cancelledByTheBridge() }
            let engine = try engineOf(handle)
            events.follow(job)
            let hold = SystemHold(fromTheStart: systemHeld, waiting: said)
            let work = Task {
                let answered: Result<String, any Error>
                do {
                    answered = .success(
                        try await engine.job(method, params: params, hold: hold) { done, total, secondsLeft in
                            self.events.post(
                                JobEventMessage(
                                    job: job, done: Int64(truncatingIfNeeded: done),
                                    total: Int64(truncatingIfNeeded: total),
                                    secondsLeft: secondsLeft))
                        })
                } catch {
                    answered = .failure(error)
                }
                return try self.end(job, answered).get()
            }
            held[job] = .running(handle: handle, method: method, work: work, hold: hold)
            return work
        }
        return try await work.value
    }

    /// Ends `job` with what its call `answered`, and answers that.
    ///
    /// A cancel that reached the job's call while that call ran is settled by the parent, not here. Each
    /// parent's call looks for the cancel once more as it ends and throws away a finished answer: a job whose
    /// engine answered it after the cancel was read ends as `CraftError.Cancelled` all the same, and a failure
    /// of the engine's own stands as itself, answered above that read and so never rewritten into a
    /// cancellation. A cancel that comes once the call has answered changes nothing, here as everywhere. This
    /// passes on whichever answer the call gave, so no line of the bridge chooses between an answer and a
    /// cancel. A cancel takes the lock this takes: it reaches the call before it answers, or comes after it and
    /// changes nothing.
    ///
    /// The job stays held for its answer while its engine runs, behind at most `keptAnswers` others that ended
    /// unheard: nothing asks for a job through an engine that is gone.
    private func end(_ job: Int64, _ answered: Result<String, any Error>) -> Result<String, any Error> {
        jobs.withLock { held in
            guard case .running(let handle, let method, let work, _) = held[job] else { return }
            if (try? engineOf(handle)) != nil {
                held[job] = .ended(handle: handle, method: method, work: work)
                for old in Self.unheard(held).dropLast(Self.keptAnswers) { held[old] = nil }
            } else {
                held[job] = nil
            }
        }
        events.forget(job)
        return answered
    }

    /// The jobs that have ended and are held for their answer, oldest first.
    private static func unheard(_ held: [Int64: Held]) -> [Int64] {
        held.keys.filter {
            if case .ended = held[$0] { return true }
            return false
        }.sorted()
    }

    /// Asks the engine to stop `job`. One that has ended, or was never reserved, is left alone.
    func cancel(_ job: Int64) {
        jobs.withLock { held in
            switch held[job] {
            // A job that has not begun is refused by the bridge itself when it begins: no engine has heard of it.
            case .reserved(_, let said): held[job] = .reserved(cancelled: true, said: said)
            // The cancel goes to the engine's call, which answers it; too late for a job that has ended, whose
            // answer was settled when it did.
            case .running(_, _, let work, _): work.cancel()
            case .ended, nil: break
            }
        }
    }

    /// Says of `job` that a task of the system holds the app for it from here on, or that none does any longer, to the
    /// call of the engine that runs it. A job that has not begun keeps the word for when it does, and one that has
    /// ended, or was never reserved, has nobody to tell.
    func say(systemHeld: Bool, of job: Int64) async {
        let hold = jobs.withLock { held -> SystemHold? in
            switch held[job] {
            case .reserved(let cancelled, let said):
                held[job] = .reserved(cancelled: cancelled, said: said + [systemHeld])
                return nil
            case .running(_, _, _, let hold): return hold
            case .ended, nil: return nil
            }
        }
        await hold?.say(held: systemHeld)
    }

    /// The jobs held, in the order they were reserved: those running, and those that ended unheard.
    func held() -> [HeldJobMessage] {
        jobs.withLock { held in
            held.keys.sorted().compactMap { job in
                switch held[job] {
                case .running(let handle, let method, _, _), .ended(let handle, let method, _):
                    return HeldJobMessage(job: job, handle: handle, method: method)
                case .reserved, nil: return nil
                }
            }
        }
    }

    /// What the held job `job` ends with, at once when it has ended, for a call that joins it.
    func join(_ job: Int64) async throws -> String {
        let work = jobs.withLock { held -> Task<String, any Error>? in
            switch held[job] {
            case .running(_, _, let work, _), .ended(_, _, let work): return work
            case .reserved, nil: return nil
            }
        }
        guard let work else {
            throw PigeonError(code: "unknown-job", message: "no job is held under id \(job)", details: nil)
        }
        return try await work.value
    }

    /// Lets go of `job`'s answer, which Dart has heard. A job still running is left alone.
    func forget(_ job: Int64) {
        jobs.withLock { held in
            if case .ended = held[job] { held[job] = nil }
        }
    }

    /// Lets go of the answers of the jobs the engine under `handle` ran: it has ended, and nothing asks through it.
    func engineEnded(_ handle: Int64) {
        jobs.withLock { held in
            for job in Self.unheard(held) {
                if case .ended(handle, _, _) = held[job] { held[job] = nil }
            }
        }
    }
}
