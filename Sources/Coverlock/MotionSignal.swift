import AppKit

/// The saver and compact player run in separate processes. A read-only lock
/// lasts only while this display has a video frame, even if the saver exits.
struct MotionSignal: Hashable {
    static let changed = Notification.Name("com.krabduke.coverlock.motionChanged")
    private let path: String

    init?(screen: NSScreen, directory: URL = .applicationSupportDirectory.appending(path: "Coverlock/NativeArt")) {
        guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return nil }
        path = directory.appending(path: "motion-\(id.uint32Value).lock").path
    }

    // Only the app creates the empty file. No media or metadata is written.
    var isActive: Bool {
        let fd = open(path, O_RDONLY | O_CREAT | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return flock(fd, LOCK_EX | LOCK_NB) != 0 && errno == EWOULDBLOCK
    }

    func acquire() -> FileHandle? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_SH | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
}
