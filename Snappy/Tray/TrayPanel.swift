import AppKit
import SwiftUI

/// The floating window that holds the tray. It never activates Snappy, so the app being captured keeps focus.
final class TrayPanel {
    let panel: NSPanel = KeyablePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let model: AppModel
    private var content: FirstClickHostingView<TrayRoot>!
    private var contentSize = CGSize.zero
    private var screen = NSScreen.main
    private var captureCount = 0

    init(model: AppModel) {
        self.model = model
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none

        content = FirstClickHostingView(rootView: TrayRoot(model: model) { [unowned self] in resize(to: $0) })
        // Only the minimum is taken from SwiftUI: it makes `fittingSize` the tray's size without letting the view resize the window.
        content.sizingOptions = .minSize
        panel.contentView = content
        // AppKit grows the window from its origin when the content's minimum size rises, so it is pinned back to its corner.
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [unowned self] _ in
            MainActor.assumeIsolated { place(panel.frame.size) }
        }
        track()
    }

    /// Re-runs whenever the state it reads changes.
    private func track() {
        withObservationTracking {
            _ = model.preferences.trayEdge
            let count = model.flow.isCapturing ? model.flow.draft.shots.count : model.tray.captures.count
            update(isVisible: model.isTrayVisible, isComposing: model.tray.isComposing, captureCount: count)
        } onChange: { [weak self] in
            Task { @MainActor in self?.track() }
        }
    }

    private func update(isVisible: Bool, isComposing: Bool, captureCount: Int) {
        // The tray follows captures to whichever display they were taken on.
        if captureCount > self.captureCount || !panel.isVisible { screen = .underPointer }
        self.captureCount = captureCount
        place(panel.frame.size)

        if isVisible, !panel.isVisible {
            // A hidden window does not lay out, so it has to be sized before it appears.
            contentSize = content.fittingSize
            place(contentSize)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            panel.animator().alphaValue = 1
        } else if !isVisible, panel.isVisible {
            panel.orderOut(nil)
        }

        if isComposing {
            if !panel.isKeyWindow { panel.makeKey() }
        } else if panel.isKeyWindow {
            // Reordering a key panel is how it hands the keyboard back to the app underneath.
            panel.orderOut(nil)
            if isVisible { panel.orderFrontRegardless() }
        }
    }

    /// Grows at once and shrinks late, so views animating out are never clipped by the window.
    private func resize(to size: CGSize) {
        contentSize = size
        place(CGSize(width: max(panel.frame.width, size.width), height: max(panel.frame.height, size.height)))
        guard panel.frame.size != size else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            if contentSize == size { place(size) }
        }
    }

    private func place(_ size: CGSize) {
        guard let visible = screen?.visibleFrame else { return }
        let x = model.preferences.trayEdge == .right ? visible.maxX - size.width : visible.minX
        let frame = CGRect(origin: CGPoint(x: x, y: visible.minY), size: size)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
}

private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Pins the tray to its corner and reports the size it needs.
private struct TrayRoot: View {
    let model: AppModel
    let onResize: (CGSize) -> Void

    var body: some View {
        TrayView(model: model)
            .padding(12)
            .fixedSize()
            // The panel is rarely the key window, and its buttons should not look switched off when it is not.
            .environment(\.appearsActive, true)
            .onGeometryChange(for: CGSize.self, of: \.size, action: onResize)
            .frame(
                maxWidth: .infinity,
                maxHeight: .infinity,
                alignment: model.preferences.trayEdge == .right ? .bottomTrailing : .bottomLeading
            )
    }
}
