import AppKit
import FlitKit

/// Development aid: `Flit --demo out.png [layout] [light|dark] [material] [query]` draws sample windows over a sample backdrop.
enum Demo {
    static func run() {
        let args = CommandLine.arguments, app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        func arg(_ n: Int) -> String? { args.firstIndex(of: "--demo").flatMap { args.indices.contains($0 + n) ? args[$0 + n] : nil } }
        var look = Appearance()
        look.layout = arg(2).flatMap(LayoutStyle.init) ?? .thumbnails
        look.theme = arg(3).flatMap(ThemeChoice.init) ?? .dark
        look.material = arg(4).flatMap(MaterialChoice.init) ?? .glass
        look.showNumbers = args.contains("--numbers")
        let query = arg(5).flatMap { $0.hasPrefix("--") ? nil : $0 }
        guard let screen = NSScreen.main, let out = arg(1) else { return }

        let stage = CGRect(x: screen.frame.midX - 640, y: screen.frame.midY - 360, width: 1280, height: 720)
        func window(_ frame: CGRect) -> NSPanel {
            let w = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.level = .popUpMenu; w.isOpaque = false; w.backgroundColor = .clear; w.hidesOnDeactivate = false
            return w
        }
        let back = window(stage), gradient = CAGradientLayer()
        gradient.colors = ["#0B3D5C", "#2F7F86", "#E9A66B", "#C5546B"].compactMap { NSColor(hex: $0)?.cgColor }
        gradient.startPoint = CGPoint(x: 0, y: 1); gradient.endPoint = CGPoint(x: 1, y: 0)
        back.contentView?.wantsLayer = true
        gradient.frame = CGRect(origin: .zero, size: stage.size)
        back.contentView?.layer?.addSublayer(gradient)
        back.orderFrontRegardless()

        var items = SampleItems.make(count: 10)
        if let query { items = items.filter { Fuzzy.score(query, $0.title + " " + $0.appName) != nil } }
        let surface = SwitcherSurface(), panel = window(CGRect(x: 0, y: 0, width: 100, height: 100))
        panel.contentView = surface
        // Warm up once, as the agent does after its first use, then time a full layout and draw.
        _ = surface.switcher.configure(items: items, selected: 0, style: look.layout, appearance: look, bounds: stage.size,
                                       scale: screen.backingScaleFactor, query: query)
        CATransaction.flush()
        let start = CFAbsoluteTimeGetCurrent()
        let size = surface.switcher.configure(items: items, selected: 1, style: look.layout, appearance: look, bounds: stage.size,
                                              scale: screen.backingScaleFactor, query: query)
        surface.apply(look, size: size)
        panel.setFrame(CGRect(x: (stage.midX - size.width / 2).rounded(), y: (stage.midY - size.height / 2).rounded(), width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        CATransaction.flush()
        Log.time("lay out and show \(items.count) items", since: start)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            let top = Screens.flip(stage), task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            task.arguments = ["-x", "-R\(Int(top.minX)),\(Int(top.minY)),\(Int(top.width)),\(Int(top.height))", out]
            try? task.run()
            task.waitUntilExit()
            exit(0)
        }
        app.run()
    }
}
