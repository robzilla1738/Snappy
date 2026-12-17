import CoreGraphics
import Foundation
import Testing

struct MarkupTests {
    private let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    private func screenshot() async throws -> MarkupImage {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        let context = try #require(CGContext(
            data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        // A white top half and blue bottom half expose flips in both the image and overlay.
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 40, width: 120, height: 40))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 40))
        let image = try #require(context.makeImage())
        try image.writePNG(to: url, scale: 2)
        return try await MarkupImage.load(url)
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) throws -> [UInt8] {
        let sample = try #require(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        let context = try #require(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try #require(context.data)
        return Array(UnsafeRawBufferPointer(start: data, count: 4))
    }

    @Test func fittedImageCoordinatesSurviveResizingAndClampAtEdges() async throws {
        let source = try await screenshot()
        let small = CGSize(width: 60, height: 40)
        let large = CGSize(width: 240, height: 160)
        let point = CGPoint(x: 90, y: 20)
        #expect(source.pixelPoint(CGPoint(x: 45, y: 10), in: small) == point)
        #expect(source.pixelPoint(CGPoint(x: 180, y: 40), in: large) == point)
        #expect(source.pixelPoint(CGPoint(x: -10, y: 60), in: small) == CGPoint(x: 0, y: 80))
        #expect(source.pixelPoint(CGPoint(x: 250, y: -5), in: large) == CGPoint(x: 120, y: 0))
    }

    @Test func reverseRedactionCoversFractionalEdgesAndPreservesOriginal() async throws {
        let source = try await screenshot()
        let original = try Data(contentsOf: source.url)
        var mask = MarkupStroke(tool: .redact, color: red, width: 4, start: CGPoint(x: 30.1, y: 20.1))
        #expect(!mask.isVisible)
        mask.extend(to: CGPoint(x: 10.9, y: 5.9))
        let copy = try await source.save([mask])
        let second = try await source.save([mask])
        #expect(copy != second && copy != source.url)
        #expect(copy.deletingLastPathComponent() == source.url.deletingLastPathComponent())
        #expect(copy.pathExtension == "png")
        #expect(try Data(contentsOf: source.url) == original)

        let saved = try await MarkupImage.load(copy)
        #expect(saved.pixels == source.pixels)
        #expect(Capture(url: copy).screenSize?.scale == 2)
        #expect(try pixel(saved.image, x: 10, y: 5) == [0, 0, 0, 255])
        #expect(try pixel(saved.image, x: 30, y: 20) == [0, 0, 0, 255])
        #expect(try pixel(saved.image, x: 31, y: 20) == [255, 255, 255, 255])
        #expect(try pixel(saved.image, x: 10, y: 74) == [0, 0, 255, 255])
    }

    @Test func penArrowAndHollowRectangleUseSelectedInk() async throws {
        let source = try await screenshot()
        var pen = MarkupStroke(tool: .pen, color: red, width: 4, start: CGPoint(x: 5, y: 8))
        pen.extend(to: CGPoint(x: 25, y: 8))
        pen.extend(to: CGPoint(x: 25, y: 15))
        var arrow = MarkupStroke(tool: .arrow, color: red, width: 4, start: CGPoint(x: 5, y: 28))
        arrow.extend(to: CGPoint(x: 45, y: 28))
        var box = MarkupStroke(tool: .rectangle, color: red, width: 4, start: CGPoint(x: 90, y: 30))
        box.extend(to: CGPoint(x: 60, y: 5))
        let copy = try await source.save([pen, arrow, box])
        let saved = try await MarkupImage.load(copy)
        #expect(try pixel(saved.image, x: 15, y: 8) == [255, 0, 0, 255])
        #expect(try pixel(saved.image, x: 25, y: 14) == [255, 0, 0, 255])
        #expect(try pixel(saved.image, x: 20, y: 28) == [255, 0, 0, 255])
        #expect(try pixel(saved.image, x: 31, y: 20) == [255, 0, 0, 255])
        #expect(try pixel(saved.image, x: 60, y: 15) == [255, 0, 0, 255])
        #expect(try pixel(saved.image, x: 75, y: 15) == [255, 255, 255, 255])
    }
}
