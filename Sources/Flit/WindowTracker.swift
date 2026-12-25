import AppKit
import ApplicationServices
import FlitKit

final class TrackedApp {
    let pid: pid_t
    let running: NSRunningApplication
    let element: AXUIElement
    /// One queue per app: a hung app can only block itself.
    let queue: DispatchQueue
    let name: String
    let bundleID: String
    var observer: AXObserver?
    var stateTokens: [NSKeyValueObservation] = []
    var badge: String?
    var lastUsed = Int.min
    /// Window ids already searched for on other Spaces, so each is only tried once.
    var searched: Set<UInt32> = []

    init(_ running: NSRunningApplication) {
        pid = running.processIdentifier
        self.running = running
        element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 1)
        queue = DispatchQueue(label: "flit.app", qos: .userInitiated)
        name = running.localizedName ?? running.bundleIdentifier ?? "App"
        bundleID = running.bundleIdentifier ?? ""
    }
}

final class TrackedWindow {
    let id: UInt32
    /// Nil until the window's Space has been visited: macOS hides its accessibility element before that.
    var element: AXUIElement?
    let app: TrackedApp
    var title: String
    var minimized: Bool
    var titleStale = false
    var lastUsed: Int
    var frame = CGRect.zero
    var spaces: [UInt64] = []
    var fullscreen = false
    var visibleSpace = true
    var spaceNumber: Int?
    var preview: CGImage?

    init(id: UInt32, element: AXUIElement?, app: TrackedApp, title: String, minimized: Bool, size: CGSize, lastUsed: Int) {
        self.id = id; self.element = element; self.app = app
        self.title = title; self.minimized = minimized; self.lastUsed = lastUsed
        frame.size = size
    }

    func matches(_ other: AXUIElement) -> Bool { element.map { CFEqual($0, other) } ?? false }
}

/// Keeps a live list of windows from accessibility notifications, so opening the switcher never has to scan.
/// All state is owned by the main thread; slow calls run on each app's queue.
final class WindowTracker {
    private(set) var apps: [pid_t: TrackedApp] = [:]
    private(set) var windows: [UInt32: TrackedWindow] = [:]
    /// Called when the list or a title changes.
    var onChange: (() -> Void)?
    var onAppChange: (() -> Void)?
    var onAppAdded: ((TrackedApp) -> Void)?

    private var clock = 1
    private var initialOrder: [UInt32: Int] = [:]
    private var observerLoop: CFRunLoop!
    private var tokens: [NSObjectProtocol] = []

    private static let appEvents = [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification]
    private static let windowEvents = [kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
                                       kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification]

