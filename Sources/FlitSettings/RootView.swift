import Combine
import SwiftUI
import FlitKit

enum Page: String, CaseIterable, Identifiable {
    case appearance, shortcuts, controls, apps, general, permissions
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .appearance: return "paintbrush"
        case .shortcuts: return "command"
        case .controls: return "keyboard"
        case .apps: return "square.grid.2x2"
        case .general: return "gearshape"
        case .permissions: return "lock.shield"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: Model

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: Binding(get: { model.page }, set: { if let p = $0 { model.page = p } })) { page in
                Label(page.title, systemImage: page.symbol).tag(page)
            }
            .navigationSplitViewColumnWidth(190)
        } detail: {
            Group {
                switch model.page {
                case .appearance: AppearancePage()
                case .shortcuts: ShortcutsPage()
                case .controls: ControlsPage()
                case .apps: AppsPage()
                case .general: GeneralPage()
                case .permissions: PermissionsPage()
                }
            }
            .navigationTitle(model.page.title)
        }
    }
}

// MARK: - Shared controls

struct Choice<T: Hashable>: View {
    let title: String
    @Binding var value: T
    let options: [(T, String)]
    init(_ title: String, _ value: Binding<T>, _ options: [(T, String)]) { self.title = title; _value = value; self.options = options }
    var body: some View {
        Picker(title, selection: $value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
    }
}

struct Amount: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String
    init(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, step: Double = 1, format: @escaping (Double) -> String = { "\(Int($0)) pt" }) {
        self.title = title; _value = value; self.range = range; self.step = step; self.format = format
    }
    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: Binding(get: { value }, set: { value = ($0 / step).rounded() * step }), in: range)
                    .frame(width: 200)
                    .accessibilityLabel(title)
                Text(format(value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 58, alignment: .trailing)
            }
        }
    }
}

private let percent: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }

// MARK: - Appearance

struct AppearancePage: View {
    @EnvironmentObject var model: Model

    /// Shortcuts that ignore the layout chosen here.
    private var overrides: [String] {
        model.settings.shortcuts.filter { $0.enabled && $0.layout != nil && $0.layout != model.settings.appearance.layout }
            .map { $0.key?.display ?? $0.name }
    }

    var body: some View {
        let look = $model.settings.appearance
        VStack(spacing: 0) {
            PreviewStage(look: model.settings.appearance)
                .frame(height: 250)
            Form {
                Section {
                    Picker("Layout", selection: look.layout) {
                        Label("Thumbnails", systemImage: "rectangle.grid.2x2").tag(LayoutStyle.thumbnails)
                        Label("Icons", systemImage: "app").tag(LayoutStyle.icons)
                        Label("List", systemImage: "list.bullet").tag(LayoutStyle.list)
                    }
                    .pickerStyle(.segmented)
                    if !overrides.isEmpty {
                        LabeledContent {
                            Button("Use This Layout Everywhere") {
                                for i in model.settings.shortcuts.indices { model.settings.shortcuts[i].layout = nil }
                            }
                        } label: {
                            Label("\(overrides.formatted()) \(overrides.count == 1 ? "has its" : "have their") own layout, set in Shortcuts.", systemImage: "info.circle")
                                .foregroundStyle(.secondary)
                        }
                    }
                    switch model.settings.appearance.layout {
                    case .thumbnails: Amount("Preview height", look.thumbnailHeight, 90...320, step: 5)
                    case .icons: Amount("Icon size", look.iconSize, 48...160, step: 4)
                    case .list:
                        Amount("Row height", look.rowHeight, 28...60, step: 2)
                        Amount("Width", look.listWidth, 360...1000, step: 20)
                    }
                }
                Section("Style") {
                    Choice("Theme", look.theme, [(.auto, "Match system"), (.light, "Light"), (.dark, "Dark")])
                    Choice("Material", look.material, [(.glass, "Liquid Glass"), (.frosted, "Frosted"), (.solid, "Solid")])
                    if model.settings.appearance.material != .solid { Amount("Background tint", look.tint, 0...1, step: 0.05, format: percent) }
                    AccentRow(value: look.accent)
                    Choice("Selection", look.selection, [(.fill, "Fill"), (.outline, "Outline"), (.both, "Fill and outline")])
                    Amount("Corner radius", look.cornerRadius, 0...48, step: 2)
                    Amount("Spacing", look.spacing, 0...32)
                    Amount("Dim the screen behind", look.dim, 0...0.7, step: 0.05, format: percent)
                    Choice("Motion", look.motion, [(.none, "None"), (.subtle, "Subtle"), (.fluid, "Fluid")])
                }
                Section("Labels") {
                    Choice("Title", look.titles, [(.window, "Window title"), (.app, "App name"), (.both, "App and window"), (.none, "None")])
                    Amount("Text size", look.fontSize, 10...20, step: 0.5, format: { String(format: "%.1f pt", $0) })
                    Toggle("App icon", isOn: look.showAppIcon)
                    Toggle("Unread badges", isOn: look.showBadges)
                    Toggle("Minimized, hidden and full screen marks", isOn: look.showStatus)
                    Toggle("Desktop number", isOn: look.showSpaces)
                    Toggle("Number keys 1–9", isOn: look.showNumbers)
                }
                Section("Placement") {
                    Choice("Show on", look.screen, [(.active, "Screen with the active window"), (.mouse, "Screen with the pointer"), (.main, "Main screen")])
                    Choice("Position", look.position, [(.top, "Top"), (.center, "Center"), (.bottom, "Bottom")])
                    Amount("Maximum width", look.maxWidth, 0.3...0.96, step: 0.02, format: percent)
                    Amount("Maximum height", look.maxHeight, 0.2...0.96, step: 0.02, format: percent)
                }
                Section { Button("Reset Appearance") { model.settings.appearance = Appearance() } }
            }
            .formStyle(.grouped)
        }
    }
}

