import UIKit
import Photos

enum PhotoSaver {
    static func saveImage(from url: URL) async throws {
        let (data, _) = try await URLSession.shared.data(from: url)
        guard let image = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
        try await save(image: image)
    }

    static func save(image: UIImage) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "WallsDaily", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Photo access was not allowed. Enable it in Settings > WallsDaily > Photos."])
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }

    static func saveLivePhoto(imageURL: URL, videoURL: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "WallsDaily", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Photo access was not allowed. Enable it in Settings > WallsDaily > Photos."])
        }
        guard FileManager.default.fileExists(atPath: imageURL.path),
              FileManager.default.fileExists(atPath: videoURL.path) else {
            throw NSError(domain: "WallsDaily", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "The Live Photo files could not be created. Please try again."])
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let photoOptions = PHAssetResourceCreationOptions()
            photoOptions.shouldMoveFile = false
            photoOptions.originalFilename = imageURL.lastPathComponent
            request.addResource(with: .photo, fileURL: imageURL, options: photoOptions)
            let videoOptions = PHAssetResourceCreationOptions()
            videoOptions.shouldMoveFile = false
            videoOptions.originalFilename = videoURL.lastPathComponent
            request.addResource(with: .pairedVideo, fileURL: videoURL, options: videoOptions)
        }
    }
}
