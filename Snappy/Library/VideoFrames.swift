import AVFoundation

nonisolated enum VideoFrames {
    /// Writes evenly spaced stills, about one per second and at most twelve, so AI tools can read a recording.
    @concurrent static func extract(from video: URL, into directory: URL) async throws {
        let asset = AVURLAsset(url: video)
        let seconds = try await asset.load(.duration).seconds
        let count = min(12, max(2, Int(seconds.rounded(.up))))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for index in 0..<count {
            let time = CMTime(seconds: seconds * (Double(index) + 0.5) / Double(count), preferredTimescale: 600)
            let frame = try await generator.image(at: time).image
            try frame.writePNG(to: directory.appending(path: String(format: "%02d.png", index + 1)))
        }
    }
}
