import AVFoundation
import SwiftUI

enum MotionSource: Equatable {
    case music(artist: String, album: String)
    case spotify(id: String)

    init?(app: PlayerApp?, track: Track?, reduceMotion: Bool) {
        guard !reduceMotion, let app, let track else { return nil }
        switch app {
        case .music: self = .music(artist: track.artist, album: track.album)
        case .spotify: self = .spotify(id: track.id)
        }
    }

    func url(for track: Track) async throws -> URL? {
        switch self {
        case .music: return try await ArtworkCatalog.shared.motionURL(for: track)
        case .spotify(let id): return try await SpotifyCanvas.shared.video(for: id)
        }
    }
}

actor ArtworkCatalog {
    static let shared = ArtworkCatalog()
    private var hits: [String: URL] = [:]

    private struct Song: Decodable {
        let collectionName, artistName: String
        let collectionViewUrl, artworkUrl100: URL?
    }

    private var lastAlbum: Song?
    private var searches: [TrackKey: Task<Song?, Error>] = [:]

    private struct TrackKey: Hashable {
        let title, artist, album: String
    }

    private func album(for track: Track) async throws -> Song? {
        guard !track.album.isEmpty, !track.artist.isEmpty else { return nil }
        if let lastAlbum, lastAlbum.collectionName == track.album, lastAlbum.artistName == track.artist {
            return lastAlbum
        }
        let key = TrackKey(title: track.title, artist: track.artist, album: track.album)
        if let search = searches[key] { return try await search.value }
        let search = Task { try await Self.search(track) }
        searches[key] = search
        defer { searches[key] = nil }
        let result = try await search.value
        if let result { lastAlbum = result }
        return result
    }

    private static func search(_ track: Track) async throws -> Song? {
        var query = URLComponents(string: "https://itunes.apple.com/search")!
        query.queryItems = [
            URLQueryItem(name: "term", value: track.artist + " " + track.title),
            URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US"),
            URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "limit", value: "40")
        ]
        struct Results: Decodable { let results: [Song] }
        let (data, _) = try await URLSession.shared.data(from: query.url!)
        let results = try JSONDecoder().decode(Results.self, from: data)
        return results.results.first {
            $0.collectionName.localizedCaseInsensitiveCompare(track.album) == .orderedSame &&
            $0.artistName.localizedCaseInsensitiveCompare(track.artist) == .orderedSame
        }
    }

    func coverData(for track: Track) async throws -> Data? {
        guard let original = try await album(for: track)?.artworkUrl100,
              original.scheme == "https", original.host?.hasSuffix(".mzstatic.com") == true else { return nil }
        var sizes = [original]
        if original.lastPathComponent == "100x100bb.jpg" {
            sizes.insert(original.deletingLastPathComponent().appendingPathComponent("1200x1200bb.jpg"), at: 0)
        }
        for url in sizes {
            try Task.checkCancellation()
            if let (data, response) = try? await URLSession.shared.data(from: url),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 {
                return data
            }
        }
        return nil
    }

    func motionURL(for track: Track) async throws -> URL? {
        let key = track.artist + "|" + track.album
        if let url = hits[key] { return url }
        guard let page = try await album(for: track)?.collectionViewUrl,
              page.scheme == "https", page.host == "music.apple.com" else { return nil }
        try Task.checkCancellation()
        let (html, _) = try await URLSession.shared.data(from: page)
        let text = String(decoding: html, as: UTF8.self)
        // Match the album header's own motion artwork, excluding recommended albums and previews.
        guard let start = text.range(of: #""videoArtwork":{"dictionary":{"motionDetailSquare":{"#),
              let end = text[start.upperBound...].range(of: #"}},"cropStyle""#),
              let range = text[start.upperBound..<end.lowerBound].range(of: #"https://mvod\.itunes\.apple\.com/[^" ]+\.m3u8"#, options: .regularExpression),
              let url = URL(string: String(text[range])) else { return nil }
        hits[key] = url
        return url
    }
}

struct MotionLayer: NSViewRepresentable {
    let url: URL
    let playing: Bool
    var readiness: ((Bool) -> Void)? = nil
    class Host: NSView {
        let video = AVPlayerLayer()
        let player = AVQueuePlayer()
        var loop: AVPlayerLooper?
        var readiness: ((Bool) -> Void)?
        var source: URL?
        var observation: NSKeyValueObservation?
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            video.videoGravity = .resizeAspectFill
            video.opacity = 0
            player.isMuted = true
            video.player = player
            layer?.addSublayer(video)
            observation = video.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
                DispatchQueue.main.async {
                    layer.opacity = layer.isReadyForDisplay ? 1 : 0
                    self?.readiness?(layer.isReadyForDisplay)
                }
            }
        }
        required init?(coder: NSCoder) { nil }
        override func layout() { super.layout(); video.frame = bounds }
    }
    func makeNSView(context: Context) -> Host { Host(frame: .zero) }
    func updateNSView(_ view: Host, context: Context) {
        view.readiness = readiness
        if view.source != url {
            view.loop?.disableLooping()
            view.player.removeAllItems()
            view.source = url
            view.loop = AVPlayerLooper(player: view.player, templateItem: AVPlayerItem(url: url))
        }
        if playing { view.player.play() } else { view.player.pause() }
    }
    static func dismantleNSView(_ view: Host, coordinator: ()) {
        view.readiness = nil
        view.player.pause()
        view.loop?.disableLooping()
        view.loop = nil
        view.player.removeAllItems()
        view.video.player = nil
        view.source = nil
    }
}
