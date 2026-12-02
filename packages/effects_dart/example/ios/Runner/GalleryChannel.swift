import AVFoundation
import Flutter
import Photos

/// The gallery the example adds its exported movies to, over `effects_dart_example/gallery`: the photo library,
/// asked the only way the example ever asks it — to add, and nothing else. What that asking means is said in
/// `Info.plist`'s own words, and a refusal of it comes to Dart in words; the movie it was refused is kept and
/// offered, not lost.
///
/// What the library holds is never listed and never changed: what a gallery holds afterwards is the person's and
/// the library's, not the example's. An add reads the file it was handed, while it still stands where it was put,
/// and answers its first frame as PNG bytes — the frame of the movie as it was saved, read from the file and not
/// from any project that may have moved on since. `standing` answers the standing of the permission the add will
/// need, read without asking for it: a standing the app may ask for is the app's to read as it stands, which is
/// what lets the app ask the person at its own moment, and lets a test say whether the gallery half of a run can
/// run at all without taking the person's own asking out of the app's hands.
@MainActor
final class GalleryChannel {
    /// The name of the channel; `gallery.dart` holds the same.
    nonisolated static let name = "effects_dart_example/gallery"

    private let channel: FlutterMethodChannel

    /// Answers the calls of `messenger`'s Dart. Flutter lets the channel go with the engine's context, and the
    /// app keeps this for as long as that lives.
    init(messenger: any FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: Self.name, binaryMessenger: messenger)
        channel.setMethodCallHandler { call, result in
            MainActor.assumeIsolated { self.handle(call, result) }
        }
    }

    /// What a movie called `name` is to the photo library: a moving picture, a still one, or nothing it holds.
    nonisolated enum Kind {
        case movie
        case picture
        case none
    }

    /// The kind of file a movie called `name` is, by the name its export gave it.
    nonisolated static func kind(of name: String) -> Kind {
        switch name.split(separator: ".").last.map(String.init)?.lowercased() {
        case "mp4", "mov", "m4v", "m4u": return .movie
        case "gif", "png", "jpg", "jpeg": return .picture
        default: return .none
        }
    }

    /// The standing of the add-only permission, in the example's own words, read without asking for it.
    /// `gallery.dart`'s tests and the export integration test ask which of these words stand, so a run that
    /// was never granted says so and runs everything but the gallery's own half, and no run hangs on an
    /// asking no person is there to answer.
    nonisolated static func standing(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized, .limited: return "standing"
        case .notDetermined: return "not standing"
        default: return "refused"
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let arguments = call.arguments as? [String: Any]
        switch call.method {
        case "add":
            guard let path = arguments?["path"] as? String, let name = arguments?["name"] as? String else {
                return result(
                    FlutterError(code: "bad-arguments", message: "add takes the movie's path and name", details: nil))
            }
            add(path: path, name: name, result: result)
        case "standing":
            result(Self.standing(PHPhotoLibrary.authorizationStatus(for: .addOnly)))
        default: result(FlutterMethodNotImplemented)
        }
    }

    /// Adds the movie at `path`, called `name`, to the photo library: the one change the example ever makes to it.
    /// The answer is the movie's first frame, when there is one to give: the bytes of a PNG no wider than the
    /// smaller of the movie's figures, read off the file before it is let go of.
    private func add(path: String, name: String, result: @escaping FlutterResult) {
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: path) else {
            return result(
                FlutterError(code: "refused", message: "there is no \(path) to put in the gallery", details: nil))
        }
        let kind = Self.kind(of: name)
        if kind == .none {
            return result(
                FlutterError(
                    code: "refused",
                    message: "the photo library here holds no \(name) — it is no movie or picture it knows",
                    details: nil))
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    result(
                        FlutterError(
                            code: "refused",
                            message: "adding to the photo library was not allowed (\(Self.words(status)))",
                            details: nil))
                }
                return
            }
            PHPhotoLibrary.shared().performChanges(
                {
                    switch kind {
                    case .movie: _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                    case .picture: _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                    case .none: break
                    }
                },
                completionHandler: { added, failure in
                    DispatchQueue.main.async {
                        if added {
                            Self.firstFrame(of: url, kind: kind) { frame in result(frame) }
                        } else {
                            result(
                                FlutterError(
                                    code: "refused",
                                    message: "the photo library would not hold \(name): "
                                        + "\(failure?.localizedDescription ?? "it said nothing")",
                                    details: nil))
                        }
                    }
                })
        }
    }

    /// The first frame of the movie at `url`, as PNG bytes, or nothing when the file will not give one: a
    /// frame to show is worth having and no part of whether the movie was held — the add is already done and
    /// stands all the same whatever the frame reading answers.
    nonisolated private static func firstFrame(
        of url: URL, kind: Kind, then done: @escaping @MainActor (FlutterStandardTypedData?) -> Void
    ) {
        guard kind == .movie else {
            DispatchQueue.main.async { done(nil) }
            return
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        Task {
            let image = try? await generator.image(at: .zero).image
            let bytes = image.flatMap { UIImage(cgImage: $0, scale: 1, orientation: .up).pngData() }
            await MainActor.run { done(bytes.map { FlutterStandardTypedData(bytes: $0) }) }
        }
    }

    /// What the photo library calls a permission's standing, for the words of a refusal.
    nonisolated private static func words(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .denied: return "it was refused before, and stays refused until it is asked of in the Settings app"
        case .restricted: return "this device does not allow it"
        case .notDetermined: return "it has not been asked"
        default: return "it is not given"
        }
    }
}