struct AccentRow: View {
    @Binding var value: String
    private let swatches = ["#0A84FF", "#7C5CFF", "#FF4F8B", "#FF6B3D", "#F5B301", "#2FB67C", "#8E8E93"]
    var body: some View {
        LabeledContent("Accent") {
            HStack(spacing: 8) {
                Button { value = "system" } label: { Text("System") }
                    .buttonStyle(.bordered)
                    .tint(value == "system" ? .accentColor : nil)
                ForEach(swatches, id: \.self) { hex in
                    Button { value = hex } label: {
                        Circle().fill(Color(nsColor: NSColor(hex: hex) ?? .gray)).frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(.primary.opacity(value == hex ? 0.9 : 0), lineWidth: 2).padding(-3))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Accent \(hex)")
                }
                ColorPicker("Custom accent", selection: Binding(
                    get: { Color(nsColor: .accent(value)) }, set: { value = NSColor($0).hex }), supportsOpacity: false)
                    .labelsHidden()
            }
        }
    }
}

/// The real switcher view, drawn on a sample desktop and scaled to fit.
struct PreviewStage: View {
    let look: Appearance
    private let stage = CGSize(width: 1200, height: 640)
    var body: some View {
        GeometryReader { geo in
            let scale = min(1, max(geo.size.width / stage.width, geo.size.height / stage.height))
            ZStack {
                LinearGradient(colors: ["#0B3D5C", "#2F7F86", "#E9A66B", "#C5546B"].map { Color(nsColor: NSColor(hex: $0)!) },
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Color.black.opacity(look.dim)
                SurfacePreview(look: look, stage: CGSize(width: geo.size.width / scale, height: geo.size.height / scale))
                    .scaleEffect(scale)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .accessibilityLabel("Preview")
    }
}

struct SurfacePreview: NSViewRepresentable {
    let look: Appearance
    let stage: CGSize
    static let samples = SampleItems.make(count: 7)

    func makeNSView(context: Context) -> SwitcherSurface { let v = SwitcherSurface(); update(v); return v }
    func updateNSView(_ view: SwitcherSurface, context: Context) { update(view) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SwitcherSurface, context: Context) -> CGSize? { nsView.switcher.layout.panel }

    private func update(_ view: SwitcherSurface) {
        var look = look
        // In a window, frosted material can only sample what is behind the whole window, so stay in proportion with the stage.
        look.maxWidth = min(look.maxWidth, 0.94)
        look.maxHeight = min(look.maxHeight, 0.94)
        let size = view.switcher.configure(items: Self.samples, selected: 1, style: look.layout, appearance: look,
                                           bounds: stage, scale: 2, query: nil)
        view.apply(look, size: size)
        view.invalidateIntrinsicContentSize()
    }
}

// MARK: - Shortcuts

struct ShortcutsPage: View {
    @EnvironmentObject var model: Model
    @State private var open: Set<String> = ["apps"]

    var body: some View {
        Form {
            ForEach($model.settings.shortcuts) { $p in
                Section {
                    HStack(spacing: 12) {
                        Toggle("Enabled", isOn: $p.enabled).labelsHidden().toggleStyle(.switch).accessibilityLabel("Enable \(p.name)")
                        TextField("Name", text: $p.name).labelsHidden().textFieldStyle(.plain).font(.headline)
                        Spacer()
                        Recorder(id: p.id, key: p.key)
                        Button { if !open.insert(p.id).inserted { open.remove(p.id) } } label: {
                            Image(systemName: "chevron.down").rotationEffect(.degrees(open.contains(p.id) ? 180 : 0))
                        }
                        .buttonStyle(.borderless).accessibilityLabel(open.contains(p.id) ? "Hide options" : "Show options")
                    }
                    if open.contains(p.id) { options($p) }
                } footer: {
                    if conflict(p) { Text("Another enabled shortcut uses the same keys. The first one in this list wins.").foregroundStyle(.orange) }
                }
            }
            Section {
                Button("Add Shortcut", systemImage: "plus") {
                    let p = Profile()
                    model.settings.shortcuts.append(p)
                    open.insert(p.id)
                }
            } footer: { Text("The backwards key works while the switcher is open. Holding Shift with a shortcut also goes backwards. While switching, press another shortcut to change to its list.") }
        }
        .formStyle(.grouped)
        .onDisappear { model.stopRecording() }
    }

    private func conflict(_ p: Profile) -> Bool {
        p.enabled && p.key != nil && model.settings.shortcuts.contains { $0.id != p.id && $0.enabled && $0.key == p.key }
    }

    @ViewBuilder private func options(_ p: Binding<Profile>) -> some View {
        let include: [(Inclusion, String)] = [(.show, "Show"), (.last, "Show at the end"), (.hide, "Hide")]
        LabeledContent("Go backwards") {
            HStack {
                if p.wrappedValue.reverseKey != nil {
                    Button("Clear", systemImage: "xmark.circle.fill") { p.wrappedValue.reverseKey = nil }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
                Recorder(id: p.wrappedValue.id + Model.reverseSuffix, key: p.wrappedValue.reverseKey)
            }
        }
        Choice("Apps", p.apps, [(.all, "All apps"), (.active, "Current app"), (.others, "All but the current app")])
        Choice("Desktops", p.spaces, [(.all, "All desktops"), (.visible, "Visible desktops")])
        Choice("Screens", p.screens, [(.all, "All screens"), (.current, "The screen showing Flit")])
        Choice("Minimized windows", p.minimized, include)
        Choice("Hidden apps", p.hidden, include)
        Choice("Full screen windows", p.fullscreen, include)
        Choice("Apps with no windows", p.windowless, include)
        Toggle("One entry per app", isOn: p.onePerApp)
        Choice("Order", p.sort, [(.recent, "Most recent first"), (.title, "Title"), (.app, "App name"), (.space, "Desktop")])
        Choice("Layout", p.layout, [(nil, "Same as Appearance"), (.thumbnails, "Thumbnails"), (.icons, "Icons"), (.list, "List")])
        Choice("When keys are released", p.release, [(.focus, "Switch to the selection"), (.stayOpen, "Stay open until Return")])
        Button("Delete Shortcut", role: .destructive) { model.settings.shortcuts.removeAll { $0.id == p.wrappedValue.id } }
    }
}

struct Recorder: View {
    @EnvironmentObject var model: Model
    let id: String
    let key: KeyCombo?
    var body: some View {
        let active = model.recording == id
        Button { active ? model.stopRecording() : model.startRecording(id) } label: {
            Text(active ? "Press keys…" : key?.display ?? "Record").monospacedDigit().frame(minWidth: 88)
        }
        .buttonStyle(.bordered)
        .tint(active ? .accentColor : nil)
        .help("Click, then press the new shortcut")
    }
}

// MARK: - Controls

struct ControlsPage: View {
    @EnvironmentObject var model: Model
    var body: some View {
        let c = $model.settings.controls
        Form {
            Section {
                Amount("Delay before showing", c.showDelay, 0...400, step: 10, format: { "\(Int($0)) ms" })
            } footer: { Text("Release the keys within this time to jump straight to the previous window, with nothing drawn.") }
            Section("Keyboard") {
                Choice("Search", c.search, [(.slash, "Press / to search"), (.type, "Just start typing"), (.off, "Off")])
                Toggle("Press 1–9 to jump", isOn: c.numberJump)
                Toggle("Move with H J K L", isOn: c.vimKeys)
                Toggle("Wrap around at the ends", isOn: c.wrapAround)
            }
            Section {
                LetterRow(title: "Close window", value: c.closeKey)
                LetterRow(title: "Minimize window", value: c.minimizeKey)
                LetterRow(title: "Hide app", value: c.hideKey)
                LetterRow(title: "Quit app", value: c.quitKey)
                LetterRow(title: "Full screen", value: c.fullscreenKey)
            } header: { Text("Actions on the selected window") } footer: {
                Text("While searching, add Control: for example ⌃ W closes the selected window.")
            }
            Section("Mouse") {
                Toggle("Select on hover", isOn: c.hoverSelects)
                Toggle("Scroll to move the selection", isOn: c.scrollSelects)
                Toggle("Middle-click closes a window", isOn: c.middleClickCloses)
                Toggle("Window buttons on hovered previews", isOn: c.hoverButtons)
                Toggle("Move the pointer to the new window", isOn: c.moveCursor)
            }
        }
        .formStyle(.grouped)
    }
}

struct LetterRow: View {
    let title: String
    @Binding var value: String
    var body: some View {
        LabeledContent(title) {
            TextField(title, text: Binding(get: { value.uppercased() }, set: { value = String($0.suffix(1)).lowercased() }), prompt: Text("Off"))
                .labelsHidden().multilineTextAlignment(.center).frame(width: 44).textFieldStyle(.roundedBorder)
        }
    }
}

// MARK: - Apps

struct AppsPage: View {
    @EnvironmentObject var model: Model
    var body: some View {
        Form {
            Section {
                if model.settings.rules.isEmpty {
                    ContentUnavailableView("No app rules", systemImage: "square.grid.2x2",
                                           description: Text("Add an app to leave it out of the switcher, or to let it keep its own shortcuts."))
                }
                ForEach($model.settings.rules) { $rule in
                    HStack(spacing: 10) {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleID) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 28, height: 28)
                        }
                        Text(rule.name).lineLimit(1)
                        Spacer()
                        Picker("Listing", selection: $rule.hide) {
                            Text("Listed").tag(HideRule.never)
                            Text("Hide untitled windows").tag(HideRule.untitled)
                            Text("Hidden").tag(HideRule.always)
                        }.labelsHidden().fixedSize()
                        Picker("Shortcuts", selection: $rule.ignore) {
                            Text("Flit works here").tag(IgnoreRule.never)
                            Text("Off in full screen").tag(IgnoreRule.fullscreen)
                            Text("Flit is off here").tag(IgnoreRule.always)
                        }.labelsHidden().fixedSize()
                        Button("Remove", systemImage: "minus.circle") { model.settings.rules.removeAll { $0.id == rule.id } }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }
                }
            } footer: { Text("Turn Flit off in remote desktops, virtual machines and games that need these keys themselves.") }
            Section {
                Menu("Add Running App") {
                    ForEach(running, id: \.0) { id, name in Button(name) { add(id, name) } }
                }
                Button("Choose App…") { choose() }
            }
        }
        .formStyle(.grouped)
    }

    private var running: [(String, String)] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { a in a.bundleIdentifier.map { ($0, a.localizedName ?? $0) } }
            .filter { r in !model.settings.rules.contains { $0.bundleID == r.0 } }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }

