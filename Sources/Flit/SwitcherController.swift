import AppKit
import FlitKit

/// Runs one switching session: choose what to list, show it, react to keys, focus the result.
final class SwitcherController {
    /// A window, or an app that has none open.
    enum Entry {
        case window(TrackedWindow)
        case app(TrackedApp)
        var app: TrackedApp { switch self { case .window(let w): return w.app; case .app(let a): return a } }
        var window: TrackedWindow? { if case .window(let w) = self { return w }; return nil }
        var id: UInt32 { switch self { case .window(let w): return w.id; case .app(let a): return UInt32(bitPattern: a.pid) | 1 << 31 } }
        var title: String { window?.title ?? "" }
        var lastUsed: Int { window?.lastUsed ?? app.lastUsed }
    }

    var settings: Settings
    private let tracker: WindowTracker
    private let tap: HotkeyTap
    private let previews = Previews()
    private let peek = Peek()
    private let surface = SwitcherSurface()
    private var panel = SwitcherController.makePanel()
    private var dimmer: NSWindow?

    private var profile: Profile?
    private var all: [Entry] = []
    private var shown: [Entry] = []
    private var selection = 0
    private var query: String?
    private var screen = NSScreen.main
    private var visible = false
    private var closed: Set<UInt32> = []
    private var pendingShow: DispatchWorkItem?
    private var pendingPurge: DispatchWorkItem?
    private var clickMonitor: Any?
    private var icons: [String: CGImage] = [:]
    private var iconPixels = 0
    private var frontPID: pid_t = 0
    private var lastSwitch: (pid: pid_t, time: CFAbsoluteTime)?

    init(settings: Settings, tracker: WindowTracker, tap: HotkeyTap) {
        self.settings = settings
        self.tracker = tracker
        self.tap = tap
        panel.contentView = surface
        surface.switcher.onHover = { [weak self] i in
            guard let self, self.settings.controls.hoverSelects else { return }
            select(i)
        }
        surface.switcher.onClick = { [weak self] i in self?.select(i); self?.commit() }
        surface.switcher.onMiddleClick = { [weak self] i in
            guard let self, self.settings.controls.middleClickCloses else { return }
            act(.close, on: i)
        }
        surface.switcher.onScroll = { [weak self] n in
            guard let self, self.settings.controls.scrollSelects, !shown.isEmpty else { return }
            select(min(max(selection + n, 0), shown.count - 1))
        }
        surface.switcher.onButton = { [weak self] i, button in
            self?.act([.close, .minimize, .fullscreen][button.rawValue], on: i)
        }
        tracker.onChange = { [weak self] in self?.listChanged() }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        configure(panel)
        return panel
    }

    private static func configure(_ panel: NSPanel) {
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    }

    var isActive: Bool { profile != nil }

    // MARK: - Input

    func handle(_ output: HotkeyEngine.Output, event: CGEvent?) {
        switch output {
        case .begin(let id, let reverse): begin(id, reverse: reverse)
        case .step(let reverse): step(reverse ? -1 : 1)
        case .key(let code, let mods): key(code, mods, event)
        case .commit: release()
        case .recorded: break
        }
    }

