import SwiftUI
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// Animated "live" wallpapers drawn by the app itself (no downloads, no ads).
/// Each one can be exported as a real Live Photo, which iOS can use as an
/// animated Lock Screen wallpaper.
struct LiveScene: Identifiable {
    let id = UUID()
    let name: String
    let colors: [Color]
    let symbol: String

    static let all: [LiveScene] = [
        LiveScene(name: "Crimson Samurai", colors: [.black, Color(red: 0.45, green: 0.02, blue: 0.08), .red], symbol: "moon.fill"),
        LiveScene(name: "Midnight Ocean", colors: [.black, Color(red: 0.02, green: 0.10, blue: 0.35), .cyan], symbol: "water.waves"),
        LiveScene(name: "Violet Nebula", colors: [.black, Color(red: 0.25, green: 0.05, blue: 0.45), .pink], symbol: "sparkles"),
        LiveScene(name: "Emerald Mist", colors: [.black, Color(red: 0.02, green: 0.30, blue: 0.18), .green], symbol: "leaf.fill"),
        LiveScene(name: "Golden Dusk", colors: [.black, Color(red: 0.45, green: 0.20, blue: 0.02), .orange], symbol: "sun.max.fill"),
        LiveScene(name: "Mono AMOLED", colors: [.black, Color(white: 0.12), Color(white: 0.45)], symbol: "circle.fill")
    ]
}

struct AnimatedSceneView: View {
    let scene: LiveScene
    /// Grid cells animate cheaply: the Live tab shows six scenes at once,
    /// and full-rate (up to 120fps) TimelineViews with a blurred shadow
    /// each made the whole app feel sluggish. Thumbnails tick at 20fps
    /// with fewer particles and no shadow; the detail view gets 30fps.
    var isThumbnail: Bool = false

    var body: some View {
        TimelineView(.periodic(from: .now,
                               by: isThumbnail ? 1.0 / 20.0 : 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let shift = CGFloat((sin(t * 0.6) + 1) / 2)
            ZStack {
                LinearGradient(colors: scene.colors,
                               startPoint: UnitPoint(x: 0.2, y: shift * 0.4),
                               endPoint: UnitPoint(x: 0.8, y: 1 - shift * 0.3))
                ForEach(0..<(isThumbnail ? 14 : 28), id: \.self) { i in
                    Circle()
                        .fill(.white.opacity(0.55))
                        .frame(width: CGFloat(2 + (i % 4)), height: CGFloat(2 + (i % 4)))
                        .position(x: CGFloat((i * 67) % 360) + 15,
                                  y: CGFloat((i * 113 + Int(t * 22)) % 760) + 10)
                }
                Image(systemName: scene.symbol)
                    .font(.system(size: isThumbnail ? 54 : 92))
                    .foregroundStyle(.white.opacity(0.9))
                    .shadow(color: .white.opacity(isThumbnail ? 0 : 0.6),
                            radius: isThumbnail ? 0 : 24)
                    .scaleEffect(1 + 0.05 * sin(t * 1.4))
            }
        }
    }
}

/// Renders a scene into a paired JPEG + MOV with a shared content identifier,
/// which is the format iOS recognises as a Live Photo.
///
/// Crash-safety notes (build #1 crashed on Save):
/// - Frames are drawn with Core Graphics directly into 720x1280 pixel
///   buffers. The old code used UIGraphicsImageRenderer, whose default
///   scale is the screen scale (3x), so every one of the 90 frames was a
///   2160x3840 image (~33 MB decoded) — enough to get the app killed for
///   memory while the animated detail view was also running.
/// - SwiftUI `Color` / `UIImage(systemName:)` are resolved once on the
///   main actor into plain RGB values + a CGImage, so the heavy export
///   can safely run in a detached task without touching UIKit off-main.
/// - The MOV now carries both required Live Photo metadata pieces: the
///   `com.apple.quicktime.content.identifier` file metadata (set via
///   key/keySpace, not a bare identifier) and the timed
///   `com.apple.quicktime.still-image-time` metadata track. Without the
///   still-image-time track Photos rejects the paired video.
/// - Every writer append is checked and the wait loop bails out if the
///   writer fails, instead of spinning forever or ignoring errors.
enum LivePhotoExporter {
    enum ExportError: LocalizedError {
        case couldNotRender
        case couldNotWrite(String)
        var errorDescription: String? {
            switch self {
            case .couldNotRender:
                return "Could not create the Live Photo image."
            case .couldNotWrite(let detail):
                return "Could not create the Live Photo video. \(detail)"
            }
        }
    }

