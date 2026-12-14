import AppKit
import ServiceManagement
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    @MainActor private lazy var nativeArt = NativeArt()
    private let nowPlaying = NowPlaying()
    private lazy var lyrics = LyricsStore(nowPlaying: nowPlaying)
    private lazy var lockScreen = LockScreenController(nowPlaying: nowPlaying, lyrics: lyrics)
    private let shortcut = AlbumLockShortcut()
    private var shortcutSubscription: AnyCancellable?
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        Settings.register()
        nowPlaying.start()
        nativeArt.start(nowPlaying)
        lyrics.start()
        lockScreen.setLyricsBackdrop = { [weak self] in self?.nativeArt.setLyricsBackdrop($0) }
        lockScreen.saverAttached = { [weak self] in self?.nativeArt.saverAttached == true }
        lockScreen.start()
        shortcutSubscription = nowPlaying.$track.sink { [weak self] track in
            self?.shortcut?.setActive(Settings.enabled && Settings.backdrop == .overlay && track != nil)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Coverlock")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func applicationWillTerminate(_ notification: Notification) { nativeArt.stop() }

    private func updateShortcut() {
        shortcut?.setActive(Settings.enabled && Settings.backdrop == .overlay && nowPlaying.track != nil)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let playing = nowPlaying.track.map { "\($0.title) — \($0.artist)" } ?? "Nothing playing"
        menu.addItem(withTitle: playing, action: nil, keyEquivalent: "")
        menu.addItem(.separator())

        menu.addItem(item("Show on lock screen", checked: Settings.enabled) { [weak self] in
            Settings.enabled.toggle()
            self?.updateShortcut()
        })
        menu.addItem(item("Show lyrics", checked: Settings.lyrics) { Settings.lyrics.toggle() })

        let background = NSMenuItem(title: "Background", action: nil, keyEquivalent: "")
        let backgrounds = NSMenu()
        for backdrop in Backdrop.allCases {
            backgrounds.addItem(item(backdrop.title, checked: Settings.backdrop == backdrop) {
                Settings.backdrop = backdrop
                self.updateShortcut()
            })
        }
        background.submenu = backgrounds
        menu.addItem(background)

        menu.addItem(item("Start screen saver", checked: false) { [weak self] in
            self?.lockScreen.startSelectedScreenSaver()
        })
        let preview = item("Preview for 10 seconds", checked: false) { [weak self] in self?.lockScreen.preview() }
        preview.isEnabled = nowPlaying.track != nil
        menu.addItem(preview)
        menu.addItem(.separator())

        let loginItem = SMAppService.mainApp
        menu.addItem(item("Open at login", checked: loginItem.status == .enabled) {
            do {
                if loginItem.status == .enabled { try loginItem.unregister() } else { try loginItem.register() }
            } catch {
                NSLog("Coverlock: login item change failed: \(error)")
            }
        })
        menu.addItem(withTitle: "Quit Coverlock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func item(_ title: String, checked: Bool, action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, action: action)
        item.state = checked ? .on : .off
        return item
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func run() { handler() }
}
