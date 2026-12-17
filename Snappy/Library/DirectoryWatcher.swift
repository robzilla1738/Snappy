import CoreServices
import Foundation

/// Reports changes anywhere under a directory, so edits made outside Snappy show up while it runs.
final class DirectoryWatcher {
    fileprivate let onChange: () -> Void
    private var stream: FSEventStreamRef?

    init(url: URL, ignoringOwnChanges: Bool = false, onChange: @escaping () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        // Changes are gathered for half a second, so a burst of writes is reported once.
        let stream = FSEventStreamCreate(
            nil, directoryChanged, &context, [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5,
            FSEventStreamCreateFlags(ignoringOwnChanges ? kFSEventStreamCreateFlagIgnoreSelf : kFSEventStreamCreateFlagNone)
        )!
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    /// Has to be called before the watcher is released: the stream holds an unretained pointer to it.
    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

private nonisolated func directoryChanged(
    _: ConstFSEventStreamRef, info: UnsafeMutableRawPointer?, _: Int, _: UnsafeMutableRawPointer,
    _: UnsafePointer<FSEventStreamEventFlags>, _: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
    // The stream delivers on the main queue.
    MainActor.assumeIsolated { watcher.onChange() }
}
