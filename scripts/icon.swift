import AppKit
// Draws the app icon: three offset windows on a deep teal field. Usage: icon.swift out.iconset
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
    func fill(_ r: CGRect, _ radius: CGFloat, _ top: UInt32, _ bottom: UInt32, shadow: CGFloat) {
        let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -shadow * 0.4 * CGFloat(px) / 1024), blur: shadow * CGFloat(px) / 1024, color: rgb(0x00121A, 0.45))
        c.addPath(path); c.setFillColor(rgb(bottom)); c.fillPath()
        c.restoreGState()
        c.saveGState(); c.addPath(path); c.clip()
        c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(top), rgb(bottom)] as CFArray, locations: nil)!, start: CGPoint(x: 0, y: r.maxY), end: CGPoint(x: 0, y: r.minY), options: [])
        c.restoreGState()
    }
    fill(CGRect(x: 100, y: 100, width: 824, height: 824), 186, 0x17566B, 0x082A3A, shadow: 24)
    fill(CGRect(x: 232, y: 492, width: 400, height: 268), 40, 0x3F8791, 0x2F6E7B, shadow: 30)
    fill(CGRect(x: 302, y: 398, width: 430, height: 288), 42, 0x8CC4BF, 0x6BA9A8, shadow: 40)
    fill(CGRect(x: 380, y: 284, width: 464 - 40, height: 308), 44, 0xFFF6E9, 0xF8DDBB, shadow: 56)
    c.setFillColor(rgb(0xE8743B)); c.addPath(CGPath(roundedRect: CGRect(x: 424, y: 510, width: 150, height: 30), cornerWidth: 15, cornerHeight: 15, transform: nil)); c.fillPath()
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)@2x.png"))
}
