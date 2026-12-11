import CoreGraphics

/// Rectangles in the display's local, bottom-up coordinates.
enum CompactLayout {
    // Includes room for the expanded AirPlay picker.
    static let playerSize = CGSize(width: 460, height: 220)

    static func panel(in bounds: CGRect) -> CGRect {
        let scale = min(1, bounds.width / playerSize.width, bounds.height / 880)
        let width = playerSize.width * scale
        return CGRect(x: bounds.midX - width / 2, y: bounds.minY + bounds.height * 0.18,
                      width: width, height: playerSize.height * scale)
    }

    static func poster(_ image: CGSize, in bounds: CGRect) -> CGRect {
        guard image.width > 0, image.height > 0, !bounds.isEmpty else { return .zero }
        let gap = min(18, bounds.height * 0.018)
        let bottom = panel(in: bounds).maxY + gap
        // Keep the top third clear for the native date and large clock on each display.
        let top = bounds.maxY - bounds.height / 3 - gap
        let scale = min(bounds.width * 0.82 / image.width, (top - bottom) / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bottom, width: size.width, height: size.height)
    }
}
