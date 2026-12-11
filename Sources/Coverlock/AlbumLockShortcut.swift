import AppKit
import Carbon
import os

/// Registers just the lock chord. Carbon releases the registration when the process exits.
final class AlbumLockShortcut {
    private typealias LoginAction = @convention(c) () -> OSStatus
    private let startSaver: LoginAction
    private let lockSession: LoginAction
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let logger = Logger(subsystem: "com.krabduke.coverlock", category: "shortcut")

    init?() {
        guard let framework = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/A/login", RTLD_LOCAL | RTLD_LAZY),
              let start = dlsym(framework, "SACScreenSaverStartNow"),
              let lock = dlsym(framework, "SACLockScreenImmediate") else { return nil }
        startSaver = unsafeBitCast(start, to: LoginAction.self)
        lockSession = unsafeBitCast(lock, to: LoginAction.self)
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
                  key.signature == 0x434c434b, key.id == 1 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<AlbumLockShortcut>.fromOpaque(context).takeUnretainedValue().lock()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return nil }
    }

    func setActive(_ active: Bool) {
        if !active, let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        } else if active && hotKey == nil {
            let status = RegisterEventHotKey(UInt32(kVK_ANSI_Q), UInt32(cmdKey | controlKey),
                EventHotKeyID(signature: 0x434c434b, id: 1), GetApplicationEventTarget(), UInt32(kEventHotKeyExclusive), &hotKey)
            logger.notice("Chord registration: \(status)")
        }
    }

    private func lock() {
        let saverStatus = startSaver()
        let lockStatus = lockSession()
        logger.notice("Lock chord: saver=\(saverStatus), lock=\(lockStatus)")
        if lockStatus != noErr {
            setActive(false)
            let alert = NSAlert()
            alert.messageText = "O macOS não confirmou o bloqueio"
            alert.informativeText = "Use Control + Command + Q novamente para acionar o bloqueio do sistema."
            alert.runModal()
        }
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}
