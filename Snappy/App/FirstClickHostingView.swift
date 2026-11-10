import SwiftUI

/// Hosts SwiftUI in a floating panel, where a click should act right away
/// instead of being spent on giving the panel focus.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
