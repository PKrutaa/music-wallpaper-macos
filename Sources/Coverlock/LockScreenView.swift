import SwiftUI

/// Everything drawn on the lock screen. The system clock sits in roughly the top quarter
/// and the profile picture and password field in the bottom fifth, so the player lives in
/// the band between them.
struct LockScreenView: View {
    @ObservedObject var nowPlaying: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    let backdrop: Backdrop
    private var showLyrics: Bool { lyrics.isEnabled }
    /// The screen size, passed in rather than read from a GeometryReader so the layout is
    /// identical in the lock screen window and in `ImageRenderer` snapshots.
    @State private var motionURL: URL?
    @State private var readyURL: URL?
    private var expanded: Bool { backdrop == .overlay && !showLyrics && motionURL != nil && readyURL == motionURL }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionKey: String {
        guard !reduceMotion, nowPlaying.app == .music, let t = nowPlaying.track else { return "" }
        return t.artist + "|" + t.album
    }
    let size: CGSize
    var revealLogin: (() -> Void)? = nil

    var body: some View {
        ZStack {
            if backdrop == .overlay {
                CoverBackdrop(size: size, artwork: nowPlaying.artwork, expanded: !showLyrics, motionURL: motionURL, playing: nowPlaying.isPlaying) { url, ready in
                    if url == motionURL { readyURL = ready ? url : nil }
                }
                    // A square cover filling a wide screen is taller than it; pin it to the
                    // screen so it doesn't stretch the stack and push everything up.
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    // Full screen, edge to edge. This window sits above the system lock
                    // screen, so the password field is hidden underneath; typing still goes to
                    // it (this window never takes keystrokes) and Touch ID still works.
                // The overlay hides the system clock, so draw one in its place.
                LockClock(height: size.height)
                    .position(x: size.width / 2, y: size.height * 0.15)
            }
            if let track = nowPlaying.track, showLyrics {
                let panel = LyricsStage.size(in: size)
                LyricsStage(track: track, music: nowPlaying, lyrics: lyrics, motionURL: motionURL)
                    .frame(width: panel.width, height: panel.height)
                    .position(x: size.width / 2, y: size.height / 2)
            } else if let track = nowPlaying.track {
                let bounds = CGRect(origin: .zero, size: size)
                let panel = CompactLayout.panel(in: bounds)
                if !expanded {
                    let poster = CompactLayout.poster(nowPlaying.artwork?.size ?? CGSize(width: 1, height: 1), in: bounds)
                    Cover(image: nowPlaying.artwork, size: min(poster.width, poster.height),
                          motionURL: backdrop == .off ? motionURL : nil, playing: nowPlaying.isPlaying)
                        .position(x: poster.midX, y: size.height - poster.midY)
                }
                CompactPlayer(track: track, nowPlaying: nowPlaying)
                    .frame(width: panel.width, height: panel.height)
                    .position(x: panel.midX, y: size.height - panel.midY)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottomTrailing) {
            if let revealLogin {
                Button("Show Mac login", systemImage: "lock", action: revealLogin)
                    .buttonStyle(.glass)
                    .padding(20)
            }
        }
        .animation(.easeInOut(duration: 0.5), value: nowPlaying.track?.id)
        .task(id: motionKey) {
            readyURL = nil
            motionURL = nil
            guard !motionKey.isEmpty, let track = nowPlaying.track else { return }
            let url = try? await ArtworkCatalog.shared.motionURL(for: track)
            if !Task.isCancelled { motionURL = url }
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

private struct CoverBackdrop: View {
    let size: CGSize
    let artwork: NSImage?
    let expanded: Bool
    let motionURL: URL?
    let playing: Bool
    let readiness: (URL, Bool) -> Void

    var body: some View {
        ZStack {
            Color.black
            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    // Oversized so the blur's soft edges fall outside the screen.
                    .scaleEffect(1.3)
                    .blur(radius: 90, opaque: true)
                    .saturation(1.25)
                    .transition(.opacity)
            }
            Color.black.opacity(0.28)
        }
        .frame(width: size.width, height: size.height)
        .overlay {
            if expanded, let motionURL {
                MotionLayer(url: motionURL, playing: playing, readiness: { readiness(motionURL, $0) })
                    .id(motionURL)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
    }
}

private struct LockClock: View {
    let height: CGFloat

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 12) {
                Text(context.date, format: .dateTime.hour().minute()).monospacedDigit().fontWeight(.light)
                Text(context.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated)).fontWeight(.semibold)
            }.font(.system(size: max(18, height * 0.036)))
        }
    }
}

struct CompactPlayer: View {
    let track: Track
    @ObservedObject var nowPlaying: NowPlaying

