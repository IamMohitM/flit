import AppKit
import ApplicationServices
import FlitKit
import ServiceManagement

final class Agent: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = SettingsStore()
    private let tap = HotkeyTap()
    private let tracker = WindowTracker()
    private lazy var controller = SwitcherController(settings: store.current, tracker: tracker, tap: tap)
    private var statusItem: NSStatusItem?
    private var settingsProcess: Process?
    private var running = false
    private var paused = false
    private var recordingTimeout: DispatchWorkItem?
    private var updateTimer: Timer?
    private var update: Updater.Release?

    func applicationDidFinishLaunching(_ note: Notification) {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if others.contains(where: { $0.processIdentifier != getpid() && $0.executableURL == Bundle.main.executableURL }) { return NSApp.terminate(nil) }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
        store.onChange = { [weak self] _ in self?.apply() }
        tap.onOutput = { [weak self] output, event in self?.received(output, event) }
        tracker.onAppChange = { [weak self] in self?.updateSuppression() }
        listen()
        apply()
        if !startIfTrusted() {
            openSettings(page: "permissions")
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
                if self?.startIfTrusted() != false { timer.invalidate() }
            }
        }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { openSettings(); return false }

    private func updateStatusIcon() {
        let name = running ? "rectangle.on.rectangle.angled" : "exclamationmark.triangle"
        statusItem?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: running ? "Flit" : "Flit needs permission")
    }

    @discardableResult
    private func startIfTrusted() -> Bool {
        guard !running else { return true }
        guard AXIsProcessTrusted(), tap.start() else { return false }
        running = true
        tracker.onAppAdded = { [weak self] in self?.controller.prepareIcon($0) }
        tracker.start()
        apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.controller.warmUp() }
        #if FLIT_SELFTEST
        SelfTest.run(tracker: tracker, controller: controller)
        #endif
        updateStatusIcon()
        sendStatus()
        return true
    }

    // MARK: Settings

    private func apply() {
        let s = store.current
        controller.settings = s
        let bindings = s.shortcuts.filter(\.enabled).compactMap { p in
            p.key.flatMap { $0.isUsable ? HotkeyEngine.Binding(id: p.id, combo: $0, reverse: p.reverseKey, sticky: p.release == .stayOpen) : nil }
        }
        tap.with { $0.bindings = bindings }
        updateSuppression()
        if s.general.showMenuBarIcon { addStatusItem() } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        applyLoginItem(s.general.launchAtLogin)
        applyUpdateChecks(s.general.checkForUpdates)
    }

    /// Looks now and then once a day. A new version shows up in the menu; nothing installs by itself.
    private func applyUpdateChecks(_ wanted: Bool) {
        guard wanted != (updateTimer != nil) else { return }
        updateTimer?.invalidate()
        updateTimer = nil
        guard wanted else { return update = nil }
        let look = { [weak self] in
            _ = Task { @MainActor in
                // Offline is normal here, so failures stay quiet and keep the last answer.
                guard let found = try? await Updater.check() else { return }
                self?.update = found
            }
        }
        let timer = Timer.scheduledTimer(withTimeInterval: 86_400, repeats: true) { _ in look() }
        timer.tolerance = 3_600
        updateTimer = timer
        look()
    }

    private func applyLoginItem(_ wanted: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let service = SMAppService.mainApp
        do {
            if wanted, service.status != .enabled { try service.register() }
            if !wanted, service.status == .enabled { try service.unregister() }
        } catch { NSLog("Flit: login item: \(error.localizedDescription)") }
    }

    private func updateSuppression() {
        let front = NSWorkspace.shared.frontmostApplication
        var off = paused
        switch store.current.rules.first(where: { $0.bundleID == front?.bundleIdentifier })?.ignore {
        case .always: off = true
        case .fullscreen:
            tracker.refresh()
            off = off || tracker.windows.values.filter { $0.app.pid == front?.processIdentifier }.max { $0.lastUsed < $1.lastUsed }?.fullscreen == true
        default: break
        }
        tap.with { $0.suppressed = off }
        // Registered hot keys would steal the keys from the app, so drop them too.
        tap.registerFallback(off || !running ? [] : tap.with { $0.bindings.map(\.combo) })
    }

    private func received(_ output: HotkeyEngine.Output, _ event: CGEvent?) {
        if case .recorded(let combo) = output {
            recordingTimeout?.cancel()
            IPC.recorded.post(["keyCode": "\(combo.keyCode)", "modifiers": "\(combo.modifiers.rawValue)"])
        } else { controller.handle(output, event: event) }
    }

    // MARK: Messages from the settings window

    private func listen() {
        IPC.queryStatus.observe { [weak self] _ in self?.sendStatus() }
        IPC.startRecording.observe { [weak self] _ in
            // Only while our own settings window is open, and only for the next shortcut.
            guard let self, settingsProcess?.isRunning == true else { return }
            tap.with { $0.recording = true }
            recordingTimeout?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.tap.with { $0.recording = false } }
            recordingTimeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
        }
        IPC.stopRecording.observe { [weak self] _ in self?.tap.with { $0.recording = false } }
        IPC.askAccessibility.observe { _ in
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        }
        IPC.askScreenRecording.observe { _ in _ = CGRequestScreenCaptureAccess() }
        IPC.relaunch.observe { [weak self] _ in self?.relaunch() }
        IPC.quit.observe { _ in NSApp.terminate(nil) }
    }

    private func sendStatus() {
        IPC.status.post(["accessibility": AXIsProcessTrusted() ? "1" : "0", "screen": CGPreflightScreenCaptureAccess() ? "1" : "0",
                         "running": running ? "1" : "0"])
    }

    private func relaunch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 $1 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$0\"", Bundle.main.bundlePath, "\(getpid())"]
        try? task.run()
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) { settingsProcess?.terminate() }

    // MARK: Menu bar

    private func addStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateStatusIcon()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, _ key: String = "") {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        if !running { add("Flit Is Off: Permission Needed…", #selector(openPermissions)) }
        add("Settings…", #selector(openSettingsMenu), ",")
        add(update.map { "Update to Flit \($0.version)…" } ?? "Check for Updates…", #selector(checkForUpdates))
        add(paused ? "Resume Flit" : "Pause Flit", #selector(togglePause))
        menu.addItem(.separator())
        add("Quit Flit", #selector(quit), "q")
    }

    @objc private func openPermissions() { openSettings(page: "permissions") }
    @objc private func openSettingsMenu() { openSettings() }
    @objc private func checkForUpdates() {
        if settingsProcess?.isRunning == true { IPC.checkForUpdates.post() }
        openSettings(page: "general", checkForUpdates: true)
    }
    @objc private func togglePause() { paused.toggle(); statusItem?.button?.appearsDisabled = paused; updateSuppression() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func openSettings(page: String? = nil, checkForUpdates: Bool = false) {
        if let process = settingsProcess, process.isRunning {
            NSRunningApplication(processIdentifier: process.processIdentifier)?.activate()
            return
        }
        guard let url = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("FlitSettings") else { return }
        let process = Process()
        process.executableURL = url
        process.arguments = (page.map { ["--page", $0] } ?? []) + (checkForUpdates ? ["--check-for-updates"] : [])
        do { try process.run(); settingsProcess = process } catch { NSLog("Flit: could not open settings: \(error.localizedDescription)") }
    }
}

#if FLIT_SELFTEST
if CommandLine.arguments.contains("--panel-test") { SelfTest.panelTest() }
#endif
if CommandLine.arguments.contains("--demo") {
    Demo.run()
} else {
    let agent = Agent()
    NSApplication.shared.delegate = agent
    NSApplication.shared.setActivationPolicy(.accessory)
    NSApplication.shared.run()
}
