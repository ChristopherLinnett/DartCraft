import CoreVideo
import Flutter
import Foundation
import IOSurface

/// Where a preview's texture is registered: Flutter's own registry on a device, and a stand-in in a test. Every
/// call is made on the main thread, where Flutter insists on them, so a feed on another thread hands one to the main
/// thread and never calls it itself.
protocol PreviewTextures: AnyObject, Sendable {
    /// Registers `texture` and answers what Dart hands to Flutter's own `Texture`.
    func register(_ texture: any FlutterTexture) -> Int64
    /// Tells Flutter the texture under `id` has a newer buffer.
    func frameAvailable(_ id: Int64)
    /// Lets the texture under `id` go.
    func unregister(_ id: Int64)
}

/// Flutter's texture registry, whose every call is made on the main thread, as the protocol says: that confinement
/// is what makes it safe to hand over, and the registry's own type does not say so.
final class RegistryTextures: PreviewTextures, @unchecked Sendable {
    private let registry: any FlutterTextureRegistry

    init(_ registry: any FlutterTextureRegistry) { self.registry = registry }

    func register(_ texture: any FlutterTexture) -> Int64 { registry.register(texture) }
    func frameAvailable(_ id: Int64) { registry.textureFrameAvailable(id) }
    func unregister(_ id: Int64) { registry.unregisterTexture(id) }
}

/// What Flutter draws for one preview: the newest buffer its feed has filled. The feed sets it from whatever thread
/// it draws on, and Flutter's raster thread takes it, so a lock guards the one reference they share.
final class PreviewTexture: NSObject, FlutterTexture, @unchecked Sendable {
    private let lock = NSLock()
    private var newest: CVPixelBuffer?
    private var newestTaken = true
    private var taken = 0

    /// Makes `buffer` the one Flutter draws from its next frame on.
    func set(_ buffer: CVPixelBuffer) {
        lock.withLock {
            newest = buffer
            newestTaken = false
        }
    }

    /// How many of the buffers set so far Flutter has taken up: a buffer replaced before a Flutter frame came for it
    /// was never on the screen.
    var buffersTaken: Int { lock.withLock { taken } }

    func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
        lock.withLock {
            guard let newest else { return nil }
            if !newestTaken {
                newestTaken = true
                taken += 1
            }
            return Unmanaged.passRetained(newest)
        }
    }
}

/// What makes the pool of `size` buffers: CoreVideo, or a test's own, which refuses a size CoreVideo grants.
typealias PoolMaker = @Sendable (_ size: PixelSize) -> (status: CVReturn, pool: CVPixelBufferPool?)

/// CoreVideo's own pool of 32-bit BGRA, IOSurface-backed and Metal-compatible buffers of `size` pixels.
let corePools: PoolMaker = { size in
    let attributes: [CFString: Any] = [
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey: size.width,
        kCVPixelBufferHeightKey: size.height,
        kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
        kCVPixelBufferMetalCompatibilityKey: true,
    ]
    var created: CVPixelBufferPool?
    let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &created)
    return (status, created)
}

/// A preview's buffers, whichever feed fills them: a pool of its own for each preview, of the size the texture has in
/// use, 32-bit BGRA, IOSurface-backed and Metal-compatible, which is what Flutter draws without a copy and what the
/// engine draws into on the GPU.
///
/// The pool never grows past `threshold` buffers. Flutter holds a buffer while it shows it, so a consumer that has
/// stopped releasing would otherwise make the pool grow with every frame; at the threshold a frame gets no buffer
/// and is dropped, and nothing waits for Flutter.
///
/// One draw at a time uses it, the preview's and its feed's alike, so nothing guards it.
final class PreviewBuffers: @unchecked Sendable {
    /// The most buffers a preview's pool allocates.
    static let threshold = 4

    private let pools: PoolMaker
    private var pool: CVPixelBufferPool?
    private var size = PixelSize(width: 0, height: 0)

    init(pools: @escaping PoolMaker = corePools) { self.pools = pools }

    /// Where the frame sits in each buffer the pool of the size in use has handed out, by the buffer's surface: the
    /// pool hands the same buffers out again, and what lies around a frame must never be an older one. A buffer is
    /// its surface for as long as the pool keeps it, and nothing the pool keeps on a buffer outlives a round trip
    /// through it.
    private var places: [IOSurfaceID: String] = [:]

