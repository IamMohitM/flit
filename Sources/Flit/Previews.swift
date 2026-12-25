import AppKit
import FlitKit

/// Captures window previews off the main thread, a few at a time, and shrinks each one immediately.
final class Previews {
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 3
        q.qualityOfService = .userInteractive
        return q
    }()

    func capture(_ ids: [UInt32], height: Int, done: @escaping (UInt32, CGImage) -> Void) {
        for id in ids {
            queue.addOperation {
                autoreleasepool {
                    guard let full = SkyLight.capture(id), full.width > 1, let small = Draw.downscale(full, toHeight: height) else { return }
                    DispatchQueue.main.async { done(id, small) }
                }
            }
        }
    }

    func cancel() { queue.cancelAllOperations() }
}

/// Shows the selected window at full size behind the switcher.
final class Peek {
    private var window: NSWindow?
    private var pending: DispatchWorkItem?

    func show(_ target: TrackedWindow, below panel: NSWindow) {
        pending?.cancel()
        let id = target.id, frame = target.frame
        let work = DispatchWorkItem { [weak self, weak panel] in
            DispatchQueue.global(qos: .userInteractive).async {
                guard let image = SkyLight.capture(id) else { return }
                DispatchQueue.main.async {
                    guard let self, let panel, panel.isVisible, self.pending?.isCancelled == false else { return }
                    let window = self.window ?? self.make()
                    self.window = window
                    window.setFrame(Screens.flip(frame), display: false)
                    window.contentView?.layer?.contents = image
                    window.order(.below, relativeTo: panel.windowNumber)
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    func hide() {
        pending?.cancel()
        pending = nil
        window?.orderOut(nil)
        window = nil
    }

    private func make() -> NSWindow {
        let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.ignoresMouseEvents = true
        w.level = .popUpMenu
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        w.contentView?.wantsLayer = true
        w.contentView?.layer?.cornerRadius = 12
        w.contentView?.layer?.masksToBounds = true
        return w
    }
}

enum Screens {
    /// Converts between top-left (window server) and bottom-left (AppKit) coordinates.
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width, height: r.height)
    }

    static func containing(_ rect: CGRect) -> NSScreen? {
        NSScreen.screens.max { area($0.frame, rect) < area($1.frame, rect) }.flatMap { area($0.frame, rect) > 0 ? $0 : nil }
    }

    static var mouse: NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) }
    }

    private static func area(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }
}
