import Foundation

// MARK: - Choices

public enum LayoutStyle: String, Codable, CaseIterable, Sendable { case thumbnails, icons, list }
public enum ThemeChoice: String, Codable, CaseIterable, Sendable { case auto, light, dark }
public enum MaterialChoice: String, Codable, CaseIterable, Sendable { case glass, frosted, solid }
public enum SelectionStyle: String, Codable, CaseIterable, Sendable { case fill, outline, both }
public enum TitleContent: String, Codable, CaseIterable, Sendable { case window, app, both, none }
public enum Motion: String, Codable, CaseIterable, Sendable { case none, subtle, fluid }
public enum ScreenChoice: String, Codable, CaseIterable, Sendable { case mouse, active, main }
public enum VerticalPlacement: String, Codable, CaseIterable, Sendable { case top, center, bottom }

public enum AppScope: String, Codable, CaseIterable, Sendable { case all, active, others }
public enum SpaceScope: String, Codable, CaseIterable, Sendable { case all, visible }
public enum ScreenScope: String, Codable, CaseIterable, Sendable { case all, current }
public enum Inclusion: String, Codable, CaseIterable, Sendable { case show, last, hide }
public enum WindowOrder: String, Codable, CaseIterable, Sendable { case recent, title, app, space }
public enum ReleaseAction: String, Codable, CaseIterable, Sendable { case focus, stayOpen }
public enum SearchMode: String, Codable, CaseIterable, Sendable { case off, slash, type }
public enum HideRule: String, Codable, CaseIterable, Sendable { case never, always, untitled }
public enum IgnoreRule: String, Codable, CaseIterable, Sendable { case never, always, fullscreen }

// MARK: - Sections

public struct Appearance: Codable, Equatable, Sendable {
    public var layout = LayoutStyle.thumbnails
    public var theme = ThemeChoice.auto
    public var material = MaterialChoice.glass
    /// "system" or a hex colour such as "#7C5CFF".
    public var accent = "system"
    public var selection = SelectionStyle.fill
    public var tint = 0.45
    public var thumbnailHeight = 150.0
    public var iconSize = 88.0
    public var rowHeight = 40.0
    public var listWidth = 600.0
    public var fontSize = 12.5
    public var cornerRadius = 28.0
    public var spacing = 8.0
    public var maxWidth = 0.82
    public var maxHeight = 0.8
    public var titles = TitleContent.window
    public var showAppIcon = true
    public var showStatus = true
    public var showBadges = true
    public var showSpaces = false
    public var showNumbers = false
    public var dim = 0.0
    public var motion = Motion.subtle
    public var screen = ScreenChoice.active
    public var position = VerticalPlacement.center
    public init() {}
}

public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var name = "New shortcut"
    public var enabled = true
    public var key: KeyCombo?
    /// Moves backwards while this list is open. Shift with the main shortcut always works too.
    public var reverseKey: KeyCombo?
    public var apps = AppScope.all
    public var spaces = SpaceScope.all
    public var screens = ScreenScope.all
    public var minimized = Inclusion.last
    public var hidden = Inclusion.last
    public var fullscreen = Inclusion.show
    public var windowless = Inclusion.hide
    public var onePerApp = false
    public var sort = WindowOrder.recent
    public var release = ReleaseAction.focus
    /// nil uses the layout from Appearance.
    public var layout: LayoutStyle?
    public init() {}

    public static let defaults: [Profile] = {
        var apps = Profile()
        apps.id = "apps"; apps.name = "Applications"
        apps.onePerApp = true; apps.windowless = .last
        apps.key = KeyCombo(keyCode: 48, modifiers: .command)
        apps.reverseKey = KeyCombo(keyCode: 50, modifiers: .command)
        var windows = Profile()
        windows.id = "windows"; windows.name = "Windows of the current app"; windows.apps = .active
        windows.key = KeyCombo(keyCode: 48, modifiers: .option)
        windows.reverseKey = KeyCombo(keyCode: 50, modifiers: .option)
        var all = Profile()
        all.id = "all"; all.name = "All windows"; all.enabled = false
        return [apps, windows, all]
    }()
}

public struct Controls: Codable, Equatable, Sendable {
    public var showDelay = 60.0
    public var hoverSelects = true
    public var scrollSelects = true
    public var middleClickCloses = true
    public var hoverButtons = true
    public var wrapAround = true
    public var numberJump = true
    public var vimKeys = false
    public var search = SearchMode.slash
    public var moveCursor = false
    public var closeKey = "w"
    public var minimizeKey = "m"
    public var hideKey = "h"
    public var quitKey = "q"
    public var fullscreenKey = "f"
    public init() {}
}