    /// The buffers the pool of the size in use has handed out, by the buffer's surface, which is what tells a buffer the
    /// pool made from one it hands out again.
    private var handedOut: Set<IOSurfaceID> = []

    /// How many buffers the pool of the size in use has made.
    var made: Int { handedOut.count }

    /// Whether the pool made `buffer` for the take that handed it out: true the first time it is handed out, which a
    /// feed notes as one of the rare things that happen to a preview.
    func isNew(_ buffer: CVPixelBuffer) -> Bool {
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { return false }
        let id = IOSurfaceGetID(surface)
        if handedOut.contains(id) { return false }
        // A pool that lets idle buffers go makes new ones later: the gone ones are let go with them.
        if handedOut.count >= Self.threshold * 4 { handedOut = [] }
        handedOut.insert(id)
        return true
    }

    /// A buffer of `size` pixels, or nil when every buffer of the pool is still held.
    func take(_ size: PixelSize) throws -> CVPixelBuffer? {
        let current: CVPixelBufferPool
        if let held = pool, self.size == size {
            current = held
        } else {
            let (status, created) = pools(size)
            guard status == kCVReturnSuccess, let created else {
                throw PreviewBufferFailure(
                    what: "no pool of \(size.width) x \(size.height) buffers could be made", status: status)
            }
            pool = created
            self.size = size
            places = [:]
            handedOut = []
            current = created
        }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
            kCFAllocatorDefault, current, [kCVPixelBufferPoolAllocationThresholdKey: Self.threshold] as CFDictionary,
            &buffer)
        if status == kCVReturnWouldExceedAllocationThreshold { return nil }
        guard status == kCVReturnSuccess, let buffer else {
            throw PreviewBufferFailure(what: "the pool gave no buffer", status: status)
        }
        return buffer
    }

    /// Copies `frame`, premultiplied BGRA rows, into the middle of `buffer`, which is `size` pixels. A buffer is
    /// cleared to transparent when it is new or when it last held a frame somewhere else.
    func fill(_ buffer: CVPixelBuffer, _ size: PixelSize, with frame: EngineFrame) throws {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess,
            let base = CVPixelBufferGetBaseAddress(buffer)
        else { throw PreviewBufferFailure(what: "a pool buffer has no memory to write", status: kCVReturnError) }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let left = centred(side: size.width, frame: frame.width)
        let top = centred(side: size.height, frame: frame.height)
        let place = "\(left),\(top),\(frame.width),\(frame.height)"
        guard let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else {
            throw PreviewBufferFailure(what: "a pool buffer has no surface", status: kCVReturnError)
        }
        let held = places[IOSurfaceGetID(surface)]
        let isNew = held == nil
        let covers = left <= 0 && top <= 0 && frame.width >= size.width && frame.height >= size.height
        if held != place && !covers { memset(base, 0, stride * size.height) }
        // A pool that lets idle buffers go makes new ones later: the places of the gone ones are let go with them.
        if isNew && places.count >= Self.threshold * 4 { places = [:] }
        places[IOSurfaceGetID(surface)] = place
        // A frame a pixel larger than the texture, as a fit that rounds up is, loses that pixel at its edges.
        let firstColumn = max(0, -left)
        let firstRow = max(0, -top)
        let columns = min(frame.width - firstColumn, size.width - max(0, left))
        let rows = min(frame.height - firstRow, size.height - max(0, top))
        guard columns > 0, rows > 0 else { return }
        frame.data.withUnsafeBytes { source in
            guard let from = source.baseAddress else { return }
            for row in 0..<rows {
                memcpy(
                    base + (max(0, top) + row) * stride + max(0, left) * Self.bytesPerPixel,
                    from + ((firstRow + row) * frame.width + firstColumn) * Self.bytesPerPixel,
                    columns * Self.bytesPerPixel)
            }
        }
    }

    static let bytesPerPixel = 4
}

/// A buffer the feed could not get or write.
struct PreviewBufferFailure: Error, CustomStringConvertible {
    let what: String
    let status: CVReturn

    var description: String { "\(what) (CoreVideo answered \(status))" }
}
