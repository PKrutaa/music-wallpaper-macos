import CoreGraphics

/// Rectangles in the display's local, bottom-up coordinates.
enum CompactLayout {
    static func panel(in bounds: CGRect) -> CGRect {
        let height = min(300, bounds.height * 0.5)
        let width = min(460, bounds.width)
        let centerY = bounds.minY + min(bounds.height * 0.24 + 114, bounds.height * 0.36)
        return CGRect(x: bounds.midX - width / 2, y: centerY - height / 2, width: width, height: height)
    }

    static func poster(_ image: CGSize, in bounds: CGRect) -> CGRect {
        let gap = min(26, bounds.height * 0.025)
        let bottom = panel(in: bounds).maxY + gap
        let top = bounds.minY + bounds.height * 0.81
        let scale = min(bounds.width * 0.82 / image.width, (top - bottom) / image.height)
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: (bottom + top - size.height) / 2,
                      width: size.width, height: size.height)
    }
}
