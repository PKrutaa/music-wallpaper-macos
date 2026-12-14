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
    var saverAttached: () -> Bool = { false }
    private var recovery: Task<Void, Never>?
    private var displaysAsleep = false
    private var fallbackCovers: [NSWindow] = []
    private var isLocked = false
    private let loginUI = LoginUIVisibility()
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
        center.addObserver(forName: MotionSignal.changed, object: nil, queue: .main) { [weak self] _ in
            self?.syncMotion()
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            workspace.publisher(for: event).receive(on: RunLoop.main).sink { [weak self] _ in
                self?.displaysAsleep = true
                self?.recovery?.cancel()
            }.store(in: &subscriptions)
        }
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.publisher(for: event).receive(on: RunLoop.main).sink { [weak self] _ in
                guard let self else { return }
                self.displaysAsleep = false
                self.restoreAfterWake()
            }.store(in: &subscriptions)
        }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isLocked, !self.displaysAsleep, self.sessionLocked else { return }
                self.dismiss()
                self.present(onLockScreen: true)
            }.store(in: &subscriptions)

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
            guard let self, !self.displaysAsleep else { return }
            self.nowPlaying.syncPosition()
            if self.sessionLocked { self.syncFallback() }
        }
    }

    private var sessionLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    private func restoreAfterWake() {
        if sessionLocked {
            if isLocked { recoverBackdrop() } else { locked() }
        } else if isLocked {
            unlocked()
        }
    }

    private func recoverBackdrop() {
        recovery?.cancel()
        guard isLocked, !displaysAsleep, Settings.enabled, Settings.backdrop == .overlay,
              nowPlaying.track != nil else { return }
        recovery = Task { @MainActor [weak self] in
            for delay in [150, 350, 750, 1500, 3000] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, self.isLocked, !self.displaysAsleep, self.sessionLocked,
                      self.nowPlaying.track != nil, Settings.enabled, Settings.backdrop == .overlay else { return }
                self.syncFallback()
                if delay == 1500 { self.nowPlaying.retryMissingArtwork() }
                if self.fallbackCovers.isEmpty && self.nowPlaying.artwork != nil { return }
            }
        }
    }

    // Waking to the native login screen can skip the screen saver entirely.
    // Keep the backup artwork click-through and outside the native login areas.
    private func syncFallback() {
        syncMotion()
        guard Settings.enabled, Settings.backdrop == .overlay, !windows.isEmpty,
              !lyrics.isEnabled, !saverAttached() else {
            removeFallbackCovers()
            return
        }
        guard fallbackCovers.isEmpty else { return }
        for (screen, controls) in zip(NSScreen.screens, windows) {
            let frame = screen.frame
            let panel = CompactLayout.panel(in: frame)
            let rect = CGRect(x: frame.minX, y: panel.minY, width: frame.width,
                              height: frame.height * 2 / 3 - (panel.minY - frame.minY))
            let window = LockScreenWindow(screen: screen)
            let host = NSHostingView(rootView: FallbackCover(music: nowPlaying, screenSize: frame.size))
            host.sizingOptions = []
            window.contentView = host
            window.setFrame(rect, display: false)
            window.ignoresMouseEvents = true
            SkyLight.shared.attach(window)
            window.order(.below, relativeTo: controls.windowNumber)
            fallbackCovers.append(window)
        }
    }

    private func removeFallbackCovers() {
        for window in fallbackCovers {
            SkyLight.shared.detach(window)
            window.close()
        }
        fallbackCovers.removeAll()
    }

    func startSelectedScreenSaver() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let engine = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
        NSWorkspace.shared.openApplication(at: engine, configuration: configuration) { _, error in
            if let error { NSLog("Coverlock: screen saver launch failed: %@", error.localizedDescription) }
        }
    }

    private func syncMotion() {
        guard isLocked, !displaysAsleep, !lyrics.isEnabled, Settings.backdrop == .overlay else { return }
        let active = Set(NSScreen.screens.compactMap { MotionSignal(screen: $0) }.filter(\.isActive))
        if loginUI.animatedDisplays != active { loginUI.animatedDisplays = active }
    }

    private func loginUIChanged(visible: Bool) {
        guard loginUI.isVisible != visible else { return }
        if !visible { syncMotion() }
        loginUI.isVisible = visible
        guard isLocked, !lyrics.isEnabled else { return }
        for window in windows { window.ignoresMouseEvents = !visible }
    }

    private func unlocked() {
        NSLog("Coverlock: screen unlocked")
        isLocked = false
        loginUI.isVisible = false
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

        if onLockScreen {
            setLyricsBackdrop?(lyrics.isEnabled && backdrop == .overlay)
            syncMotion()
        }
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
                let host = FirstMouseHostingView(rootView: LockControls(
                    music: nowPlaying, lyrics: lyrics, loginUI: loginUI, signal: MotionSignal(screen: screen)))
                host.sizingOptions = []
                window.contentView = host
                window.setFrame(panel, display: false)
            } else {
                window.contentView = FirstMouseHostingView(rootView: LockScreenView(
                    nowPlaying: nowPlaying, lyrics: lyrics, backdrop: backdrop,
                    size: screen.frame.size))
            }
            window.ignoresMouseEvents = onLockScreen && !lyrics.isEnabled && !loginUI.isVisible
            window.alphaValue = 0
            window.orderFrontRegardless()
            if onLockScreen { SkyLight.shared.attach(window) }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.22
                window.animator().alphaValue = 1
            }
            windows.append(window)
        }
        if onLockScreen { recoverBackdrop() }
        NSLog("Coverlock: showing on \(windows.count) screen(s), lockScreen=\(onLockScreen), background=\(backdrop.rawValue)")
    }

    private func dismiss() {
        recovery?.cancel()
        recovery = nil
        removeFallbackCovers()
        for window in windows {
            SkyLight.shared.detach(window)
            window.orderOut(nil)
            window.close()
        }
        windows = []
        loginUI.animatedDisplays = []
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

private final class LoginUIVisibility: ObservableObject {
    @Published var isVisible = false
    @Published var animatedDisplays: Set<MotionSignal> = []
}

private struct FallbackCover: View {
    @ObservedObject var music: NowPlaying
    let screenSize: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motionURL: URL?

    var body: some View {
        let bounds = CGRect(origin: .zero, size: screenSize)
        let poster = CompactLayout.poster(CGSize(width: 1, height: 1), in: bounds)
        let album = music.app == .music && !reduceMotion ? music.track?.album : nil
        GeometryReader { area in
            ZStack(alignment: .top) {
                if let image = music.artwork {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: area.size.width, height: area.size.height)
                        .clipped()
                        .blur(radius: 65, opaque: true)
                        .overlay(Color.black.opacity(0.26))
                        .mask(LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.23),
                            .init(color: .black, location: 0.70),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom))
                }
                Cover(image: music.artwork, size: poster.width, motionURL: motionURL, playing: music.isPlaying)
                    .position(x: area.size.width / 2, y: screenSize.height * 2 / 3 - poster.midY)
            }
            .frame(width: area.size.width, height: area.size.height)
            .clipped()
        }
        .task(id: album.map { (music.track?.artist ?? "") + "|" + $0 }) {
            motionURL = nil
            guard album != nil, let track = music.track else { return }
            let url = try? await ArtworkCatalog.shared.motionURL(for: track)
            if !Task.isCancelled { motionURL = url }
        }
    }
}

private struct LockControls: View {
    @ObservedObject var music: NowPlaying
    @ObservedObject var lyrics: LyricsStore
    @ObservedObject var loginUI: LoginUIVisibility
    let signal: MotionSignal?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motionURL: URL?

    var body: some View {
        if let track = music.track {
            Group {
                if lyrics.isEnabled {
                    LyricsStage(track: track, music: music, lyrics: lyrics, motionURL: motionURL)
                } else {
                    let animated = signal.map(loginUI.animatedDisplays.contains) ?? false
                    let hidden = animated && !loginUI.isVisible
                    ZStack {
                        if !hidden {
                            CompactPlayer(track: track, nowPlaying: music, showsControls: loginUI.isVisible)
                                .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: hidden)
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
