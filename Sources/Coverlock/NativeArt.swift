import AppKit
import Combine

@MainActor final class NativeArt {
    private struct State: Codable, Equatable {
        var playing = false
        var lyricsBackdrop = false
        var image: String?
        var motion: String?
    }
    private let directory = URL.applicationSupportDirectory.appending(path: "Coverlock/NativeArt")
    private var subscription: AnyCancellable?
    private var task: Task<Void, Never>?
    private var source: MotionSource?
    private var previousImage: NSImage?
    private var state = State()
    private var published: State?

    func start(_ music: NowPlaying) {
        subscription = Publishers.CombineLatest3(music.$track, music.$artwork, music.$isPlaying)
            .debounce(for: .milliseconds(0), scheduler: RunLoop.main)
            .sink { [weak self, weak music] track, image, playing in
                guard let self else { return }
                let next = MotionSource(app: music?.app, track: track,
                                        reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                if next != self.source {
                    self.task?.cancel()
                    self.source = next
                    self.state.motion = nil
                    if let track, let next {
                        self.task = Task {
                            do {
                                let url = try await next.url(for: track)
                                guard !Task.isCancelled, self.source == next else { return }
                                self.state.motion = url?.absoluteString
                                self.publish()
                            } catch {
                                if !Task.isCancelled { self.source = nil }
                            }
                        }
                    }
                }
                self.state.playing = playing
                do {
                    try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true,
                                                           attributes: [.posixPermissions: 0o700])
                    if image !== self.previousImage {
                        var name: String?
                        if let raw = image?.tiffRepresentation,
                           let jpeg = NSBitmapImageRep(data: raw)?.representation(using: .jpeg, properties: [:]) {
                            let id = UUID().uuidString
                            try jpeg.write(to: self.directory.appending(path: id + ".jpg"), options: .atomic)
                            name = id
                        }
                        self.state.image = name
                        self.previousImage = image
                    }
                    self.publish()
                } catch { NSLog("Coverlock: native artwork update failed: %@", error.localizedDescription) }
            }
    }

    func setLyricsBackdrop(_ enabled: Bool) {
        state.lyricsBackdrop = enabled
        publish()
    }

    private func publish() {
        guard state != published else { return }
        do {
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
        task?.cancel()
        state = State()
        publish()
    }
}
