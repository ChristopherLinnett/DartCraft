import CraftBridge
import Foundation

/// The report of a call that was cancelled with no engine to answer for it.
func cancelledByTheBridge() -> PigeonError {
    PigeonError(code: "cancelled", message: "the call was cancelled", details: [String: String]())
}

/// The report of a call for `what` on an engine whose plugin gave it none: the `unsupported` kind, in the bridge's
/// own words, which are both its sentence and its detail.
func notOffered(_ what: String) -> PigeonError {
    let words = "this engine's plugin offers no \(what)"
    return PigeonError(code: "unsupported", message: words, details: ["detail": words])
}

/// What crosses to Dart for `error`: a report in the three parts of a platform channel's error, which Dart's
/// `CraftException.fromReport` reads. The code is the kind's word, the message the parent's own sentence, and the
/// details the failure's own parts, each as the parent holds it.
///
/// The `switch` has no `default`, so a kind the parent adds is a compile error here until Dart has a type for it
/// too. A failure that is no refusal of the parent's is the internal kind, in its own words, so nothing a body
/// throws reaches Dart as anything else.
///
/// A cancelled task that the engine did not answer for is the `cancelled` kind in the bridge's own words.
///
/// Every failure passes here on its way to Dart, a preview's status among them, so this is where its texts are held to
/// `maxFailureTextBytes`.
func crossing(_ error: any Error) -> PigeonError {
    report(of: error).heldToFailureLimit()
}

/// The report of `error`, in the parts `crossing` documents.
private func report(of error: any Error) -> PigeonError {
    if let crossed = error as? PigeonError {
        return crossed
    }
    if error is CancellationError {
        return cancelledByTheBridge()
    }
    guard let refusal = error as? CraftError else {
        let words = "the native side failed: \(error)"
        return PigeonError(code: "internal", message: words, details: ["detail": words])
    }
    let words = refusal.errorDescription ?? String(describing: refusal)
    switch refusal {
    case .InvalidParams(let detail):
        return PigeonError(code: "invalidParams", message: words, details: ["detail": detail])
    case .CommandFailed(let command, let detail, let step):
        // A step is absent, not null, when the failed call was no `run`.
        var parts: [String: any Sendable] = ["detail": detail, "command": command]
        if let step { parts["step"] = Int64(step) }
        return PigeonError(code: "commandFailed", message: words, details: parts)
    case .NotFound(let detail):
        return PigeonError(code: "notFound", message: words, details: ["detail": detail])
    case .Unsupported(let detail):
        return PigeonError(code: "unsupported", message: words, details: ["detail": detail])
    case .Cancelled:
        return PigeonError(code: "cancelled", message: words, details: [String: String]())
    case .Io(let detail):
        return PigeonError(code: "io", message: words, details: ["detail": detail])
    case .Gpu(let detail):
        // The parent's own field, optional since no other case has a reason; absent, not null, where it is nil.
        var parts: [String: any Sendable] = ["detail": detail]
        if let reason = refusal.gpuRefusal { parts["reason"] = word(of: reason) }
        return PigeonError(code: "gpu", message: words, details: parts)
    case .Internal(let detail):
        return PigeonError(code: "internal", message: words, details: ["detail": detail])
    case .Busy(let detail):
        return PigeonError(code: "busy", message: words, details: ["detail": detail])
    }
}

/// The name `reason` crosses to Dart by, which Dart's `GpuRefusal` holds a constant of: the parent's own name for it.
/// The `switch` has no `default`, so a reason the parent adds is a compile error here until Dart's docs say what an app
/// does about it.
private func word(of reason: GpuRefusal) -> String {
    switch reason {
    case .surfaceChanged: "surfaceChanged"
    case .surfaceLost: "surfaceLost"
    case .noSurface: "noSurface"
    case .noDevice: "noDevice"
    case .surfaceRefused: "surfaceRefused"
    case .deviceError: "deviceError"
    }
}
