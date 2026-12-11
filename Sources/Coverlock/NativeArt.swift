import AppKit
import Combine

@MainActor final class NativeArt {
    private struct State: Codable, Equatable {
        var playing = false
        var lyricsBackdrop = false
        var image: String?
        var motion: String?
    }
    private let directory: URL
    private let resolve: (MotionSource, Track) async throws -> URL?
    private var subscription: AnyCancellable?
    private var task: Task<Void, Never>?
    private var source: MotionSource?
    private var previousImage: NSImage?
    private var state = State()
    private var published: State?

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Coverlock/NativeArt"),
         resolve: @escaping (MotionSource, Track) async throws -> URL? = { try await $0.url(for: $1) }) {
        self.directory = directory
        self.resolve = resolve
    }

    func start(_ music: NowPlaying) {
        subscription = Publishers.CombineLatest3(music.$track, music.$artwork, music.$isPlaying)
            .debounce(for: .milliseconds(0), scheduler: RunLoop.main)
            .sink { [weak self, weak music] track, image, playing in
                let source = MotionSource(app: music?.app, track: track,
                                          reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                self?.update(track: track, source: source, image: image, playing: playing)
            }
    }

    func update(track: Track?, source next: MotionSource?, image: NSImage?, playing: Bool) {
        if next != source {
            task?.cancel()
            task = nil
            source = next
            state.motion = nil
            if let track, let next {
                task = Task {
                    do {
                        let url = try await resolve(next, track)
                        guard !Task.isCancelled, source == next else { return }
                        state.motion = url?.absoluteString
                        publish()
                    } catch {
                        if !Task.isCancelled { source = nil }
                    }
                }
            }
        }
        state.playing = playing
        if image !== previousImage {
            state.image = nil
            previousImage = nil
            if let raw = image?.tiffRepresentation,
               let jpeg = NSBitmapImageRep(data: raw)?.representation(using: .jpeg, properties: [:]) {
                do {
                    try prepareDirectory()
                    let name = UUID().uuidString
                    try jpeg.write(to: directory.appending(path: name + ".jpg"), options: .atomic)
                    state.image = name
                    previousImage = image
                } catch { NSLog("Coverlock: native artwork update failed: %@", error.localizedDescription) }
            }
        }
        // Even if the new cover failed to encode or write, retire the old track.
        publish()
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    func setLyricsBackdrop(_ enabled: Bool) {
        state.lyricsBackdrop = enabled
        publish()
    }

    private func publish() {
        guard state != published else { return }
        do {
            try prepareDirectory()
            try JSONEncoder().encode(state).write(to: directory.appending(path: "state.json"), options: .atomic)
            let clean = published == nil || published?.image != state.image
            published = state
            if clean {
                for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    where file.pathExtension == "jpg" && file.deletingPathExtension().lastPathComponent != state.image {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        } catch { NSLog("Coverlock: native artwork publish failed: %@", error.localizedDescription) }
    }
    func stop() {
        subscription?.cancel()
        subscription = nil
        task?.cancel()
        task = nil
        source = nil
        previousImage = nil
        state = State()
        publish()
    }
}
