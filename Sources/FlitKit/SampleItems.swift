import AppKit

/// Made-up windows for the live preview in Settings and for development screenshots.
public enum SampleItems {
    public static func make(count: Int = 7, iconPixels: Int = 176) -> [SwitcherItem] {
        let specs: [(String, String, String, CGFloat, [String])] = [
            ("com.apple.Safari", "Safari", "Field guide to alpine birds", 1.55, ["#F6F8FC", "#DCE8F7"]),
            ("com.apple.Notes", "Notes", "Trip packing list", 1.25, ["#FFFDF4", "#FFF1C2"]),
            ("com.apple.dt.Xcode", "Xcode", "SwitcherView.swift", 1.7, ["#1F2430", "#2B3245"]),
            ("com.apple.mail", "Mail", "Inbox", 1.45, ["#FFFFFF", "#E7F0FF"]),
            ("com.apple.Music", "Music", "Recently Added", 1.5, ["#2A1522", "#5B1F3E"]),
            ("com.apple.iCal", "Calendar", "December", 1.4, ["#FFFFFF", "#FFE9E7"]),
            ("com.apple.Terminal", "Terminal", "~/Developer", 1.5, ["#101418", "#1C242C"]),
            ("com.apple.Maps", "Maps", "Weekend route", 1.6, ["#E9F4E4", "#CDE6F5"]),
            ("com.apple.Photos", "Photos", "Library", 1.5, ["#FFF3E6", "#FBD9E5"]),
            ("com.apple.finder", "Finder", "Downloads", 1.65, ["#FBFBFD", "#E8ECF3"]),
        ]
        return specs.prefix(count).enumerated().map { i, s in
            let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: s.0).flatMap {
                Draw.bitmap(NSWorkspace.shared.icon(forFile: $0.path), pixels: iconPixels)
            }
            var item = SwitcherItem(id: UInt32(i + 1), title: s.2, appName: s.1, icon: icon, thumbnail: picture(s.4, s.3, i), aspect: s.3)
            if i == 3 { item.badge = "4" }
            if i == 6 { item.minimized = true }
            item.space = i % 3 + 1
            return item
        }
    }

    private static func picture(_ colors: [String], _ aspect: CGFloat, _ seed: Int) -> CGImage? {
        let h = 320, w = Int(CGFloat(h) * aspect)
        guard let c = Draw.canvas(w, h) else { return nil }
        let cg = colors.compactMap { NSColor(hex: $0)?.cgColor }
        let gradient = CGGradient(colorsSpace: nil, colors: cg as CFArray, locations: nil)!
        c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        let dark = seed == 2 || seed == 4 || seed == 6
        let ink = dark ? NSColor.white : NSColor.black
        func bar(_ x: CGFloat, _ y: CGFloat, _ bw: CGFloat, _ bh: CGFloat, _ alpha: CGFloat) {
            c.setFillColor(ink.withAlphaComponent(alpha).cgColor)
            c.addPath(CGPath(roundedRect: CGRect(x: x, y: CGFloat(h) - y - bh, width: bw, height: bh), cornerWidth: min(4, bh / 2), cornerHeight: min(4, bh / 2), transform: nil))
            c.fillPath()
        }
        for (n, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            c.setFillColor(color.cgColor)
            c.fillEllipse(in: CGRect(x: 12 + n * 16, y: h - 22, width: 10, height: 10))
        }
        bar(0, 32, CGFloat(w), 1, 0.12)
        let side = seed % 2 == 0 ? CGFloat(w) * 0.24 : 0
        if side > 0 { for n in 0..<7 { bar(14, 48 + CGFloat(n) * 22, side * (n % 3 == 0 ? 0.5 : 0.7), 7, 0.16) }; bar(side, 32, 1, CGFloat(h), 0.1) }
        let left = side + 20, room = CGFloat(w) - left - 20
        bar(left, 52, room * 0.5, 14, 0.4)
        for n in 0..<11 { bar(left, 82 + CGFloat(n) * 20, room * [0.95, 0.8, 0.9, 0.6, 0.85][(n + seed) % 5], 6, 0.17) }
        return c.makeImage()
    }
}
