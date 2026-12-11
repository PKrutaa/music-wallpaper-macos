import AppKit
import Combine
import SwiftUI

/// Shows the player on every screen while the Mac is locked and something is loaded in
/// Spotify or Music, and hides it again on unlock.
final class LockScreenController {
    private let nowPlaying: NowPlaying
    private let lyrics: LyricsStore
    private var windows: [NSWindow] = []
    var setLyricsBackdrop: ((Bool) -> Void)?
    private var isLocked = false
    private var loginUIVisible = false
    private var previewTimer: Timer?
    private var resyncTimer: Timer?
    private var subscriptions: Set<AnyCancellable> = []

    private var isActive: Bool { isLocked || previewTimer != nil }

    init(nowPlaying: NowPlaying, lyrics: LyricsStore) {
        self.nowPlaying = nowPlaying
        self.lyrics = lyrics
    }

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.locked()
        }
        center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            self?.unlocked()
        }

        center.addObserver(forName: .init("com.apple.screenLockUIIsShown"), object: nil, queue: .main) { [weak self] _ in
            self?.loginUIChanged(visible: true)
        }
        center.addObserver(forName: .init("com.apple.screenLockUIIsHidden"), object: nil, queue: .main) { [weak self] _ in
            self?.loginUIChanged(visible: false)
        }

        lyrics.$isEnabled.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isLocked else { return }
                self.dismiss()
                self.present(onLockScreen: true)
            }
            .store(in: &subscriptions)

        // @Published fires before the value changes; hop a run loop turn to read the new one.
        nowPlaying.$track.map { $0?.id }.removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.trackChanged() }
            .store(in: &subscriptions)
    }

    /// Shows the lock screen player over the desktop for a few seconds, without locking.
    func preview() {
        endPreview()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) { [weak self] _ in
            self?.endPreview()
        }
        present(onLockScreen: false)
    }

    private func endPreview() {
        guard previewTimer != nil else { return }
        previewTimer?.invalidate()
        previewTimer = nil
        if !isLocked { dismiss() }
    }

    private func locked() {
        NSLog("Coverlock: screen locked")
        guard !isLocked else { return }
        endPreview()
        isLocked = true
        present(onLockScreen: true)
        // The playhead can drift from seeks that don't post a notification; keep lyrics honest.
        resyncTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, self.nowPlaying.isPlaying else { return }
            self.nowPlaying.syncPosition()
        }
    }

    func startSelectedScreenSaver() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let engine = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
        NSWorkspace.shared.openApplication(at: engine, configuration: configuration) { _, error in
            if let error { NSLog("Coverlock: screen saver launch failed: %@", error.localizedDescription) }
        }
    }

    private func loginUIChanged(visible: Bool) {
        guard loginUIVisible != visible else { return }
        loginUIVisible = visible
        guard isLocked, !lyrics.isEnabled else { return }
        for window in windows { setVisible(visible, window: window) }
    }

    private func setVisible(_ visible: Bool, window: NSWindow) {
        window.ignoresMouseEvents = !visible
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.22
            window.animator().alphaValue = visible ? 1 : 0
        }
    }

    private func unlocked() {
        NSLog("Coverlock: screen unlocked")
        isLocked = false
        loginUIVisible = false
        resyncTimer?.invalidate()
        resyncTimer = nil
        dismiss()
    }

    private func trackChanged() {
        guard isActive else { return }
        if nowPlaying.track == nil {
            dismiss()
        } else if windows.isEmpty {
            present(onLockScreen: isLocked)
        }
    }

    private func present(onLockScreen: Bool) {
        guard Settings.enabled, windows.isEmpty, nowPlaying.track != nil else { return }
        if onLockScreen && !SkyLight.shared.isAvailable { return }

        let backdrop = Settings.backdrop

        if onLockScreen { setLyricsBackdrop?(lyrics.isEnabled && backdrop == .overlay) }
        for screen in NSScreen.screens {
            let window = LockScreenWindow(screen: screen)
            if onLockScreen {
                let frame = screen.frame
                let panel: CGRect
                if lyrics.isEnabled {
                    let size = LyricsStage.size(in: frame.size)
                    panel = CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                                   width: size.width, height: size.height)
                } else {
                    panel = CompactLayout.panel(in: frame)
                }
                let host = FirstMouseHostingView(rootView: LockControls(music: nowPlaying, lyrics: lyrics))
                host.sizingOptions = []
                window.contentView = host
                window.setFrame(panel, display: false)
            } else {
                window.contentView = FirstMouseHostingView(rootView: LockScreenView(
                    nowPlaying: nowPlaying, lyrics: lyrics, backdrop: backdrop,
                    size: screen.frame.size))
            }
            window.alphaValue = 0
            window.orderFrontRegardless()
            if onLockScreen { SkyLight.shared.attach(window) }
            if onLockScreen && !lyrics.isEnabled {
                setVisible(loginUIVisible, window: window)
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.4
                    window.animator().alphaValue = 1
                }
            }
            windows.append(window)
        }
        NSLog("Coverlock: showing on \(windows.count) screen(s), lockScreen=\(onLockScreen), background=\(backdrop.rawValue)")
    }

    private func dismiss() {
        for window in windows {
            SkyLight.shared.detach(window)
            window.orderOut(nil)
            window.close()
        }
        windows = []
        setLyricsBackdrop?(false)
    }
}

/// Borderless, never key: keystrokes on the lock screen always go to the password field,
/// so Coverlock can never see what is typed there.
private final class LockScreenWindow: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        level = .screenSaver
        canBecomeVisibleWithoutLogin = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets the play/skip buttons respond to the first click on a window that is never key.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct LockControls: View {
    @ObservedObject var music: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motionURL: URL?

    var body: some View {
        if let track = music.track {
            Group {
                if lyrics.isEnabled {
                    LyricsStage(track: track, music: music, lyrics: lyrics, motionURL: motionURL)
                } else {
                    Player(motionURL: nil, track: track, nowPlaying: music, lyrics: lyrics,
                           expanded: true, coverSize: 230, cardWidth: 424)
                        .fixedSize()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .environment(\.colorScheme, .dark)
            .task(id: lyrics.isEnabled && !reduceMotion && music.app == .music ? track.artist + "|" + track.album : "") {
                motionURL = nil
                guard lyrics.isEnabled, !reduceMotion, music.app == .music else { return }
                let url = try? await ArtworkCatalog.shared.motionURL(for: track)
                if !Task.isCancelled { motionURL = url }
            }
        }
    }
}
