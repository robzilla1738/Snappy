import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Full-screen selection over frozen displays: drag an area, or press Space and click a window.
@Observable final class SelectionOverlay {
    enum Purpose {
        case screenshot, recording
    }

    fileprivate var picksWindows = false

    @ObservationIgnored private var panels: [NSPanel] = []
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private let onDismiss: () -> Void

    init(
        snapshots: [ScreenSnapshot],
        purpose: Purpose,
        onSelect: @escaping (ScreenSelection) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.onDismiss = onDismiss

        panels = snapshots.map { snapshot in
            let windows = ScreenCapturer.windows(on: snapshot.screen)
            let panel = OverlayPanel(contentRect: snapshot.screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.animationBehavior = .none
            panel.hidesOnDeactivate = false
            panel.hasShadow = false
            panel.contentView = FirstClickHostingView(rootView: SelectionView(
                overlay: self,
                snapshot: snapshot,
                windowFrames: windows.map(\.frame),
                purpose: purpose
            ) { [unowned self] rect, keepsSelecting in
                let center = CGPoint(x: rect.midX, y: rect.midY)
                let source = windows.first { $0.frame.contains(center) }?.title ?? ""
                onSelect(ScreenSelection(snapshot: snapshot, rect: rect, source: source))
                if !keepsSelecting { dismiss() }
            })
            panel.setFrame(snapshot.screen.frame, display: true)
            panel.orderFrontRegardless()
            return panel
        }
        panels.first { $0.frame.contains(NSEvent.mouseLocation) }?.makeKey()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] event in
            switch Int(event.keyCode) {
            case kVK_Escape: dismiss()
            case kVK_Space: picksWindows.toggle()
            default: return event
            }
            return nil
        }
    }

    func dismiss() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        panels.forEach { $0.orderOut(nil) }
        panels = []
        onDismiss()
    }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

struct SelectionView: View {
    let overlay: SelectionOverlay
    let snapshot: ScreenSnapshot
    let windowFrames: [CGRect]
    let purpose: SelectionOverlay.Purpose
    let onSelect: (_ rect: CGRect, _ keepsSelecting: Bool) -> Void

    @State var dragged: CGRect?
    @State private var pointer: CGPoint?
    @State private var flash: CGRect?

    /// Laid over the glass, so its labels stay readable when the screen behind is bright.
    private static let shade = Color.black.opacity(0.4)

    private var bounds: CGRect { CGRect(origin: .zero, size: snapshot.screen.frame.size) }

    private var highlight: CGRect? {
        guard overlay.picksWindows else { return dragged }
        return pointer.flatMap { point in windowFrames.first { $0.contains(point) } }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Image(decorative: snapshot.image, scale: snapshot.scale)
            Dim(hole: highlight)
                .fill(.black.opacity(0.4), style: FillStyle(eoFill: true))
            if let highlight {
                Rectangle()
                    .strokeBorder(.white, lineWidth: 1)
                    .overlay(alignment: .bottomTrailing) { sizeLabel(for: highlight) }
                    .frame(width: highlight.width, height: highlight.height)
                    .offset(x: highlight.minX, y: highlight.minY)
            }
            if let flash {
                Rectangle()
                    .fill(.white.opacity(0.6))
                    .frame(width: flash.width, height: flash.height)
                    .offset(x: flash.minX, y: flash.minY)
                    .transition(.opacity)
            }
        }
        .frame(width: bounds.width, height: bounds.height)
        .overlay(alignment: .bottom) {
            hints
                .padding(.bottom, 56)
                .opacity(dragged == nil ? 1 : 0)
        }
        .contentShape(.rect)
        .gesture(selecting)
        .onContinuousHover { phase in
            if case .active(let location) = phase { pointer = location } else { pointer = nil }
        }
        .pointerStyle(.rectSelection)
        .ignoresSafeArea()
        // The screen behind is dimmed, so the glass controls always take their dark form.
        .environment(\.colorScheme, .dark)
    }

    private var selecting: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                pointer = drag.location
                guard !overlay.picksWindows else { return }
                dragged = CGRect(
                    x: min(drag.startLocation.x, drag.location.x),
                    y: min(drag.startLocation.y, drag.location.y),
                    width: abs(drag.location.x - drag.startLocation.x),
                    height: abs(drag.location.y - drag.startLocation.y)
                ).integral.intersection(bounds)
            }
            .onEnded { _ in
                defer { dragged = nil }
                guard let highlight, highlight.width >= 8, highlight.height >= 8 else { return }
                let keepsSelecting = purpose == .screenshot && NSEvent.modifierFlags.contains(.shift)
                onSelect(highlight, keepsSelecting)
                guard keepsSelecting else { return }
                flash = highlight
                Task { withAnimation(.easeOut(duration: 0.4)) { flash = nil } }
            }
    }

    private func sizeLabel(for rect: CGRect) -> some View {
        Text("\(Int(rect.width)) × \(Int(rect.height))")
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Self.shade, in: .capsule)
            .glassEffect(.regular, in: .capsule)
            .fixedSize()
            // Sits below the selection, or inside it when the selection reaches the bottom of the screen.
            .offset(y: rect.maxY > bounds.height - 40 ? -8 : 32)
            .padding(.trailing, rect.maxY > bounds.height - 40 ? 8 : 0)
    }

    private var hints: some View {
        HStack(spacing: 16) {
            Text(overlay.picksWindows ? "Click a window" : purpose == .recording ? "Drag to record" : "Drag to capture")
            hint(key: "space", overlay.picksWindows ? "area" : "window")
            if purpose == .screenshot { hint(key: "⇧", "keep capturing") }
            hint(key: "esc", "cancel")
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Self.shade, in: .capsule)
        .glassEffect(.regular, in: .capsule)
        .allowsHitTesting(false)
    }

    private func hint(key: String, _ label: String) -> some View {
        HStack(spacing: 6) {
            Text(key)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(.white.opacity(0.2), in: .rect(cornerRadius: 4))
            Text(label)
                .foregroundStyle(.white.opacity(0.8))
        }
    }
}

private nonisolated struct Dim: Shape {
    let hole: CGRect?

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        if let hole { path.addRect(hole) }
        return path
    }
}