    private func add(_ id: String, _ name: String) {
        guard !model.settings.rules.contains(where: { $0.bundleID == id }) else { return }
        model.settings.rules.append(AppRule(bundleID: id, name: name))
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        add(id, FileManager.default.displayName(atPath: url.path))
    }
}

// MARK: - General

struct GeneralPage: View {
    /// Set this once the page is live, for example "https://github.com/sponsors/IamMohitM". While nil, the row is hidden.
    static let donationPage: URL? = nil
    @EnvironmentObject var model: Model
    @State private var problem: String?
    var body: some View {
        let g = $model.settings.general
        Form {
            Section {
                Toggle("Open at login", isOn: g.launchAtLogin)
                Toggle("Show in menu bar", isOn: g.showMenuBarIcon)
            } footer: { Text("With the menu bar icon off, open Flit again from Applications to get back here.") }
            Section {
                updateRow
                Toggle("Check for updates every day", isOn: g.checkForUpdates)
            } footer: { Text("Checking asks GitHub for the latest version. New versions show up here and in the menu bar, and install only when you choose to.") }
            Section {
                Toggle("Window previews", isOn: g.thumbnails)
                Choice("Keep previews in memory", g.keepPreviews, [(0, "Never"), (20, "20 seconds"), (120, "2 minutes"), (-1, "Always")])
                Toggle("Show the selected window at full size", isOn: g.peek)
            } footer: { Text("Shorter uses less memory. Longer shows the last previews instantly, then refreshes them.") }
            Section("Settings file") {
                LabeledContent("Everything here is saved in one readable file, and edits apply at once.") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([SettingsStore.file]) }
                }
                LabeledContent("Move your setup to another Mac.") {
                    HStack { Button("Import…", action: load); Button("Export…", action: export) }
                }
                Button("Reset Everything", role: .destructive) { model.settings = Settings() }
            }
            if let page = Self.donationPage {
                Section {
                    LabeledContent("Flit is free. If you like it, you can support it.") {
                        Button("Donate…") { NSWorkspace.shared.open(page) }
                    }
                } footer: { Text("Opens in your browser.") }
            }
        }
        .formStyle(.grouped)
        .alert("Could not import", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {} message: { Text(problem ?? "") }
    }

    @ViewBuilder private var updateRow: some View {
        LabeledContent {
            switch model.update {
            case .available(let release): Button("Update and Relaunch") { model.install(release) }.buttonStyle(.borderedProminent)
            case .checking, .installing: ProgressView().controlSize(.small)
            case .failed: HStack { Button("Open Download Page") { NSWorkspace.shared.open(Updater.releasesPage) }; Button("Try Again", action: model.checkForUpdates) }
            case .idle, .current: Button("Check for Updates", action: model.checkForUpdates)
            }
        } label: {
            Text("Flit \(Updater.currentVersion)")
            switch model.update {
            case .idle: EmptyView()
            case .checking: Text("Checking…")
            case .current: Text("You have the latest version.")
            case .available(let release): Text("Flit \(release.version) is available.")
            case .installing(let release): Text("Installing Flit \(release.version)…")
            case .failed(let problem): Text(problem)
            }
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Flit Settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try model.settings.encoded().write(to: url) } catch { problem = error.localizedDescription }
    }

    private func load() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), let next = Settings.decode(data) else { return problem = "That file is not a Flit settings file." }
        model.settings = next
    }
}

