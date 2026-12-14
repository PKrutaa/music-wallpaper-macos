import AppKit
import AVFoundation
import CoreImage
import ScreenSaver
import VideoToolbox
import os

private let renderLog = Logger(subsystem: "com.krabduke.coverlock.AlbumSaver", category: "display")

@objc(CoverlockSaverExtension) final class SaverExtension: ScreenSaverExtension {}
@objc(CoverlockSaverController) final class SaverController: ScreenSaverViewController {
    override func loadView() {
        let saver = AlbumView(frame: .zero, isPreview: false)!
        saver.autoresizingMask = [.width, .height]
        view = saver
    }

    override func remoteViewSizeChanged(_ size: NSSize, transaction: Any?) -> Bool {
        let result = super.remoteViewSizeChanged(size, transaction: transaction)
        // The host sets its window frame after sending the new view size.
        DispatchQueue.main.async { [weak self] in (self?.view as? AlbumView)?.updateGeometry() }
        return result
    }
}

private final class AlbumView: ScreenSaverView {
    // Composite a complete image into normalized layer bounds. The remote window
    // can keep the primary display’s backing scale even on a different display.
    private let surface = CALayer()
    private var renderSize = CGSize.zero
    private var renderScale: CGFloat = 1
    private let player = AVPlayer()
    private var output: AVPlayerItemVideoOutput?
    private var frameTimer: Timer?
    private var endObserver: NSObjectProtocol?
    private var stateObserver: DispatchSourceFileSystemObject?
    private var timer: Timer?
    private var previous: Data?
    private var motion: URL?
    private var playing = false
    private var imageName: String?
    private var poster: CGImage?
    private static let blurContext = CIContext(options: [.cacheIntermediates: false])
    private static let placeholder = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [CGColor(srgbRed: 0.16, green: 0.16, blue: 0.19, alpha: 1),
                 CGColor(srgbRed: 0.055, green: 0.055, blue: 0.07, alpha: 1)] as CFArray,
        locations: [0, 1])!
    private var ambient: CGImage?
    private var lyricsBackdrop = false
    private var frameImage: CGImage?
    private var signal: MotionSignal?
    private var motionLock: FileHandle? {
        didSet {
            guard oldValue != nil || motionLock != nil else { return }
            try? oldValue?.close()
            DistributedNotificationCenter.default().postNotificationName(
                MotionSignal.changed, object: nil, userInfo: nil, deliverImmediately: true)
        }
    }
    private var loggedFrame = false
    private let directory = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir))
        .appending(path: "Library/Application Support/Coverlock/NativeArt")

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        surface.masksToBounds = true
        surface.actions = ["contents": NSNull(), "contentsGravity": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer = surface
        wantsLayer = true
        player.isMuted = true
        player.actionAtItemEnd = .pause
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        updateGeometry()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateGeometry()
    }

    func updateGeometry() {
        guard let window, !bounds.isEmpty else { return }
        // The saver service receives full-screen window frames in Quartz coordinates.
        // Match by origin and size so equal-sized displays can have different scales.
        let target = NSScreen.screens.first { screen in
            guard let id = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayBounds(id.uint32Value) == window.frame
        }
        let screen = target ?? window.screen
        let scale = screen?.backingScaleFactor ?? window.backingScaleFactor
        let next = isPreview ? nil : screen.flatMap { MotionSignal(screen: $0, directory: directory) }
        guard renderSize != bounds.size || renderScale != scale || signal != next else { return }
        if signal != next {
            motionLock = nil
            signal = next
        }
        renderSize = bounds.size
        renderScale = scale
        updateSurface()
    }

    private func updateSurface() {
        guard renderSize.width > 0, renderSize.height > 0 else { return }
        if !lyricsBackdrop, let frameImage {
            surface.contentsGravity = .resizeAspectFill
            surface.contents = frameImage
            if motionLock == nil { motionLock = signal?.acquire() }
            if !loggedFrame {
                loggedFrame = true
                renderLog.notice("Video filling layer bounds \(Int(self.surface.bounds.width)) x \(Int(self.surface.bounds.height))")
            }
            return
        }
        motionLock = nil
        let width = Int((renderSize.width * renderScale).rounded())
        let height = Int((renderSize.height * renderScale).rounded())
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        let rect = CGRect(origin: .zero, size: renderSize)
        context.scaleBy(x: CGFloat(width) / rect.width, y: CGFloat(height) / rect.height)
        context.drawLinearGradient(Self.placeholder, start: CGPoint(x: rect.minX, y: rect.maxY),
                                   end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
        context.interpolationQuality = .high
        if let ambient {
            let factor = max(rect.width / CGFloat(ambient.width), rect.height / CGFloat(ambient.height))
            let w = CGFloat(ambient.width) * factor, h = CGFloat(ambient.height) * factor
            context.saveGState()
            context.setAlpha(lyricsBackdrop ? 0.55 : 0.74)
            context.draw(ambient, in: CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
            context.restoreGState()
        }
        if !lyricsBackdrop, let poster {
            let dest = CompactLayout.poster(CGSize(width: poster.width, height: poster.height), in: rect)
            let radius = min(dest.width, dest.height) * 0.04
            context.addPath(CGPath(roundedRect: dest, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
            context.draw(poster, in: dest)
        }
        guard let image = context.makeImage() else { return }
        surface.contentsGravity = .resize
        surface.contents = image
        renderLog.notice("Composited poster \(image.width) x \(image.height) into \(Int(rect.width)) x \(Int(rect.height)) points")
    }

    private static func blurred(_ poster: CGImage) -> CGImage? {
        let scale = min(1, 640 / CGFloat(max(poster.width, poster.height)))
        let image = CIImage(cgImage: poster).transformed(by: CGAffineTransform(scaleX: scale, y: scale),
                                                         highQualityDownsample: true)
        let blurred = image.clampedToExtent()
            .applyingGaussianBlur(sigma: max(1, min(image.extent.width, image.extent.height) * 0.11))
            .cropped(to: image.extent)
        return blurContext.createCGImage(blurred, from: image.extent)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stateObserver?.cancel()
        stateObserver = nil
        timer?.invalidate()
        timer = nil
        guard window != nil else {
            previous = nil
            replaceMotion(nil)
            surface.contents = nil
            renderSize = .zero
            return
        }
        updateGeometry()
        watchState()
        refresh()
        // Also recover if the shared directory does not exist at attachment time.
        if stateObserver == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                self.watchState()
                self.refresh()
                if self.stateObserver != nil { timer.invalidate() }
            }
        }
    }

    private func watchState() {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        // The app probes this shared lock before requesting a saver on wake.
        // Closing the watcher (or exiting) automatically releases it.
        if !isPreview { _ = flock(fd, LOCK_SH | LOCK_NB) }
        let observer = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        observer.setEventHandler { [weak self] in self?.refresh() }
        observer.setCancelHandler { close(fd) }
        stateObserver = observer
        observer.resume()
    }

    private func refresh() {
        // The player may create its signal file after the first frame (even when paused).
        if frameImage != nil, !lyricsBackdrop, motionLock == nil { motionLock = signal?.acquire() }
        guard let data = try? Data(contentsOf: directory.appending(path: "state.json")),
              data != previous,
              let state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let name = state["image"] as? String
        if imageName != name || (name != nil && poster == nil) {
            imageName = name
            poster = name.flatMap(UUID.init(uuidString:)).flatMap {
                NSImage(contentsOf: directory.appending(path: $0.uuidString + ".jpg"))?
                    .cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            ambient = poster.flatMap(Self.blurred)
        }
        // A directory event can arrive before the referenced JPEG becomes readable.
        previous = name == nil || poster != nil ? data : nil
        lyricsBackdrop = state["lyricsBackdrop"] as? Bool == true
        let url = (state["motion"] as? String).flatMap(URL.init(string:)).flatMap {
            $0.scheme == "https" && $0.host == "mvod.itunes.apple.com" && $0.pathExtension == "m3u8" ? $0 : nil
        }
        playing = state["playing"] as? Bool == true
        let backgroundMotion = lyricsBackdrop ? nil : url
        if backgroundMotion != motion { replaceMotion(backgroundMotion) }
        updatePlayback()
        updateSurface()
    }

    private func replaceMotion(_ url: URL?) {
        frameTimer?.invalidate()
        frameTimer = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        output = nil
        frameImage = nil
        motionLock = nil
        motion = url
        loggedFrame = false
        guard let url else { return }
        let item = AVPlayerItem(url: url)
        let frames = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        frames.suppressesPlayerRendering = true
        item.add(frames)
        output = frames
        player.replaceCurrentItem(with: item)
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                             object: item, queue: .main) { [weak self, weak item] _ in
            guard let self, let item, self.player.currentItem === item else { return }
            item.seek(to: .zero) { [weak self, weak item] finished in
                DispatchQueue.main.async {
                    guard finished, let self, let item, self.player.currentItem === item else { return }
                    self.updatePlayback()
                }
            }
        }
    }

    private func updatePlayback() {
        guard playing, motion != nil else {
            frameTimer?.invalidate()
            frameTimer = nil
            player.pause()
            return
        }
        player.play()
        if frameTimer == nil {
            let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.readFrame() }
            RunLoop.main.add(timer, forMode: .common)
            frameTimer = timer
        }
    }

    private func readFrame() {
        guard let output else { return }
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time),
              let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr, let image else { return }
        frameImage = image
        updateSurface()
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        frameTimer?.invalidate()
        timer?.invalidate()
        stateObserver?.cancel()
    }
}