    /// Plain-data snapshot of a scene, safe to use off the main actor.
    private struct PreparedScene {
        let reds: [CGFloat]
        let greens: [CGFloat]
        let blues: [CGFloat]
        let symbol: CGImage?
    }

    @MainActor
    private static func prepare(scene: LiveScene) -> PreparedScene {
        var reds: [CGFloat] = []
        var greens: [CGFloat] = []
        var blues: [CGFloat] = []
        for color in scene.colors {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
            reds.append(r); greens.append(g); blues.append(b)
        }
        // Render the SF Symbol once, at exact pixel size (scale 1).
        var symbolImage: CGImage?
        if let symbol = UIImage(systemName: scene.symbol)?
            .withTintColor(.white, renderingMode: .alwaysOriginal) {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let side: CGFloat = 260
            let rendered = UIGraphicsImageRenderer(
                size: CGSize(width: side, height: side), format: format
            ).image { _ in
                symbol.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
            }
            symbolImage = rendered.cgImage
        }
        return PreparedScene(reds: reds, greens: greens, blues: blues,
                             symbol: symbolImage)
    }

    static func export(scene: LiveScene) async throws -> (image: URL, video: URL) {
        let prepared = await prepare(scene: scene)
        let size = CGSize(width: 720, height: 1280)
        let identifier = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory
        let imageURL = folder.appendingPathComponent("live-\(identifier).jpg")
        let videoURL = folder.appendingPathComponent("live-\(identifier).mov")
        try? FileManager.default.removeItem(at: imageURL)
        try? FileManager.default.removeItem(at: videoURL)

        // Still image (middle frame), tagged with the Live Photo identifier
        // in the Maker Apple dictionary, key "17" (ContentIdentifier).
        guard let still = renderImage(prepared: prepared, size: size, progress: 0.5),
              let destination = CGImageDestinationCreateWithURL(
                imageURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ExportError.couldNotRender
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyMakerAppleDictionary: ["17": identifier],
            kCGImageDestinationLossyCompressionQuality: 0.9
        ]
        CGImageDestinationAddImage(destination, still, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ExportError.couldNotRender
        }

        // 3-second video with the same identifier in its metadata.
        let writer = try AVAssetWriter(outputURL: videoURL, fileType: .mov)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height)
            ])

        let identifierItem = AVMutableMetadataItem()
        identifierItem.key = AVMetadataKey.quickTimeMetadataKeyContentIdentifier as NSString
        identifierItem.keySpace = .quickTimeMetadata
        identifierItem.dataType = kCMMetadataBaseDataType_UTF8 as String
        identifierItem.value = identifier as NSString
        writer.metadata = [identifierItem]

        guard writer.canAdd(input) else {
            throw ExportError.couldNotWrite("Video track was rejected.")
        }
        writer.add(input)

        // Timed still-image-time metadata track (required for Live Photos).
        let metadataAdaptor = stillImageTimeAdaptor()
        if let metadataAdaptor, writer.canAdd(metadataAdaptor.assetWriterInput) {
            writer.add(metadataAdaptor.assetWriterInput)
        }

        guard writer.startWriting() else {
            throw ExportError.couldNotWrite(writer.error?.localizedDescription ?? "")
        }
        writer.startSession(atSourceTime: .zero)

        let fps: Int32 = 30
        let totalFrames = 90
        // Mark the middle frame (matching the still image) as still-image time.
        if let metadataAdaptor {
            let item = AVMutableMetadataItem()
            item.key = "com.apple.quicktime.still-image-time" as NSString
            item.keySpace = .quickTimeMetadata
            item.dataType = kCMMetadataBaseDataType_SInt8 as String
            item.value = 0 as NSNumber
            let range = CMTimeRange(
                start: CMTime(value: CMTimeValue(totalFrames / 2), timescale: fps),
                duration: CMTime(value: 1, timescale: fps))
            metadataAdaptor.append(AVTimedMetadataGroup(items: [item], timeRange: range))
            metadataAdaptor.assetWriterInput.markAsFinished()
        }

        for frame in 0..<totalFrames {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else {
                    throw ExportError.couldNotWrite(
                        writer.error?.localizedDescription ?? "Writer stopped.")
                }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            guard let buffer = makePixelBuffer(adaptor: adaptor, size: size) else {
                throw ExportError.couldNotRender
            }
            drawFrame(prepared: prepared, size: size,
                      progress: Double(frame) / Double(totalFrames),
                      into: buffer)
            let time = CMTime(value: CMTimeValue(frame), timescale: fps)
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw ExportError.couldNotWrite(
                    writer.error?.localizedDescription ?? "Frame append failed.")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw ExportError.couldNotWrite(writer.error?.localizedDescription ?? "")
        }
        return (imageURL, videoURL)
    }

    private static func stillImageTimeAdaptor() -> AVAssetWriterInputMetadataAdaptor? {
        let spec: [NSString: Any] = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as NSString:
                "mdta/com.apple.quicktime.still-image-time",
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as NSString:
                kCMMetadataBaseDataType_SInt8
        ]
        var desc: CMFormatDescription?
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault,
            metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [spec] as CFArray,
            formatDescriptionOut: &desc)
        guard status == noErr, let desc else { return nil }
        let input = AVAssetWriterInput(mediaType: .metadata,
                                       outputSettings: nil,
                                       sourceFormatHint: desc)
        input.expectsMediaDataInRealTime = false
        return AVAssetWriterInputMetadataAdaptor(assetWriterInput: input)
    }

    // MARK: - Core Graphics rendering (thread-safe, exact pixel size)

    private static func makeContext(width: Int, height: Int,
                                    data: UnsafeMutableRawPointer?,
                                    bytesPerRow: Int) -> CGContext? {
        CGContext(data: data,
                  width: width, height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                      | CGBitmapInfo.byteOrder32Big.rawValue)
    }

    private static func renderImage(prepared: PreparedScene, size: CGSize,
                                    progress: Double) -> CGImage? {
        guard let context = makeContext(width: Int(size.width),
                                        height: Int(size.height),
                                        data: nil, bytesPerRow: 0) else { return nil }
        draw(prepared: prepared, size: size, progress: progress, in: context)
        return context.makeImage()
    }

    private static func makePixelBuffer(
        adaptor: AVAssetWriterInputPixelBufferAdaptor,
        size: CGSize) -> CVPixelBuffer? {
        if let pool = adaptor.pixelBufferPool {
            var buffer: CVPixelBuffer?
            if CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
               let buffer {
                return buffer
            }
        }
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height),
                                  kCVPixelFormatType_32ARGB,
                                  attributes as CFDictionary,
                                  &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }

    private static func drawFrame(prepared: PreparedScene, size: CGSize,
                                  progress: Double, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = makeContext(
            width: Int(size.width), height: Int(size.height),
            data: CVPixelBufferGetBaseAddress(buffer),
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer)) else { return }
        draw(prepared: prepared, size: size, progress: progress, in: context)
    }

    private static func draw(prepared: PreparedScene, size: CGSize,
                             progress: Double, in cg: CGContext) {
        // Opaque background first (pixel buffers are reused from a pool).
        cg.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        cg.fill(CGRect(origin: .zero, size: size))

        var components: [CGFloat] = []
        for i in prepared.reds.indices {
            components += [prepared.reds[i], prepared.greens[i], prepared.blues[i], 1]
        }
        if let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colorComponents: components, locations: nil,
            count: prepared.reds.count) {
            let shift = CGFloat((sin(progress * .pi * 2) + 1) / 2)
            cg.drawLinearGradient(
                gradient,
                start: CGPoint(x: size.width * 0.2, y: size.height * (1 - shift * 0.4)),
                end: CGPoint(x: size.width * 0.8, y: size.height * (shift * 0.3)),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        cg.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.55)
        for i in 0..<60 {
            let x = CGFloat((i * 67) % Int(size.width))
            let y = CGFloat((i * 113 + Int(progress * 500)) % Int(size.height))
            let r = CGFloat(2 + (i % 4))
            cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
        }
        if let symbol = prepared.symbol {
            let side: CGFloat = 260
            cg.draw(symbol, in: CGRect(x: (size.width - side) / 2,
                                       y: (size.height - side) / 2,
                                       width: side, height: side))
        }
    }
}
