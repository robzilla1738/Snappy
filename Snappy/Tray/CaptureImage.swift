import AVFoundation
import SwiftUI

/// A capture scaled to fit, on a neutral well. Recordings show their first frame.
struct CaptureImage: View {
    let capture: Capture
    /// The longest side to decode, in pixels. Keeps large screenshots cheap to show small.
    let maxPixelSize: Int

    @State private var image: CGImage?
    @State private var hasFailed = false

    private static let thumbnails: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else if hasFailed {
                Image(systemName: capture.isVideo ? "video.slash" : "photo")
                    .foregroundStyle(.tertiary)
            }
            if capture.isVideo, image != nil {
                Image(systemName: "play.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(.black.opacity(0.55), in: .circle)
            }
        }
        .task(id: capture.url) {
            hasFailed = false
            image = nil
            do {
                let key = "\(maxPixelSize):\(capture.id)" as NSString
                if let cached = Self.thumbnails.object(forKey: key) {
                    image = cached
                    return
                }
                let result = try await Self.load(capture, maxPixelSize: maxPixelSize)
                try Task.checkCancellation()
                if maxPixelSize <= 400 {
                    Self.thumbnails.setObject(result, forKey: key, cost: result.bytesPerRow * result.height)
                }
                image = result
            } catch {
                if !Task.isCancelled { hasFailed = true }
            }
        }
        .onDisappear { image = nil }
    }

    @concurrent private nonisolated static func load(_ capture: Capture, maxPixelSize: Int) async throws -> CGImage {
        try Task.checkCancellation()
        if capture.isVideo {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: capture.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            return try await generator.image(at: .zero).image
        }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(capture.url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
        else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: capture.url])
        }
        return image
    }
}
