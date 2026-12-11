import AppKit
import AVFoundation
import CoreImage
import ScreenSaver
import VideoToolbox
import os

private let renderLog = Logger(subsystem: "com.krabduke.coverlock.AlbumSaver", category: "display")

@objc(CoverlockSaverExtension) final class SaverExtension: ScreenSaverExtension {}
@objc(CoverlockSaverController) final class SaverController: ScreenSaverViewController {
    private var alignedFrame: NSRect?

    override func loadView() {
        let saver = AlbumView(frame: .zero, isPreview: false)!
        saver.autoresizingMask = [.width, .height]
        view = saver
    }

    override func remoteViewSizeChanged(_ size: NSSize, transaction: Any?) -> Bool {
        let result = super.remoteViewSizeChanged(size, transaction: transaction)
        // The remote host places the service window after delivering the size.
        DispatchQueue.main.async { [weak self] in self?.alignSurface(size: size) }
        return result
    }

    private func alignSurface(size: NSSize) {
        guard let window = view.window, window.frame.size == size, window.frame != alignedFrame else { return }
        // Full-screen saver frames arrive in Quartz's top-left display coordinates.
        // Match the whole frame so a preview or a second display of identical size
        // cannot accidentally pick the main display's backing scale.
        guard let target = NSScreen.screens.first(where: { screen in
            guard let number = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayBounds(number.uint32Value) == window.frame
        }) else { return }
        alignedFrame = target.frame
        if window.frame.origin != target.frame.origin {
            window.setFrameOrigin(target.frame.origin)
            view.needsDisplay = true
        }
        let pixels = view.convertToBacking(view.bounds).size
        renderLog.notice("Saver backing \(Int(pixels.width)) x \(Int(pixels.height)) on \(target.localizedName, privacy: .public)")
    }
}

private final class AlbumView: ScreenSaverView {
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
    private var loggedPoster = false
    private var loggedFrame = false
    private let directory = URL(fileURLWithPath: String(cString: getpwuid(getuid()).pointee.pw_dir))
        .appending(path: "Library/Application Support/Coverlock/NativeArt")

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        player.isMuted = true
        player.actionAtItemEnd = .pause
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0, let context = NSGraphicsContext.current?.cgContext else { return }
        if !lyricsBackdrop, let frameImage {
            context.draw(frameImage, in: fillRect(for: frameImage))
        } else {
            context.drawLinearGradient(Self.placeholder, start: CGPoint(x: bounds.minX, y: bounds.maxY),
                                       end: CGPoint(x: bounds.maxX, y: bounds.minY), options: [])
            context.interpolationQuality = .high
            if let ambient {
                context.saveGState()
                context.setAlpha(lyricsBackdrop ? 0.55 : 0.74)
                context.draw(ambient, in: fillRect(for: ambient))
                context.restoreGState()
            }
            guard !lyricsBackdrop, let poster else { return }
            let size = CGSize(width: poster.width, height: poster.height)
            var dest = CompactLayout.poster(size, in: bounds)
            if isFlipped { dest.origin.y = bounds.midY * 2 - dest.maxY }
            let radius = min(dest.width, dest.height) * 0.04
            context.saveGState()
            context.addPath(CGPath(roundedRect: dest, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
            context.draw(poster, in: dest)
            context.restoreGState()
        }
        if frameImage != nil && !loggedFrame {
            loggedFrame = true
            renderLog.notice("Frame drawn on \(Int(self.bounds.width)) x \(Int(self.bounds.height))")
        } else if frameImage == nil && !loggedPoster {
            loggedPoster = true
            renderLog.notice("Poster drawn on \(Int(self.bounds.width)) x \(Int(self.bounds.height))")
        }
    }

    private func fillRect(for image: CGImage) -> CGRect {
        let scale = max(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
        let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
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
            return
        }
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
        let observer = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        observer.setEventHandler { [weak self] in self?.refresh() }
        observer.setCancelHandler { close(fd) }
        stateObserver = observer
        observer.resume()
    }

    private func refresh() {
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
        needsDisplay = true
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
        motion = url
        loggedFrame = false
        loggedPoster = false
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
        needsDisplay = true
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        frameTimer?.invalidate()
        timer?.invalidate()
        stateObserver?.cancel()
    }
}
