import AppKit
@main struct CanvasLifetimeTests {
    @MainActor static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        var pending: [String: CheckedContinuation<URL?, Never>] = [:]
        let store = NativeArt(directory: directory) { _, track in
            await withCheckedContinuation { pending[track.id] = $0 }
        }
        func track(_ id: String) -> Track {
            Track(id: id, title: id, artist: "Artist", album: "Album", duration: 60)
        }
        func state() throws -> [String: Any] {
            let data = try Data(contentsOf: directory.appending(path: "state.json"))
            return try JSONSerialization.jsonObject(with: data) as! [String: Any]
        }
        func waitUntil(_ condition: () throws -> Bool) async throws {
            for _ in 0..<200 {
                if try condition() { return }
                try await Task.sleep(for: .milliseconds(5))
            }
            fatalError("Timed out waiting for artwork publication")
        }
        func check(_ condition: @autoclosure () throws -> Bool,
                   file: StaticString = #file, line: UInt = #line) rethrows {
            let result = try condition()
            precondition(result, "Canvas lifecycle check failed", file: file, line: line)
        }
        func cover() -> NSImage {
            NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
                NSColor.red.setFill()
                rect.fill()
                return true
            }
        }
        let first = track("A"), second = track("B"), third = track("C")
        let url = URL(string: "https://canvaz.scdn.co/example.mp4")!
        store.update(track: first, source: .spotify(id: first.id), image: cover(), playing: true)
        try await waitUntil { pending[first.id] != nil }
        let firstCover = try state()["image"] as! String
        store.update(track: second, source: .spotify(id: second.id), image: cover(), playing: true)
        try await waitUntil { pending[second.id] != nil }
        pending.removeValue(forKey: first.id)?.resume(returning: url)
        // Flush the cancelled lookup before checking that it didn't replace the new track.
        try await Task.sleep(for: .milliseconds(10))
        try check(state()["motion"] == nil)
        check(!FileManager.default.fileExists(atPath: directory.appending(path: firstCover + ".jpg").path))
        pending.removeValue(forKey: second.id)?.resume(returning: url)
        try await waitUntil { try state()["motion"] as? String == url.absoluteString }
        store.update(track: third, source: .music(artist: third.artist, album: third.album), image: nil, playing: true)
        try check(state()["motion"] == nil)
        try await waitUntil { pending[third.id] != nil }
        store.update(track: nil, source: nil, image: nil, playing: false)
        try check(state()["motion"] == nil)
        try check(state()["image"] == nil)
        pending.removeValue(forKey: third.id)?.resume(returning: url)
        store.update(track: first, source: .spotify(id: first.id), image: cover(), playing: true)
        try await waitUntil { pending[first.id] != nil }
        store.stop()
        pending.removeValue(forKey: first.id)?.resume(returning: url)
        try await Task.sleep(for: .milliseconds(10))
        try check(state()["motion"] == nil)
        try check(state()["image"] == nil)
        try check(FileManager.default.contentsOfDirectory(atPath: directory.path) == ["state.json"])
        print("Passed current-track publication, previous artwork cleanup, source switch, stop, and exit.")
    }
}
