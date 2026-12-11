import Foundation

enum MotionURL {
    static func isSpotifyCanvas(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "canvaz.scdn.co" && url.user == nil && url.password == nil
            && url.port == nil && url.pathExtension == "mp4"
    }

    static func isAllowed(_ url: URL) -> Bool {
        isSpotifyCanvas(url) || (url.scheme == "https" && url.host == "mvod.itunes.apple.com" && url.pathExtension == "m3u8")
    }
}