    var showsControls = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let scale = min(1, geometry.size.width / CompactLayout.playerSize.width,
                            geometry.size.height / CompactLayout.playerSize.height)
            VStack(spacing: 6) {
                Text(track.title)
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 32)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) {
                        if showsControls {
                            Image(systemName: "waveform")
                                .symbolEffect(.variableColor.iterative, isActive: nowPlaying.isPlaying && !reduceMotion)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                let detail = [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " — ")
                if !detail.isEmpty {
                    Text(detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.85)
                }
                if showsControls {
                    Progress(nowPlaying: nowPlaying, duration: track.duration)
                    Controls(nowPlaying: nowPlaying)
                }
            }
            .padding(16)
            .frame(width: 424)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(showsControls ? 0 : 0.8), radius: 3, y: 1)
            .glassEffect(showsControls ? .regular : .identity, in: .rect(cornerRadius: 26))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showsControls)
            .scaleEffect(scale, anchor: .top)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
        }
    }
}

struct Cover: View {
    let image: NSImage?
    let size: CGFloat
    let motionURL: URL?
    let playing: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.04, style: .continuous)
                .fill(.white.opacity(0.12))
            Image(systemName: "music.note")
                .font(.system(size: size * 0.28))
                .opacity(0.5)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            }
        }
        .overlay { if let motionURL { MotionLayer(url: motionURL, playing: playing).allowsHitTesting(false) } }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.04, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 32, y: 18)
        .animation(.easeInOut(duration: 0.4), value: image)
    }
}

struct Progress: View {
    @ObservedObject var nowPlaying: NowPlaying
    let duration: Double

    var labelsBelow = false
    @State private var scrub: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let position = scrub ?? min(max(nowPlaying.position(at: context.date), 0), max(duration, 0))
            let slider =
                Slider(value: Binding(get: { position }, set: { scrub = $0 }),
                       in: 0...max(duration, 1), onEditingChanged: { editing in
                    if !editing, let scrub {
                        nowPlaying.seek(to: scrub)
                        self.scrub = nil
                    }
                })
                .disabled(duration <= 0)
                .accessibilityLabel("Playback position")
            if labelsBelow {
                VStack(spacing: 2) {
                    slider
                    HStack {
                        Text(Self.format(position))
                        Spacer()
                        Text("−" + Self.format(duration - position))
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(Self.format(position))
                    slider
                    Text("−" + Self.format(duration - position))
                }
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    private static func format(_ seconds: Double) -> String {
        let total = seconds.isFinite && seconds < 1e12 ? Int(max(seconds, 0)) : 0
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct Controls: View {
    @State private var picking = false
    @State private var outputs: [NowPlaying.Output] = []
    @State private var error = false
    @ObservedObject var nowPlaying: NowPlaying
    var spread = false

    var body: some View {
        VStack(spacing: 4) {
        HStack(spacing: 6) {
            if nowPlaying.app == .music, nowPlaying.favorite != nil {
                button(nowPlaying.favorite == true ? "star.fill" : "star", size: 20, action: nowPlaying.toggleFavorite)
                    .disabled(nowPlaying.favoriteIsPending)
                    .accessibilityLabel(nowPlaying.favorite == true ? "Remove from favorites" : "Add to favorites")
            }
            button("backward.fill", size: 24, action: nowPlaying.previous)
            button(nowPlaying.isPlaying ? "pause.fill" : "play.fill", size: 38, action: nowPlaying.playPause)
            button("forward.fill", size: 24, action: nowPlaying.next)
            if nowPlaying.app == .music {
                button("airplayaudio", size: 20) {
                    picking.toggle()
                    if picking { outputs = nowPlaying.audioOutputs(); error = false }
                }.accessibilityLabel("Audio output")
            }
        }
        if picking && nowPlaying.app == .music {
            ScrollView {
                VStack {
                    if outputs.isEmpty { Text("No audio outputs available").font(.caption) }
                    ForEach(outputs) { output in
                        Button {
                            if nowPlaying.selectOutput(output) { picking = false }
                            else { error = true }
                        } label: {
                            HStack { Text(output.name); if output.selected { Image(systemName: "checkmark") } }
                        }.buttonStyle(.plain)
                    }
                    if error { Text("Music couldn’t switch to this audio output.").font(.caption) }
                }
            }.frame(height: 54)
        }
        }
    }

    private func button(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(minWidth: spread ? 30 : 48, maxWidth: spread ? .infinity : 48, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