    private func begin(_ id: String, reverse: Bool) {
        guard let next = settings.shortcuts.first(where: { $0.id == id }) else { return tap.with { $0.end() } }
        let start = CFAbsoluteTimeGetCurrent()
        pendingPurge?.cancel()
        let wasVisible = visible
        if profile == nil {
            frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
            // macOS reports the new front app late. Right after a switch, trust what was just chosen.
            if let last = lastSwitch, start - last.time < 0.6 { frontPID = last.pid }
            closed = []
        }
        profile = next
        query = nil
        tracker.refresh()
        all = entries(next)
        shown = all
        guard !all.isEmpty else { return cancel() }
        let onCurrent = all[0].app.pid == frontPID && !(all[0].window?.minimized ?? false)
        selection = reverse ? all.count - 1 : (onCurrent && all.count > 1 ? 1 : 0)
        screen = targetScreen()
        requestPreviews()
        if settings.appearance.showBadges { tracker.refreshBadges { [weak self] in self?.badgesChanged() } }
        tracker.refreshTitles()
        // Not needed for this frame, so let the panel draw first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.tracker.findMissing() }

        let delay = wasVisible ? 0 : settings.controls.showDelay / 1000
        pendingShow?.cancel()
        if delay <= 0 { show() } else {
            let work = DispatchWorkItem { [weak self] in self?.show() }
            pendingShow = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        Log.time("prepare \(all.count) windows", since: start)
    }

    private func step(_ delta: Int) {
        guard profile != nil else { return }
        if !visible { show() }
        move(delta)
    }

    private func move(_ delta: Int) {
        guard !shown.isEmpty else { return }
        let next = selection + delta
        if shown.indices.contains(next) { select(next) } else if settings.controls.wrapAround { select((next + shown.count) % shown.count) }
    }

    private func release() {
        if profile?.release == .stayOpen { if !visible { show() }; return }
        commit()
    }

    private func key(_ code: Int, _ mods: KeyModifiers, _ event: CGEvent?) {
        guard profile != nil else { return }
        if !visible { show() }
        let wrap = settings.controls.wrapAround, layout = surface.switcher.layout
        func go(_ d: SwitcherLayout.Direction) { if !shown.isEmpty { select(layout.neighbor(of: selection, d, wrap: wrap)) } }
        switch code {
        case 53: return cancel()
        case 36, 76: return commit()
        case 48: return move(mods.contains(.shift) ? -1 : 1)
        case 123: return go(.left)
        case 124: return go(.right)
        case 125: return go(.down)
        case 126: return go(.up)
        case 115: return select(0)
        case 119: return select(shown.count - 1)
        case 51 where query != nil:
            if query!.isEmpty { query = nil } else { query!.removeLast() }
            return filter()
        default: break
        }
        guard let event, let text = NSEvent(cgEvent: event)?.characters(byApplyingModifiers: mods.contains(.shift) ? .shift : []),
              let char = text.first, !char.isNewline, char.unicodeScalars.allSatisfy({ $0.value >= 32 && !(0xF700...0xF8FF).contains($0.value) }) else { return }
        let controls = settings.controls, letter = text.lowercased()

        // Holding Control always means an action, so actions work while searching too.
        let extraControl = mods.contains(.control) && !(profile?.key?.modifiers.contains(.control) ?? false)
        let typing = query != nil || controls.search == .type
        if extraControl || !typing {
            if !extraControl, controls.vimKeys {
                switch letter {
                case "h": return go(.left)
                case "j": return go(.down)
                case "k": return go(.up)
                case "l": return go(.right)
                default: break
                }
            }
            if let action = Action.allCases.first(where: { $0.key(controls) == letter }) { return act(action, on: selection) }
        }
        if query == nil {
            if controls.numberJump, let n = Int(letter), n > 0 { if n <= shown.count { select(n - 1); commit() }; return }
            if controls.search == .slash, letter == "/" { query = "" } else if controls.search == .type { query = text } else { return }
            tap.with { $0.makeSticky() }
        } else { query! += text }
        filter()
    }

    // MARK: - List

    private func entries(_ p: Profile) -> [Entry] {
        let rules = Dictionary(settings.rules.map { ($0.bundleID, $0) }, uniquingKeysWith: { a, _ in a })
        let current = targetScreen()
        var first: [Entry] = [], last: [Entry] = []
        func inScope(_ app: TrackedApp) -> Bool {
            switch p.apps { case .all: return true; case .active: return app.pid == frontPID; case .others: return app.pid != frontPID }
        }
        for w in tracker.windows.values where !closed.contains(w.id) && inScope(w.app) {
            let hidden = w.app.running.isHidden
            // Background tabs and closed-but-kept windows belong to no Space.
            if w.spaces.isEmpty, !w.minimized, !hidden { continue }
            if let rule = rules[w.app.bundleID] {
                if rule.hide == .always || rule.hide == .untitled && w.title.isEmpty { continue }
            }
            if p.spaces == .visible, !w.visibleSpace { continue }
            if p.screens == .current, let current, Screens.containing(Screens.flip(w.frame)) != current { continue }
            var place = Inclusion.show
            func apply(_ when: Bool, _ rule: Inclusion) {
                guard when else { return }
                if rule == .hide { place = .hide } else if rule == .last, place == .show { place = .last }
            }
            apply(w.minimized, p.minimized)
            apply(hidden, p.hidden)
            apply(w.fullscreen, p.fullscreen)
            if place == .show { first.append(.window(w)) } else if place == .last { last.append(.window(w)) }
        }
        if p.windowless != .hide {
            let busy = Set(tracker.windows.values.map(\.app.pid))
            for app in tracker.apps.values where app.running.activationPolicy == .regular && !busy.contains(app.pid) && inScope(app) {
                if rules[app.bundleID]?.hide == .always { continue }
                if p.windowless == .show { first.append(.app(app)) } else { last.append(.app(app)) }
            }
        }
        var result = sort(first, p.sort) + sort(last, p.sort)
        if p.onePerApp {
            var seen: Set<pid_t> = []
            result = result.filter { seen.insert($0.app.pid).inserted }
        }
        return result
    }

    private func sort(_ list: [Entry], _ order: WindowOrder) -> [Entry] {
        func text(_ a: String, _ b: String) -> Bool? {
            let r = a.localizedStandardCompare(b)
            return r == .orderedSame ? nil : r == .orderedAscending
        }
        return list.sorted { a, b in
            switch order {
            case .recent: break
            case .title: if let r = text(a.title, b.title) { return r }
            case .app: if let r = text(a.app.name, b.app.name) { return r }
            case .space:
                let x = a.window?.spaceNumber ?? 999, y = b.window?.spaceNumber ?? 999
                if x != y { return x < y }
            }
            return a.lastUsed != b.lastUsed ? a.lastUsed > b.lastUsed : a.id < b.id
        }
    }

    private func filter() {
        if let query, !query.isEmpty {
            shown = all.compactMap { entry -> (Entry, Int)? in
                let title = Fuzzy.score(query, entry.title), app = Fuzzy.score(query, entry.app.name).map { $0 + 4 }
                return [title, app].compactMap { $0 }.max().map { (entry, $0) }
            }.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }.map(\.element.0)
        } else { shown = all }
        selection = 0
        render()
    }

