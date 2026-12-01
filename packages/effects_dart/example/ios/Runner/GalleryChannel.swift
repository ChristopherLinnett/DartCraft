import Flutter
import Photos

/// The gallery the example adds its exported movies to, over `effects_dart_example/gallery`: the photo library,
/// asked the only way the example ever asks it — to add, and nothing else. What that asking means is said in
/// `Info.plist`'s own words, and a refusal of it comes to Dart in words; the movie it was refused is kept and
/// offered, not lost.
///
/// The library is never read back. Reading the photo library is the one thing its model reserves for a person to
/// allow — an app that adds only cannot list what it added, and no standing a machine sets answers that asking for
/// an integration test — so the gallery's own answer to the add, held or refused in words, is everything the
/// example and its tests ever have of it, on this platform as on none other more plainly.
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

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let arguments = call.arguments as? [String: Any]
        switch call.method {
        case "add":
            guard let path = arguments?["path"] as? String, let name = arguments?["name"] as? String else {
                return result(
                    FlutterError(code: "bad-arguments", message: "add takes the movie's path and name", details: nil))
            }
            add(path: path, name: name, result: result)
        default: result(FlutterMethodNotImplemented)
        }
    }

    /// Adds the movie at `path`, called `name`, to the photo library: the one change the example ever makes to it.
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
                            result(nil)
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
