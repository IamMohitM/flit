import AppKit

public enum Draw {
    /// Renders an image into a bitmap of exactly `pixels` square, so no larger representation is kept.
    public static func bitmap(_ image: NSImage, pixels: Int) -> CGImage? {
        guard let context = canvas(pixels, pixels) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.interpolationQuality = .high
        image.draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    /// Scales so the image covers `size` pixels without distortion.
    public static func downscale(_ image: CGImage, toHeight height: Int) -> CGImage? {
        guard image.width > 0, image.height > 0 else { return nil }
        let h = min(height, image.height), w = max(1, image.width * h / image.height)
        guard let context = canvas(w, h) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }

    public static func canvas(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    public static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight = .medium, color: NSColor, scale: CGFloat) -> CGImage? {
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return nil }
        let w = Int(ceil(image.size.width * scale)), h = Int(ceil(image.size.height * scale))
        guard let context = canvas(w, h) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}

extension NSColor {
    public convenience init?(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let v = UInt32(digits, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    public var hex: String {
        guard let c = usingColorSpace(.sRGB) else { return "#000000" }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }

    public static func accent(_ setting: String) -> NSColor { NSColor(hex: setting) ?? .controlAccentColor }
}