    private func listChanged() {
        guard let profile, visible else { return }
        let keep = shown.indices.contains(selection) ? shown[selection].id : nil
        let known = Set(all.map(\.id))
        // Keep the order stable while the panel is open: update in place, append new windows, drop closed ones.
        let fresh = Dictionary(entries(profile).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        all = all.compactMap { fresh[$0.id] } + fresh.values.filter { !known.contains($0.id) }.sorted { $0.lastUsed > $1.lastUsed }
        guard !all.isEmpty else { return cancel() }
        let old = selection
        if let query, !query.isEmpty { filter() } else { shown = all }
        selection = shown.firstIndex { $0.id == keep } ?? min(old, max(shown.count - 1, 0))
        render()
    }

    private func badgesChanged() {
        guard visible else { return }
        for entry in shown { surface.switcher.update(id: entry.id, badge: .some(entry.app.badge)) }
    }

    // MARK: - Panel

    private var style: LayoutStyle { profile?.layout ?? settings.appearance.layout }

    private func targetScreen() -> NSScreen? {
        switch settings.appearance.screen {
        case .main: return NSScreen.screens.first
        case .mouse: return Screens.mouse ?? .main
        case .active:
            let front = tracker.windows.values.filter { $0.app.pid == frontPID && !$0.minimized && $0.visibleSpace }.max { $0.lastUsed < $1.lastUsed }
            return front.flatMap { Screens.containing(Screens.flip($0.frame)) } ?? Screens.mouse ?? .main
        }
    }

    private func item(_ entry: Entry) -> SwitcherItem {
        let app = entry.app, w = entry.window
        var item = SwitcherItem(id: entry.id, title: entry.title, appName: app.name, icon: icon(app), thumbnail: w?.preview,
                                aspect: w.map { $0.frame.height > 0 ? $0.frame.width / $0.frame.height : 1.6 } ?? 1.2)
        item.minimized = w?.minimized ?? false
        item.hidden = app.running.isHidden
        item.fullscreen = w?.fullscreen ?? false
        item.badge = app.badge
        item.space = w?.spaceNumber
        return item
    }

    private static func iconKey(_ app: TrackedApp) -> String { app.bundleID.isEmpty ? "\(app.pid)" : app.bundleID }

    /// One size serves every layout, so changing layout never redraws icons.
    private var iconSize: Int {
        Int(max(64, settings.appearance.iconSize) * (NSScreen.screens.map(\.backingScaleFactor).max() ?? 2))
    }

    private func icon(_ app: TrackedApp) -> CGImage? {
        if iconPixels != iconSize { icons = [:]; iconPixels = iconSize }
        let key = Self.iconKey(app)
        if let hit = icons[key] { return hit }
        let image = autoreleasepool { app.running.icon.flatMap { Draw.bitmap($0, pixels: iconPixels) } }
        icons[key] = image
        return image
    }

    /// Draws an app's icon ahead of time, off the main thread.
    func prepareIcon(_ app: TrackedApp) {
        guard app.running.activationPolicy == .regular else { return }
        if iconPixels != iconSize { icons = [:]; iconPixels = iconSize }
        let key = Self.iconKey(app), pixels = iconPixels
        guard icons[key] == nil else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let image = autoreleasepool { app.running.icon.flatMap { Draw.bitmap($0, pixels: pixels) } }
            DispatchQueue.main.async {
                guard let self, self.iconPixels == pixels, self.icons[key] == nil else { return }
                self.icons[key] = image
            }
        }
    }