    func start() {
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [unowned self] in
            observerLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(observerLoop, CFRunLoopSourceCreate(nil, 0, {
                var c = CFRunLoopSourceContext(); c.perform = { _ in }; return c
            }().pointer), .defaultMode)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "flit.observers"
        thread.stackSize = 256 << 10
        thread.start()
        ready.wait()

        for (i, info) in Self.windowList(onScreen: true).filter({ $0.layer == 0 }).enumerated() { initialOrder[info.id] = -i - 1 }

        let center = NSWorkspace.shared.notificationCenter
        func on(_ name: Notification.Name, _ body: @escaping (NSRunningApplication) -> Void) {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) {
                if let app = $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { body(app) }
            })
        }
        on(NSWorkspace.didLaunchApplicationNotification) { [weak self] in self?.add($0) }
        on(NSWorkspace.didTerminateApplicationNotification) { [weak self] in self?.remove(pid: $0.processIdentifier) }
        on(NSWorkspace.didHideApplicationNotification) { [weak self] _ in self?.onChange?() }
        on(NSWorkspace.didUnhideApplicationNotification) { [weak self] _ in self?.onChange?() }
        on(NSWorkspace.didActivateApplicationNotification) { [weak self] in self?.activated($0) }
        tokens.append(center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            // Windows on a Space only become readable once it has been visited.
            guard let self else { return }
            for app in Set(windows.values.filter { $0.element == nil }.map(\.app.pid)).compactMap({ self.apps[$0] }) {
                app.queue.async { self.scan(app) }
            }
            findMissing()
            onAppChange?()
        })
        NSWorkspace.shared.runningApplications.forEach(add)
        if let front = NSWorkspace.shared.frontmostApplication { apps[front.processIdentifier]?.lastUsed = 0 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.findMissing() }
    }

    // MARK: Apps

    private func add(_ running: NSRunningApplication) {
        let pid = running.processIdentifier
        guard pid > 0, pid != getpid(), apps[pid] == nil, running.activationPolicy != .prohibited else { return }
        let app = TrackedApp(running)
        apps[pid] = app
        // Some apps, such as Phone and Messages, turn into background apps as they quit,
        // and macOS then never posts the termination notification. These properties always change.
        app.stateTokens = [
            running.observe(\.activationPolicy) { [weak self] _, _ in DispatchQueue.main.async { self?.onChange?() } },
            running.observe(\.isTerminated) { [weak self, weak app] running, _ in
                guard running.isTerminated else { return }
                DispatchQueue.main.async {
                    guard let self, let app, self.apps[app.pid] === app else { return }
                    self.remove(pid: app.pid)
                }
            },
        ]
        onAppAdded?(app)
        subscribe(app, attempt: 0)
    }

    private func remove(pid: pid_t) {
        guard let app = apps.removeValue(forKey: pid) else { return }
        app.stateTokens = []
        if let source = app.observer.map(AXObserverGetRunLoopSource) { CFRunLoopRemoveSource(observerLoop, source, .defaultMode) }
        windows = windows.filter { $0.value.app.pid != pid }
        onChange?()
    }

    private func subscribe(_ app: TrackedApp, attempt: Int) {
        app.queue.async { [weak self] in
            guard let self else { return }
            if app.observer == nil {
                var observer: AXObserver?
                AXObserverCreate(app.pid, { _, element, name, context in
                    guard let context else { return }
                    Unmanaged<WindowTracker>.fromOpaque(context).takeUnretainedValue().received(element, name as String)
                }, &observer)
                guard let observer else { return }
                app.observer = observer
                CFRunLoopAddSource(observerLoop, AXObserverGetRunLoopSource(observer), .defaultMode)
            }
            let context = Unmanaged.passUnretained(self).toOpaque()
            var retry = false
            for name in Self.appEvents {
                let result = AXObserverAddNotification(app.observer!, app.element, name as CFString, context)
                if result == .cannotComplete || result == .failure { retry = true }
            }
            scan(app)
            // Apps that are still launching refuse at first.
            if retry, attempt < 8, !app.running.isTerminated {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 * Double(attempt + 1)) { [weak self] in
                    self?.subscribe(app, attempt: attempt + 1)
                }
            }
        }
    }

    private func activated(_ running: NSRunningApplication) {
        let stamp = tick(), pid = running.processIdentifier
        if apps[pid] == nil { add(running) }
        guard let app = apps[pid] else { return }
        app.lastUsed = stamp
        onAppChange?()
        app.queue.async { [weak self] in
            guard let window = app.element.element(kAXFocusedWindowAttribute) else { return }
            self?.read(window, app, focusedAt: stamp)
        }
    }

    // MARK: Accessibility events (observer thread)

    private func received(_ element: AXUIElement, _ name: String) {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        DispatchQueue.main.async { [weak self] in
            guard let self, let app = apps[pid] else { return }
            switch name {
            case kAXUIElementDestroyedNotification:
                guard let gone = windows.values.first(where: { $0.app === app && $0.matches(element) }) else { return }
                windows[gone.id] = nil
                onChange?()
            case kAXTitleChangedNotification:
                // Busy apps change titles constantly. Only note it, and read the title when it is needed.
                windows.values.first { $0.app === app && $0.matches(element) }?.titleStale = true
            case kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification:
                windows.values.first { $0.app === app && $0.matches(element) }?.minimized = name == kAXWindowMiniaturizedNotification
                onChange?()
            case kAXWindowCreatedNotification:
                app.queue.async { self.read(element, app, focusedAt: nil) }
            default:
                let stamp = app.running.isActive ? tick() : nil
                app.queue.async { self.read(element, app, focusedAt: stamp) }
            }
        }
    }

    // MARK: Reading windows (app queue)

    private func scan(_ app: TrackedApp) {
        for window in app.element.elements(kAXWindowsAttribute) { read(window, app, focusedAt: nil) }
        // This one is often available even when it is on another Space.
        if let main = app.element.element(kAXMainWindowAttribute) { read(main, app, focusedAt: nil) }
    }

    /// Call on the app's queue. Gives a Space change up to a second to finish.
    func waitForElement(_ id: UInt32, _ app: TrackedApp) -> AXUIElement? {
        for _ in 0..<10 {
            for window in app.element.elements(kAXWindowsAttribute) where SkyLight.windowID(window) == id {
                read(window, app, focusedAt: nil)
                return window
            }
            usleep(100_000)
        }
        return nil
    }

    @discardableResult
    private func read(_ element: AXUIElement, _ app: TrackedApp, focusedAt stamp: Int?) -> UInt32? {
        guard let id = SkyLight.windowID(element) else { return nil }
        var raw: CFArray?
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXMinimizedAttribute, kAXSizeAttribute, "AXFullScreen"]
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw) == .success,
              let values = raw as? [Any], values.count == names.count else { return nil }
        let subrole = values[1] as? String, title = values[2] as? String ?? ""
        let minimized = values[3] as? Bool ?? false, fullscreen = values[5] as? Bool ?? false
        var size = CGSize.zero
        let sizeRef = values[4] as CFTypeRef
        if CFGetTypeID(sizeRef) == AXValueGetTypeID() { AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) }
        guard values[0] as? String == kAXWindowRole, size.width >= 100 || minimized, size.height >= 60 || minimized else { return nil }
        let real = subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole && size.height >= 120 || fullscreen
        guard real else { return nil }
        DispatchQueue.main.async { [weak self] in
            self?.store(element, id, app, title: title, minimized: minimized, size: size, stamp: stamp)
        }
        return id
    }

    private func store(_ element: AXUIElement, _ id: UInt32, _ app: TrackedApp, title: String, minimized: Bool, size: CGSize, stamp: Int?) {
        guard apps[app.pid] === app else { return }
        if let known = windows[id] {
            known.title = title
            known.minimized = minimized
            if known.element == nil { known.element = element; watch(element, app) }
            if let stamp { known.lastUsed = max(known.lastUsed, stamp) }
        } else {
            let order = stamp ?? initialOrder.removeValue(forKey: id) ?? -100_000 + Int(id % 90_000)
            windows[id] = TrackedWindow(id: id, element: element, app: app, title: title, minimized: minimized, size: size, lastUsed: order)
            watch(element, app)
        }
        if let stamp { app.lastUsed = max(app.lastUsed, stamp) }
        onChange?()
    }

    private func watch(_ element: AXUIElement, _ app: TrackedApp) {
        app.queue.async { [weak self] in
            guard let self, let observer = app.observer else { return }
            let context = Unmanaged.passUnretained(self).toOpaque()
            for name in Self.windowEvents { AXObserverAddNotification(observer, element, name as CFString, context) }
        }
    }

    /// Lists a window known only to the window server. Without a role to go by, be strict about what counts as a window.
    private func storeUnvisited(_ info: ListedWindow, _ app: TrackedApp) {
        guard apps[app.pid] === app, windows[info.id] == nil, app.running.activationPolicy == .regular,
              info.alpha > 0, !info.title.isEmpty, info.frame.width >= 200, info.frame.height >= 120 else { return }
        let order = initialOrder.removeValue(forKey: info.id) ?? -100_000 + Int(info.id % 90_000)
        windows[info.id] = TrackedWindow(id: info.id, element: nil, app: app, title: info.title, minimized: false, size: info.frame.size, lastUsed: order)
        onChange?()
    }

    private func tick() -> Int { clock += 1; return clock }

    /// Marks a window as most recent at once, without waiting for the app to report it.
    func touch(_ window: TrackedWindow) { window.lastUsed = tick(); window.app.lastUsed = window.lastUsed }

    // MARK: Before showing

    struct ListedWindow { let id: UInt32; let pid: pid_t; let layer: Int; let frame: CGRect; let title: String; let alpha: Double }

    static func windowList(onScreen: Bool) -> [ListedWindow] {
        let options: CGWindowListOption = onScreen ? [.optionOnScreenOnly, .excludeDesktopElements] : [.optionAll, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { info in
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  let id = info[kCGWindowNumber as String] as? UInt32, let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = info[kCGWindowBounds as String], let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary)
            else { return nil }
            return ListedWindow(id: id, pid: pid, layer: layer, frame: frame,
                                title: info[kCGWindowName as String] as? String ?? "", alpha: info[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    /// Asks only about the given windows, which is much cheaper than listing all of them.
    private static func frames(of ids: [UInt32]) -> [UInt32: CGRect] {
        guard !ids.isEmpty else { return [:] }
        var values = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let array = CFArrayCreate(nil, &values, values.count, nil),
              let list = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] else { return [:] }
        var out: [UInt32: CGRect] = [:]
        for info in list {
            if let id = info[kCGWindowNumber as String] as? UInt32, let bounds = info[kCGWindowBounds as String],
               let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary) { out[id] = frame }
        }
        return out
    }

    /// Fast pass over geometry and Spaces, done each time the switcher opens.
    func refresh() {
        let known = Self.frames(of: Array(windows.keys))
        let map = SkyLight.spaceMap()
        var unresolved: Set<pid_t> = []
        for window in windows.values {
            guard let info = known[window.id] else { windows[window.id] = nil; continue }
            window.frame = info
            guard let ids = SkyLight.spaces(of: window.id) else { continue }
            window.spaces = ids
            let spaces = ids.compactMap { map[$0] }
            window.visibleSpace = spaces.isEmpty || spaces.contains { $0.visible }
            window.fullscreen = spaces.contains { $0.fullscreen }
            window.spaceNumber = spaces.count == 1 ? spaces[0].number : nil
            if window.element == nil, window.visibleSpace { unresolved.insert(window.app.pid) }
        }
        for app in unresolved.compactMap({ apps[$0] }) { app.queue.async { [weak self] in self?.scan(app) } }
    }

    /// Reads titles that changed since the last look.
    func refreshTitles() {
        for window in windows.values where window.titleStale {
            window.titleStale = false
            guard let element = window.element else { continue }
            window.app.queue.async { [weak self] in
                guard let title = element.string(kAXTitleAttribute) else { return }
                DispatchQueue.main.async {
                    guard window.title != title else { return }
                    window.title = title
                    self?.onChange?()
                }
            }
        }
    }

    /// Accessibility only lists windows on visited Spaces. Look the rest up by element number.
    func findMissing() {
        var wanted: [pid_t: [UInt32: ListedWindow]] = [:]
        for info in Self.windowList(onScreen: false) where info.layer == 0 && windows[info.id] == nil && info.frame.width >= 100 && info.frame.height >= 60 {
            guard let app = apps[info.pid], !app.searched.contains(info.id),
                  SkyLight.spaces(of: info.id)?.isEmpty == false else { continue }
            wanted[info.pid, default: [:]][info.id] = info
        }
        for (pid, ids) in wanted {
            guard let app = apps[pid] else { continue }
            app.searched.formUnion(ids.keys)
            app.queue.async { [weak self] in
                guard let self else { return }
                var left = ids
                for window in app.element.elements(kAXWindowsAttribute) {
                    guard let id = SkyLight.windowID(window) else { continue }
                    left.removeValue(forKey: id)
                    read(window, app, focusedAt: nil)
                }
                let deadline = Date().addingTimeInterval(0.25)
                var index: UInt64 = 0
                while !left.isEmpty, index < 4000, Date() < deadline {
                    if let element = SkyLight.element(pid: pid, index: index),
                       element.string(kAXRoleAttribute) == kAXWindowRole, let id = SkyLight.windowID(element), left.removeValue(forKey: id) != nil {
                        AXUIElementSetMessagingTimeout(element, 1)
                        read(element, app, focusedAt: nil)
                    }
                    index += 1
                }
                let unvisited = Array(left.values)
                DispatchQueue.main.async {
                    for info in unvisited { self.storeUnvisited(info, app) }
                }
            }
        }
    }

    // MARK: Badges

    /// Unread counts, read from the Dock.
    func refreshBadges(_ done: @escaping () -> Void) {
        guard let dock = apps.values.first(where: { $0.bundleID == "com.apple.dock" })?.element
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first.map({ AXUIElementCreateApplication($0.processIdentifier) })
        else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var badges: [String: String] = [:]
            for list in dock.elements(kAXChildrenAttribute) {
                for item in list.elements(kAXChildrenAttribute) {
                    if let label = item.string("AXStatusLabel"), let url = item.value(kAXURLAttribute) as? URL {
                        badges[url.standardizedFileURL.path] = label
                    }
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                for app in self.apps.values {
                    app.badge = app.running.bundleURL.flatMap { badges[$0.standardizedFileURL.path] }
                }
                done()
            }
        }
    }
}

private extension CFRunLoopSourceContext {
    /// CFRunLoopSourceCreate copies the context, so a short-lived pointer is enough.
    var pointer: UnsafeMutablePointer<CFRunLoopSourceContext> {
        let p = UnsafeMutablePointer<CFRunLoopSourceContext>.allocate(capacity: 1)
        p.initialize(to: self)
        return p
    }
}
