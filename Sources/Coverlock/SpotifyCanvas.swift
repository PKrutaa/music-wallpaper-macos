import Foundation

/// Resolves Spotify track IDs using public metadata and an optional loopback service.
actor SpotifyCanvas {
    static let shared = SpotifyCanvas()
    private static let index = URL(string: "https://raw.githubusercontent.com/kywagaha/spotify-canvases/0ffb36dadc713beeccb228cafdd2dd1232fa6493/canvases.json")!
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private var catalog: Task<[String: URL], Error>?

    private var inFlight: (id: String, base: URL, task: Task<URL?, Never>)?

    func video(for trackID: String) async throws -> URL? {
        let id = trackID.hasPrefix("spotify:track:") ? String(trackID.dropFirst("spotify:track:".count)) : trackID
        guard id.utf8.count == 22, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        if let base = Self.localResolver {
            if inFlight?.id != id || inFlight?.base != base {
                inFlight?.task.cancel()
                inFlight = (id, base, Task { await Self.query(base, id: id) })
            }
            if let task = inFlight?.task {
                let video = await task.value
                if inFlight?.task == task { inFlight = nil }
                if let video { return video }
            }
        }
        return try await indexedVideo(for: "spotify:track:" + id)
    }

    // A user can opt into a local metadata service. Only the track ID is sent.
    private static var localResolver: URL? {
        guard let value = UserDefaults.standard.string(forKey: "spotifyCanvasResolver"),
              let url = URL(string: value), ["http", "https"].contains(url.scheme),
              ["127.0.0.1", "[::1]"].contains(url.host), url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return nil }
        return url
    }

    private static func query(_ base: URL, id: String) async -> URL? {
        struct Response: Decodable { let canvas_url: String? }
        let url = base.appendingPathComponent(id)
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        guard let data = try? await jsonData(for: request, limit: 4096),
              let result = try? JSONDecoder().decode(Response.self, from: data),
              let value = result.canvas_url, let video = URL(string: value),
              MotionURL.isSpotifyCanvas(video) else { return nil }
        return video
    }

    private static func jsonData(for request: URLRequest, limit: Int) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= Int64(limit) else {
            bytes.task.cancel()
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else {
                bytes.task.cancel()
                throw URLError(.dataLengthExceedsMaximum)
            }
            data.append(byte)
        }
        return data
    }

    private func indexedVideo(for uri: String) async throws -> URL? {
        if let catalog { return try await catalog.value[uri] }
        let task = Task {
            struct Entry: Decodable { let uri: String; let canvas: String }
            struct Index: Decodable { let canvases: [Entry] }
            let request = URLRequest(url: Self.index, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 8)
            let data = try await Self.jsonData(for: request, limit: 65536)
            let entries = try JSONDecoder().decode(Index.self, from: data).canvases
            var videos: [String: URL] = [:]
            for entry in entries {
                if let url = URL(string: entry.canvas), MotionURL.isSpotifyCanvas(url) {
                    videos[entry.uri] = url
                }
            }
            return videos
        }
        catalog = task
        do { return try await task.value[uri] }
        catch { catalog = nil; throw error }
    }
}