    /// Builds the background material once at launch, so the first real use is as quick as the rest.
    func warmUp() {
        guard !visible else { return }
        let size = surface.switcher.configure(items: [SwitcherItem(id: 0, title: "Flit", appName: "Flit")], selected: 0, style: style,
                                              appearance: settings.appearance, bounds: CGSize(width: 1200, height: 800), scale: 2, query: nil)
        surface.apply(settings.appearance, size: size)
        panel.alphaValue = 0
        panel.setFrame(CGRect(origin: NSScreen.main?.frame.origin ?? .zero, size: size), display: true)
        panel.orderFrontRegardless()
        CATransaction.flush()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, !visible else { return }
            panel.orderOut(nil)
            surface.switcher.clear()
        }
    }

    private func render() {
        guard let screen else { return }
        let area = screen.visibleFrame, look = settings.appearance
        let size = surface.switcher.configure(items: shown.map(item), selected: selection, style: style, appearance: look,
                                              bounds: area.size, scale: screen.backingScaleFactor, query: query)
        selection = surface.switcher.selected
        surface.switcher.hoverButtons = settings.controls.hoverButtons
        surface.apply(look, size: size)
        let y: CGFloat
        switch look.position {
        case .center: y = area.midY - size.height / 2
        case .top: y = area.maxY - size.height - 48
        case .bottom: y = area.minY + 48
        }
        panel.setFrame(CGRect(x: (area.midX - size.width / 2).rounded(), y: y.rounded(), width: size.width, height: size.height), display: true)
        updatePeek()
    }

    private func show() {
        pendingShow?.cancel()
        guard profile != nil else { return }
        let start = CFAbsoluteTimeGetCurrent(), first = !visible
        visible = true
        render()
        if first {
            surface.switcher.resetHover()
            showDimmer()
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.cancel() }
            CATransaction.flush()
            Log.time("show panel", since: start)
            checkPanelAppeared()
        }
    }

    /// The window server can lose track of a long-lived panel: it stays off screen and in no Space however often it is
    /// ordered front, while new windows still work. Checks each time the panel opens, and replaces a lost one.
    private func checkPanelAppeared() {
        let shownPanel = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, visible, panel === shownPanel, !Self.isOnScreen(shownPanel) else { return }
            NSLog("Flit: the switcher panel did not appear, replacing it")
            replacePanel(with: Self.makePanel())
            render()
            panel.orderFrontRegardless()
            CATransaction.flush()
        }
    }

    private func replacePanel(with new: NSPanel) {
        let old = panel
        old.contentView = nil
        old.orderOut(nil)
        new.contentView = surface
        panel = new
    }

    private static func isOnScreen(_ window: NSWindow) -> Bool {
        let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]]
        return info?.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    private func select(_ i: Int) {
        guard shown.indices.contains(i), i != selection else { return }
        selection = i
        surface.switcher.select(i)
        updatePeek()
    }

    private func updatePeek() {
        guard settings.general.peek, visible, shown.indices.contains(selection), let w = shown[selection].window,
              !w.minimized, w.visibleSpace else { return peek.hide() }
        peek.show(w, below: panel)
    }

    private func showDimmer() {
        guard settings.appearance.dim > 0.01, let screen else { return }
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = NSColor.black.withAlphaComponent(settings.appearance.dim)
        w.level = .popUpMenu
        w.ignoresMouseEvents = true
        w.collectionBehavior = panel.collectionBehavior
        w.orderFrontRegardless()
        dimmer = w
    }

    private func requestPreviews() {
        guard settings.general.thumbnails, style == .thumbnails else { return }
        // Start near the selection, because that is where the eye goes first.
        let windows = all.enumerated().sorted { abs($0.offset - selection) < abs($1.offset - selection) }.compactMap(\.element.window)
        let height = Int(settings.appearance.thumbnailHeight * (screen?.backingScaleFactor ?? 2))
        let start = CFAbsoluteTimeGetCurrent()
        previews.cancel()
        previews.capture(windows.map(\.id), height: height) { [weak self] id, image in
            guard let self, isActive, let w = tracker.windows[id] else { return }
            w.preview = image
            if visible { surface.switcher.update(id: id, thumbnail: image) }
            Log.time("preview \(id)", since: start)
        }
    }

    // MARK: - Finish

    func cancel() { finish() }

    private func commit() {
        let target = shown.indices.contains(selection) ? shown[selection] : nil, wholeApp = profile?.onePerApp ?? false
        finish()
        guard let target else { return }
        focus(target, wholeApp: wholeApp)
    }

    private func finish() {
        tap.with { $0.end() }
        pendingShow?.cancel()
        previews.cancel()
        peek.hide()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        dimmer?.orderOut(nil)
        dimmer = nil
        profile = nil
        query = nil
        all = []
        shown = []
        if visible {
            visible = false
            if settings.appearance.motion == .fluid, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSAnimationContext.runAnimationGroup { $0.duration = 0.1; panel.animator().alphaValue = 0 } completionHandler: { [weak self] in
                    guard let self, !visible else { return }
                    panel.orderOut(nil)
                }
            } else { panel.orderOut(nil) }
        }
        schedulePurge()
    }

    /// Frees previews once the switcher has been idle for a while.
    private func schedulePurge() {
        let keep = settings.general.keepPreviews
        guard keep >= 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !isActive else { return }
            tracker.windows.values.forEach { $0.preview = nil }
            surface.switcher.clear()
            malloc_zone_pressure_relief(nil, 0)
        }
        pendingPurge?.cancel()
        pendingPurge = work
        DispatchQueue.main.asyncAfter(deadline: .now() + keep, execute: work)
    }

    private func focus(_ entry: Entry, wholeApp: Bool) {
        let app = entry.app, moveCursor = settings.controls.moveCursor
        guard let w = entry.window else {
            if let url = app.running.bundleURL {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            } else { app.running.activate() }
            return
        }
        tracker.touch(w)
        lastSwitch = (app.pid, CFAbsoluteTimeGetCurrent())
        let minimized = w.minimized, known = w.element, tracker = tracker
        if app.running.isHidden { app.running.unhide() }
        app.queue.async {
            if minimized { w.element?.set(kAXMinimizedAttribute, false) }
            let sent = SkyLight.focus(pid: app.pid, window: w.id, allWindows: wholeApp)
            if !sent { app.running.activate() }
            // A window on a Space not visited yet gets its element once the Space has slid into view.
            let element = known ?? tracker.waitForElement(w.id, app)
            let raised = element.map { AXUIElementPerformAction($0, kAXRaiseAction as CFString).rawValue }
            Log.time("focus \(w.id) sent \(sent) raise \(raised.map(String.init) ?? "no element")", since: CFAbsoluteTimeGetCurrent())
        }
        if moveCursor { CGWarpMouseCursorPosition(CGPoint(x: w.frame.midX, y: w.frame.midY)) }
    }

    #if FLIT_SELFTEST
    /// Refuses to come on screen, like a panel the window server has lost.
    private final class LostPanel: NSPanel {
        override func orderFrontRegardless() {}
    }
    func testLosePanel() {
        let lost = LostPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        Self.configure(lost)
        replacePanel(with: lost)
    }
    var testPanel: (number: Int, onScreen: Bool, alpha: CGFloat, hasContent: Bool) {
        (panel.windowNumber, Self.isOnScreen(panel), panel.alphaValue, surface.window === panel && !surface.switcher.items.isEmpty)
    }
    func testSnapshot() -> (list: [(id: UInt32, app: String)], selection: Int) { (shown.map { ($0.id, $0.app.name) }, selection) }
    #endif

    // MARK: - Actions

    enum Action: CaseIterable {
        case close, minimize, hide, quit, fullscreen
        func key(_ c: Controls) -> String {
            switch self {
            case .close: return c.closeKey
            case .minimize: return c.minimizeKey
            case .hide: return c.hideKey
            case .quit: return c.quitKey
            case .fullscreen: return c.fullscreenKey
            }
        }
    }

    private func act(_ action: Action, on i: Int) {
        guard shown.indices.contains(i) else { return }
        let entry = shown[i], app = entry.app
        switch action {
        case .quit: app.running.terminate()
        case .hide: if app.running.isHidden { app.running.unhide() } else { app.running.hide() }
        // With no window to close, closing the tile can only mean the app itself.
        case .close where entry.window == nil: app.running.terminate()
        case .close:
            guard let element = entry.window?.element else { return }
            app.queue.async { element.press(kAXCloseButtonAttribute) }
        case .minimize:
            guard let element = entry.window?.element else { return }
            app.queue.async { element.set(kAXMinimizedAttribute, !element.bool(kAXMinimizedAttribute)) }
        case .fullscreen:
            guard let element = entry.window?.element else { return }
            app.queue.async { element.set("AXFullScreen", !element.bool("AXFullScreen")) }
        }
    }
}

enum Log {
    static let enabled = ProcessInfo.processInfo.environment["FLIT_LOG"] != nil
    static func time(_ label: @autoclosure () -> String, since start: CFAbsoluteTime) {
        guard enabled else { return }
        FileHandle.standardError.write(Data(String(format: "%@: %.1f ms\n", label(), (CFAbsoluteTimeGetCurrent() - start) * 1000).utf8))
    }
}
