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
enum LivePhotoExporter {
    static func export(scene: LiveScene) async throws -> (image: URL, video: URL) {
        let size = CGSize(width: 720, height: 1280)
        let identifier = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory
        let imageURL = folder.appendingPathComponent("live-\(identifier).jpg")
        let videoURL = folder.appendingPathComponent("live-\(identifier).mov")
        try? FileManager.default.removeItem(at: videoURL)

        // Still image (middle frame), tagged with the Live Photo identifier.
        let still = renderFrame(scene: scene, size: size, progress: 0.5)
        guard let cgImage = still.cgImage,
              let destination = CGImageDestinationCreateWithURL(
                imageURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw URLError(.cannotCreateFile)
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyMakerAppleDictionary: ["17": identifier]
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw URLError(.cannotCreateFile) }

        // 3-second looping video with the same identifier in its metadata.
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

        let metadata = AVMutableMetadataItem()
        metadata.identifier = AVMetadataIdentifier(rawValue: "com.apple.quicktime.content.identifier")
        metadata.dataType = kCMMetadataBaseDataType_UTF8 as String
        metadata.value = identifier as NSString
        writer.metadata = [metadata]

        guard writer.canAdd(input) else { throw URLError(.cannotCreateFile) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? URLError(.cannotCreateFile) }
        writer.startSession(atSourceTime: .zero)

        let fps: Int32 = 30
        let totalFrames = 90
        for frame in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            let image = renderFrame(scene: scene, size: size,
                                    progress: Double(frame) / Double(totalFrames))
            guard let buffer = pixelBuffer(from: image, size: size) else { continue }
            let time = CMTime(value: CMTimeValue(frame), timescale: fps)
            adaptor.append(buffer, withPresentationTime: time)
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? URLError(.cannotCreateFile)
        }
        return (imageURL, videoURL)
    }

    private static func renderFrame(scene: LiveScene, size: CGSize, progress: Double) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let uiColors = scene.colors.map { UIColor($0).cgColor }
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: uiColors as CFArray, locations: nil)!
            let shift = CGFloat((sin(progress * .pi * 2) + 1) / 2)
            cg.drawLinearGradient(gradient,
                                  start: CGPoint(x: size.width * 0.2, y: size.height * shift * 0.4),
                                  end: CGPoint(x: size.width * 0.8, y: size.height * (1 - shift * 0.3)),
                                  options: [])
            cg.setFillColor(UIColor.white.withAlphaComponent(0.55).cgColor)
            for i in 0..<60 {
                let x = CGFloat((i * 67) % Int(size.width))
                let y = CGFloat((i * 113 + Int(progress * 500)) % Int(size.height))
                let r = CGFloat(2 + (i % 4))
                cg.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
            }
            let symbol = UIImage(systemName: scene.symbol)?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            if let symbol {
                let side: CGFloat = 260
                symbol.draw(in: CGRect(x: (size.width - side) / 2,
                                       y: (size.height - side) / 2,
                                       width: side, height: side))
            }
        }
    }

    private static func pixelBuffer(from image: UIImage, size: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        guard CVPixelBufferCreate(kCFAllocatorDefault, Int(size.width), Int(size.height),
                                  kCVPixelFormatType_32ARGB, attributes as CFDictionary,
                                  &buffer) == kCVReturnSuccess,
              let pixelBuffer = buffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue),
              let cgImage = image.cgImage else { return nil }
        context.draw(cgImage, in: CGRect(origin: .zero, size: size))
        return pixelBuffer
    }
}