// MARK: - Permissions

struct PermissionsPage: View {
    @EnvironmentObject var model: Model
    /// macOS 27 renamed the Accessibility permission.
    private static let controlName: String = {
        if #available(macOS 27, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            if !model.accessibility {
                Label("Flit is off until you allow \(Self.controlName).", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Section {
                row(Self.controlName, "Required: Flit does nothing without it. It lets Flit see your shortcuts, list your windows and bring them forward. macOS gives this as one broad permission, which also covers reading and controlling other apps.", granted: model.accessibility, message: .askAccessibility, pane: "Privacy_Accessibility")
                row("Screen Recording", "Optional. Used only to draw window previews. Without it you see app icons.", granted: model.screenRecording, message: .askScreenRecording, pane: "Privacy_ScreenCapture")
            } footer: { Text("Flit goes online only to check for and download updates. Key presses and previews are never saved.") }
            if model.accessibility {
                Section {
                    LabeledContent(model.agentRunning ? "Flit is running." : "Flit has not started yet.") {
                        Button("Relaunch Flit") { IPC.relaunch.post() }
                    }
                } footer: { Text("macOS applies Screen Recording only after a relaunch.") }
            }
        }
        .formStyle(.grouped)
        .onReceive(timer) { _ in IPC.queryStatus.post() }
    }

    private func row(_ title: String, _ detail: String, granted: Bool, message: IPC, pane: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.title2).foregroundStyle(granted ? Color.green : .secondary)
                .accessibilityLabel(granted ? "Allowed" : "Not allowed")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button("Allow…") {
                    message.post()
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
                }
            }
        }
        .padding(.vertical, 4)
    }
}
