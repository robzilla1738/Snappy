import AppKit
import ScreenCaptureKit
import UniformTypeIdentifiers

/// A display frozen at the moment a shortcut was pressed, so menus, hovers and tooltips survive selection.
struct ScreenSnapshot {
    let screen: NSScreen
    let image: CGImage

    var scale: CGFloat { CGFloat(image.width) / screen.frame.width }

    /// `rect` is in points from the display's top-left corner, the space the selection overlay works in.
    func cropped(to rect: CGRect) -> CGImage? {
        image.cropping(to: rect.applying(CGAffineTransform(scaleX: scale, y: scale)).integral)
    }
}

struct ScreenSelection {
    let snapshot: ScreenSnapshot
    let rect: CGRect
    /// The app and window under the selection, for the capture's caption.
    let source: String
}

/// Another app's window on one display. `frame` is in points from the display's top-left corner.
struct ScreenWindow {
    let frame: CGRect
    /// The owning app and the window's title, such as "Safari — Apple".
    let title: String
}

enum ScreenCapturer {
    /// Snappy's own windows are left out, so the tray never shows up in a capture.
    static func snapshots(on target: NSScreen? = nil) async throws -> [ScreenSnapshot] {
        let content = try await SCShareableContent.current
        var snapshots: [ScreenSnapshot] = []
        for display in content.displays {
            guard let screen = NSScreen.screens.first(where: { $0.displayID == display.displayID }),
                  target == nil || target == screen else { continue }
            let configuration = SCStreamConfiguration()
            configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
            configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
            configuration.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: content.filter(for: display),
                configuration: configuration
            )
            snapshots.append(ScreenSnapshot(screen: screen, image: image))
        }
        return snapshots
    }

    /// Other apps' windows on `screen`, front to back.
    static func windows(on screen: NSScreen) -> [ScreenWindow] {
        let display = CGDisplayBounds(screen.displayID)
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.compactMap { window in
            guard window[kCGWindowLayer as String] as? Int == 0,
                  window[kCGWindowOwnerPID as String] as? pid_t != ProcessInfo.processInfo.processIdentifier,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds)
            else { return nil }
            let visible = frame.intersection(display).offsetBy(dx: -display.minX, dy: -display.minY)
            guard visible.width >= 40, visible.height >= 40 else { return nil }
            let names = [kCGWindowOwnerName, kCGWindowName].compactMap { window[$0 as String] as? String }.filter { !$0.isEmpty }
            // Brackets and line breaks would cut short the Markdown caption the title ends up in.
            return ScreenWindow(frame: visible, title: names.joined(separator: " — ").replacing(/[\[\]\r\n]+/, with: " "))
        }
    }
}

extension SCShareableContent {
    func filter(for display: SCDisplay) -> SCContentFilter {
        let snappy = applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        return SCContentFilter(display: display, excludingApplications: snappy, exceptingWindows: [])
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID
    }

    static var underPointer: NSScreen? {
        screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? main
    }
}

extension CGImage {
    /// `scale` records the display density, so a Retina capture opens at its on-screen size.
    nonisolated func writePNG(to url: URL, scale: CGFloat = 1) throws {
        let density = 72 * scale
        let properties = [kCGImagePropertyDPIWidth: density, kCGImagePropertyDPIHeight: density] as CFDictionary
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url])
        }
        CGImageDestinationAddImage(destination, self, properties)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url])
        }
    }
}
