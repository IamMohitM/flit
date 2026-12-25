import SwiftUI
import FlitKit

typealias Settings = FlitKit.Settings

/// The settings window runs as its own process, so none of its memory stays behind in the switcher.
struct FlitSettingsApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @StateObject private var model = Model()

    var body: some Scene {
        Window("Flit Settings", id: "settings") {
            RootView().environmentObject(model).frame(minWidth: 820, minHeight: 600)
        }
        .defaultSize(width: 900, height: 720)
        .windowResizability(.contentMinSize)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.setActivationPolicy(.regular)
        if let icon = Bundle.main.image(forResource: "Flit") { NSApp.applicationIconImage = icon }
        NSApp.activate()
    }
    /// Closing the window ends only this process. Quitting, with ⌘ Q or from the Dock, ends the switcher too.
    private var windowClosed = false
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { windowClosed = true; return true }
    /// Set while an update installs. Quitting waits for it, so a half-finished install leaves nothing behind.
    static var installing = false { didSet { if !installing, quitting { NSApp.reply(toApplicationShouldTerminate: true) } } }
    private static var quitting = false
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard Self.installing else { return .terminateNow }
        Self.quitting = true
        return .terminateLater
    }
    func applicationWillTerminate(_ note: Notification) { if !windowClosed { IPC.quit.post() } }
}

@MainActor
final class Model: ObservableObject {
    private let store = SettingsStore()
    @Published var settings: Settings { didSet { if settings != oldValue { store.save(settings) } } }
    @Published var page: Page
    @Published var accessibility = false
    @Published var screenRecording = false
    @Published var agentRunning = false
    /// The shortcut being recorded, if any.
    @Published var recording: String?
    @Published var update = UpdateState.idle
    private var localMonitor: Any?

    init() {
        settings = store.current
        let args = CommandLine.arguments
        page = args.firstIndex(of: "--page").flatMap { args.indices.contains($0 + 1) ? Page(rawValue: args[$0 + 1]) : nil } ?? .appearance
        store.onChange = { [weak self] next in MainActor.assumeIsolated { self?.settings = next } }
        IPC.status.observe { [weak self] info in
            MainActor.assumeIsolated {
                self?.accessibility = info["accessibility"] == "1"
                self?.screenRecording = info["screen"] == "1"
                self?.agentRunning = info["running"] == "1"
            }
        }
        IPC.recorded.observe { [weak self] info in
            guard let code = info["keyCode"].flatMap(Int.init), let mods = info["modifiers"].flatMap(Int.init) else { return }
            MainActor.assumeIsolated { self?.finishRecording(KeyCombo(keyCode: code, modifiers: KeyModifiers(rawValue: mods))) }
        }
        IPC.checkForUpdates.observe { [weak self] _ in
            MainActor.assumeIsolated { self?.page = .general; self?.checkForUpdates() }
        }
        IPC.queryStatus.post()
        if args.contains("--check-for-updates") || settings.general.checkForUpdates { checkForUpdates() }
    }

    enum UpdateState: Equatable {
        case idle, checking, current, available(Updater.Release), installing(Updater.Release), failed(String)
        var busy: Bool {
            switch self {
            case .checking, .installing: return true
            default: return false
            }
        }
    }

    func checkForUpdates() {
        guard !update.busy else { return }
        update = .checking
        Task {
            do { update = try await Updater.check().map { .available($0) } ?? .current } catch { update = .failed(error.localizedDescription) }
        }
    }

    func install(_ release: Updater.Release) {
        guard !update.busy else { return }
        update = .installing(release)
        Delegate.installing = true
        Task {
            defer { Delegate.installing = false }
            // The switcher closes this window too, then opens the new version.
            do { try await Updater.install(release); IPC.relaunch.post() } catch { update = .failed(error.localizedDescription) }
        }
    }

    static let reverseSuffix = "/reverse"

    func startRecording(_ id: String) {
        stopRecording()
        recording = id
        // The agent records, because it can see shortcuts macOS reserves, such as ⌘ Tab.
        IPC.startRecording.post()
        // Until the agent has permission, record here instead.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let combo = KeyCombo(keyCode: Int(event.keyCode), modifiers: KeyModifiers(event.modifierFlags))
            MainActor.assumeIsolated {
                if event.keyCode == 53, combo.modifiers.isEmpty { self?.stopRecording() } else if combo.isUsable { self?.finishRecording(combo) }
            }
            return nil
        }
    }

    func stopRecording() {
        guard recording != nil else { return }
        recording = nil
        IPC.stopRecording.post()
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
    }

    private func finishRecording(_ combo: KeyCombo) {
        for i in settings.shortcuts.indices {
            if settings.shortcuts[i].id == recording { settings.shortcuts[i].key = combo }
            if settings.shortcuts[i].id + Self.reverseSuffix == recording { settings.shortcuts[i].reverseKey = combo }
        }
        stopRecording()
    }
}

FlitSettingsApp.main()
