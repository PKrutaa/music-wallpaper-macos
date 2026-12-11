import SwiftUI

/// The middle band leaves the system clock and the native login field accessible.
struct LyricsStage: View {
    let track: Track
    @ObservedObject var music: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    let motionURL: URL?

    static func size(in screen: CGSize) -> CGSize {
        CGSize(width: min(1280, screen.width * 0.86), height: min(640, screen.height * 0.56))
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let gap = min(100, size.width * 0.075)
            let side = max(48, min(size.height - 202, size.width * 0.38))
            let column = min(size.width * 0.43, max(min(280, size.width * 0.43), side))
            HStack(spacing: gap) {
                VStack(alignment: .leading, spacing: 12) {
                    Cover(image: music.artwork, size: side * 0.90, motionURL: motionURL, playing: music.isPlaying)
                        .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 21, weight: .semibold))
                        Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " — "))
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.white.opacity(0.73))
                    }
                    .lineLimit(1)
                    .truncationMode(.tail)
                    Progress(nowPlaying: music, duration: track.duration, labelsBelow: true)
                        .tint(.white)
                    Controls(nowPlaying: music, spread: true)
                        .frame(maxWidth: .infinity)
                }
                .frame(width: column)
                if lyrics.lines.isEmpty {
                    Text(lyrics.isLoading ? "Buscando letra…" : "Letra sincronizada indisponível")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    SyncedVerses(lines: lyrics.lines, music: music)
                        .id(track.id)
                }
            }
            .padding(.horizontal, min(22, size.width * 0.02))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct SyncedVerses: View {
    let lines: [LyricLine]
    @ObservedObject var music: NowPlaying
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            let fontSize = min(38, max(22, geometry.size.width * 0.056))
            TimelineView(.periodic(from: .now, by: 0.2)) { tick in
                let current = LyricsStore.index(in: lines, at: music.position(at: tick.date))
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: fontSize * 0.95) {
                            ForEach(lines.indices, id: \.self) { index in
                                let active = index == current
                                Button {
                                    music.seek(to: lines[index].time)
                                } label: {
                                    Text(lines[index].text.isEmpty ? "♪" : lines[index].text)
                                        .font(.system(size: fontSize, weight: .bold))
                                        .fixedSize(horizontal: false, vertical: true)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .opacity(active ? 1 : contrast == .increased ? 0.78 : 0.56)
                                .blur(radius: active || contrast == .increased ? 0 : 1.1)
                                .accessibilityAddTraits(active ? .isSelected : [])
                                .id(index)
                            }
                        }
                        .padding(.vertical, geometry.size.height * 0.5)
                        .padding(.trailing, 12)
                    }
                    .scrollIndicators(.never)
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                .init(color: .white, location: 0.14),
                                                .init(color: .white, location: 0.86),
                                                .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .onAppear { scroll.scrollTo(current ?? 0, anchor: .center) }
                    .onChange(of: current) { _, next in
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.36)) {
                            scroll.scrollTo(next ?? 0, anchor: .center)
                        }
                    }
                }
            }
        }
    }
}
