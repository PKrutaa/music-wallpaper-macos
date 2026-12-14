import AppKit

struct Track: Equatable {
    var id: String
    var title: String
    var artist: String
    var album: String
    /// Seconds.
    var duration: Double
}

/// What's playing in Spotify or Music. Driven by the notifications both apps broadcast on
/// every play, pause, skip and track change, so nothing polls while the Mac is unlocked.
final class NowPlaying: ObservableObject {
    @Published private(set) var app: PlayerApp?
    @Published private(set) var track: Track?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var isPlaying = false

    private var artworkTask: Task<Void, Never>?
    private var anchorPosition: Double = 0
    private var anchorDate = Date()

    func position(at date: Date = Date()) -> Double {
        isPlaying ? anchorPosition + date.timeIntervalSince(anchorDate) : anchorPosition
    }

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(spotifyChanged(_:)),
                           name: .init("com.spotify.client.PlaybackStateChanged"), object: nil)
        center.addObserver(self, selector: #selector(musicChanged(_:)),
                           name: .init("com.apple.Music.playerInfo"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(playerQuit(_:)),
                           name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        refresh(.spotify)
        if !isPlaying { refresh(.music, onlyIfPlaying: track != nil) }
    }

    // MARK: Controls

    func playPause() { send("playpause") }
    func next() { send("next track") }
    func previous() { send("previous track") }

    @Published private(set) var favorite: Bool?
    @Published private var pendingFavoriteID: String?
    var favoriteIsPending: Bool { pendingFavoriteID != nil }
    private var favoriteConfirmation: Task<Void, Never>?
    struct Output: Identifiable {
        let id: Int32
        let name: String
        let selected: Bool
    }

    func toggleFavorite() {
        guard app == .music, let id = track?.id, let previous = favorite, !favoriteIsPending else { return }
        let requested = !previous
        guard Script.setMusicFavorite(requested, for: id) else { refreshFavorite(); return }
        pendingFavoriteID = id
        favorite = requested
        // Music accepts cloud writes before its current track reflects the change.
        favoriteConfirmation = Task { @MainActor [weak self] in
            for delay in [250, 500, 1_000, 2_000, 4_000, 8_000] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, self.app == .music, self.track?.id == id, self.pendingFavoriteID == id else { return }
                if Script.musicFavorite(for: id) == requested {
                    self.pendingFavoriteID = nil
                    return
                }
            }
            guard let self, self.pendingFavoriteID == id else { return }
            self.pendingFavoriteID = nil
            self.refreshFavorite()
        }
    }

    func refreshFavorite() {
        let id = app == .music ? track?.id : nil
        if let id, pendingFavoriteID == id { return }
        favoriteConfirmation?.cancel()
        favoriteConfirmation = nil
        if pendingFavoriteID != nil { pendingFavoriteID = nil }
        let current = id.flatMap { Script.musicFavorite(for: $0) }
        if current != favorite { favorite = current }
    }

    func audioOutputs() -> [Output] {
        guard app == .music, let list = Script.tell(.music, """
            set rows to {}
            repeat with d in (every AirPlay device whose available is true and supports audio is true)
                set end of rows to {id of d, name of d, selected of d}
            end repeat
            return rows
            """), list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).compactMap { index in
            guard let row = list.item(index), let id = row.item(1)?.int32Value,
                  let name = row.item(2)?.stringValue else { return nil }
            return Output(id: id, name: name, selected: row.item(3)?.booleanValue == true)
        }
    }

    func selectOutput(_ output: Output) -> Bool {
        guard app == .music else { return false }
        return Script.tell(.music, "set current AirPlay devices to {AirPlay device id " + String(output.id) + "}") != nil
    }

    func seek(to seconds: Double) {
        guard let track, seconds.isFinite else { return }
        let position = min(max(0, seconds), track.duration)
        send("set player position to " + String(position))
        syncPosition()
    }

    private func send(_ command: String) {
        guard let app else { return }
        Script.tell(app, command)
    }

    /// Re-reads the playhead, which the notifications don't always include (e.g. after a seek).
    func syncPosition() {
        refreshFavorite()
        guard let app, let position = Script.tell(app, "player position")?.doubleValue else { return }
        anchorPosition = position
        anchorDate = Date()
    }

    // MARK: Notifications

    @objc private func spotifyChanged(_ note: Notification) { refresh(.spotify) }
    @objc private func musicChanged(_ note: Notification) { refresh(.music) }

    @objc private func playerQuit(_ note: Notification) {
        guard let application = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = application.bundleIdentifier, let source = PlayerApp(rawValue: id) else { return }
        clear(source)
    }

    /// Reads the current state directly, for when Coverlock starts after the music did.
    private func refresh(_ source: PlayerApp, onlyIfPlaying: Bool = false) {
        let idProperty = source == .spotify ? "id" : "persistent ID"
        let script = """
        if player state is stopped then return {}
        set t to current track
        return {\(idProperty) of t, name of t, artist of t, album of t, duration of t, player position, player state as text}
        """
        guard let result = Script.tell(source, script), result.numberOfItems == 7 else { clear(source); return }
        let playing = result.item(7)?.stringValue == "playing"
        if onlyIfPlaying && !playing { return }
        let wasPlaying = source == app && isPlaying
        let duration = result.item(5)?.doubleValue ?? 0
        let track = Track(
            id: result.item(1)?.stringValue ?? "",
            title: result.item(2)?.stringValue ?? "",
            artist: result.item(3)?.stringValue ?? "",
            album: result.item(4)?.stringValue ?? "",
            // Spotify reports milliseconds, Music reports seconds.
            duration: duration.isFinite && duration >= 0 && duration < 1e12 ? (source == .spotify ? duration / 1000 : duration) : 0
        )
        update(source, track: track, playing: playing, position: result.item(6)?.doubleValue)
        if wasPlaying && !playing {
            refresh(source == .spotify ? .music : .spotify, onlyIfPlaying: true)
        }
    }

    private func update(_ source: PlayerApp, track new: Track, playing: Bool, position: Double?) {
        // A pause from one app shouldn't take over while the other one is playing.
        if let app, app != source, isPlaying, !playing { return }

        let changed = new != track || source != app
        anchorPosition = position ?? (changed ? 0 : self.position())
        anchorDate = Date()
        app = source
        isPlaying = playing
        if changed {
            artwork = nil
            track = new
            artworkTask?.cancel()
            loadArtwork(source, track: new)
        }
        if position == nil { syncPosition() } else { refreshFavorite() }
    }

    private func clear(_ source: PlayerApp) {
        guard app == source else { return }
        artworkTask?.cancel()
        app = nil
        track = nil
        artwork = nil
        isPlaying = false
        refreshFavorite()
        refresh(source == .spotify ? .music : .spotify)
    }

    // MARK: Artwork

    func retryMissingArtwork() {
        guard artwork == nil, let app, let track else { return }
        artworkTask?.cancel()
        loadArtwork(app, track: track)
    }

    private func loadArtwork(_ source: PlayerApp, track: Track) {
        if source == .music {
            let read = "if (count of artworks of current track) > 0 then return data of artwork 1 of current track"
            if let data = Script.tell(.music, read)?.data, let image = NSImage(data: data), image.isValid {
                artwork = image
                return
            }
        }
        artworkTask = Task { @MainActor [weak self] in
            let data: Data?
            switch source {
            case .spotify:
                guard let info = Script.tell(.spotify, "set t to current track\nreturn {id of t, artwork url of t}"),
                      info.item(1)?.stringValue == track.id, let string = info.item(2)?.stringValue,
                      let url = URL(string: string), url.scheme == "https" else { return }
                data = try? await URLSession.shared.data(from: url).0
            case .music:
                data = try? await ArtworkCatalog.shared.coverData(for: track)
            }
            guard !Task.isCancelled, let self, self.app == source, self.track == track,
                  let data, let image = NSImage(data: data), image.isValid else { return }
            self.artwork = image
        }
    }
}