public struct AppRule: Codable, Equatable, Identifiable, Sendable {
    public var bundleID = ""
    public var name = ""
    public var hide = HideRule.never
    public var ignore = IgnoreRule.never
    public var id: String { bundleID }
    public init() {}
    public init(bundleID: String, name: String, hide: HideRule = .never, ignore: IgnoreRule = .never) {
        self.bundleID = bundleID; self.name = name; self.hide = hide; self.ignore = ignore
    }
}

public struct General: Codable, Equatable, Sendable {
    public var launchAtLogin = false
    public var showMenuBarIcon = true
    /// Off by default: Flit goes online only if you ask it to.
    public var checkForUpdates = false
    public var thumbnails = true
    /// Seconds previews stay in memory after the switcher closes. Negative keeps them.
    public var keepPreviews = 20.0
    public var peek = false
    public init() {}
}

public struct Settings: Codable, Equatable, Sendable {
    public var general = General()
    public var appearance = Appearance()
    public var shortcuts = Profile.defaults
    public var controls = Controls()
    public var rules: [AppRule] = []
    public init() {}
}

// MARK: - Tolerant JSON

extension Settings {
    /// Reads hand-edited or older files: missing keys take defaults, invalid values are dropped one by one.
    public static func decode(_ data: Data) -> Settings? {
        guard let user = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var merged = json(Settings()) as? [String: Any] else { return nil }
        for (key, value) in user { merged[key] = overlay(merged[key], value) }
        if let list = user["shortcuts"] as? [[String: Any]] {
            merged["shortcuts"] = list.map { overlay(json(Profile()), $0) }
        }
        if let list = user["rules"] as? [[String: Any]] {
            merged["rules"] = list.map { overlay(json(AppRule()), $0) }
        }
        var object: Any = merged
        for _ in 0..<64 {
            guard let raw = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            do { return try JSONDecoder().decode(Settings.self, from: raw) } catch let error as DecodingError {
                guard let path = error.path, !path.isEmpty else { return nil }
                object = repair(object, path: path[...], fallback: fallback(for: path))
            } catch { return nil }
        }
        return nil
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data()
    }

    private static func json<T: Encodable>(_ value: T) -> Any {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(value))) ?? [String: Any]()
    }

    private static func overlay(_ base: Any?, _ top: Any) -> Any {
        guard var merged = base as? [String: Any], let top = top as? [String: Any] else { return top }
        for (key, value) in top { merged[key] = overlay(merged[key], value) }
        return merged
    }

    /// The default value at `path`, or nil when the key should just be removed.
    private static func fallback(for path: [CodingKey]) -> Any? {
        var node: Any = json(Settings())
        var rest = path[...]
        if path.count > 1, path[1].intValue != nil {
            guard path.count > 2 else { return nil }
            node = path[0].stringValue == "shortcuts" ? json(Profile()) : json(AppRule())
            rest = path[2...]
        }
        for key in rest {
            guard let next = (node as? [String: Any])?[key.stringValue] else { return nil }
            node = next
        }
        return node
    }

    private static func repair(_ node: Any, path: ArraySlice<CodingKey>, fallback: Any?) -> Any {
        guard let key = path.first else { return node }
        let rest = path.dropFirst()
        if let index = key.intValue, var list = node as? [Any], list.indices.contains(index) {
            if rest.isEmpty { list.remove(at: index) } else { list[index] = repair(list[index], path: rest, fallback: fallback) }
            return list
        }
        guard var dict = node as? [String: Any] else { return node }
        if rest.isEmpty { dict[key.stringValue] = fallback } else if let child = dict[key.stringValue] {
            dict[key.stringValue] = repair(child, path: rest, fallback: fallback)
        }
        return dict
    }
}

private extension DecodingError {
    var path: [CodingKey]? {
        switch self {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c): return c.codingPath
        case .keyNotFound(let key, let c): return c.codingPath + [key]
        @unknown default: return nil
        }
    }
}

// MARK: - Store

/// Settings live in one readable JSON file. Both processes watch it, so edits apply at once.
public final class SettingsStore {
    public static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Flit", isDirectory: true)
    public static let file = folder.appendingPathComponent("settings.json")

    public private(set) var current: Settings
    public var onChange: ((Settings) -> Void)?
    private var watcher: DispatchSourceFileSystemObject?

    public init() {
        current = (try? Data(contentsOf: Self.file)).flatMap(Settings.decode) ?? Settings()
        watch()
    }

    public func save(_ settings: Settings) {
        guard settings != current else { return }
        current = settings
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? settings.encoded().write(to: Self.file, options: .atomic)
    }

    private func watch() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        // Watch the folder: atomic saves replace the file, which would orphan a file watcher.
        let fd = open(Self.folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in self?.reload() }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private func reload() {
        guard let data = try? Data(contentsOf: Self.file), let next = Settings.decode(data), next != current else { return }
        current = next
        onChange?(next)
    }
}
