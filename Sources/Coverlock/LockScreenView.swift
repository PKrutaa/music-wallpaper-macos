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
                Player(motionURL: backdrop == .overlay && !showLyrics ? nil : motionURL, track: track, nowPlaying: nowPlaying, lyrics: lyrics,
                       expanded: expanded, coverSize: min(size.height * 0.3, 380))
                    .frame(maxWidth: min(size.width * 0.8, 1040))
                    // With the overlay nothing sits at the bottom, so centre the player in the
                    // space under the clock. Otherwise keep it clear of the password field.
                    .position(x: size.width / 2, y: size.height * (backdrop == .overlay ? (expanded ? 0.78 : 0.58) : 0.5))
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottomTrailing) {
            if let revealLogin {
                Button("Mostrar login do Mac", systemImage: "lock", action: revealLogin)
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

struct Player: View {
    let motionURL: URL?
    let track: Track
    @ObservedObject var nowPlaying: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    let expanded: Bool
    let coverSize: CGFloat
    var cardWidth: CGFloat? = nil

    var body: some View {
        VStack(spacing: 18) {
            if !expanded { Cover(image: nowPlaying.artwork, size: coverSize, motionURL: motionURL, playing: nowPlaying.isPlaying) }
            VStack(spacing: 6) {
                Text(track.title).font(.headline).lineLimit(1).padding(.horizontal, 32)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) {
                        Image(systemName: "waveform")
                            .symbolEffect(.variableColor.iterative, isActive: nowPlaying.isPlaying)
                            .foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                Text(track.artist).foregroundStyle(.secondary).lineLimit(1)
                Progress(nowPlaying: nowPlaying, duration: track.duration)
                Controls(nowPlaying: nowPlaying)
            }
            .padding(16)
            .frame(width: cardWidth ?? max(320, coverSize * 1.65))
            .glassEffect(.regular, in: .rect(cornerRadius: 26))
            .offset(y: min(24, coverSize * 0.08))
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
                .accessibilityLabel("Posição na música")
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
            if nowPlaying.app == .music {
                button(nowPlaying.favorite == true ? "star.fill" : "star", size: 20, action: nowPlaying.toggleFavorite)
                    .accessibilityLabel(nowPlaying.favorite == true ? "Remover dos favoritos" : "Favoritar")
            }
            button("backward.fill", size: 24, action: nowPlaying.previous)
            button(nowPlaying.isPlaying ? "pause.fill" : "play.fill", size: 38, action: nowPlaying.playPause)
            button("forward.fill", size: 24, action: nowPlaying.next)
            if nowPlaying.app == .music {
                button("airplayaudio", size: 20) {
                    picking.toggle()
                    if picking { outputs = nowPlaying.audioOutputs(); error = false }
                }.accessibilityLabel("Saída de áudio")
            }
        }
        if picking && nowPlaying.app == .music {
            ScrollView {
                VStack {
                    if outputs.isEmpty { Text("Nenhuma saída disponível").font(.caption) }
                    ForEach(outputs) { output in
                        Button {
                            if nowPlaying.selectOutput(output) { picking = false }
                            else { error = true }
                        } label: {
                            HStack { Text(output.name); if output.selected { Image(systemName: "checkmark") } }
                        }.buttonStyle(.plain)
                    }
                    if error { Text("O Música não conseguiu selecionar essa saída.").font(.caption) }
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
