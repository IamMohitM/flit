import AppKit
import Carbon.HIToolbox

public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = KeyModifiers(rawValue: 1)
    public static let option = KeyModifiers(rawValue: 2)
    public static let control = KeyModifiers(rawValue: 4)
    public static let shift = KeyModifiers(rawValue: 8)

    public init(_ flags: CGEventFlags) {
        var m: KeyModifiers = []
        if flags.contains(.maskCommand) { m.insert(.command) }
        if flags.contains(.maskAlternate) { m.insert(.option) }
        if flags.contains(.maskControl) { m.insert(.control) }
        if flags.contains(.maskShift) { m.insert(.shift) }
        self = m
    }

    public init(_ flags: NSEvent.ModifierFlags) {
        self.init(CGEventFlags(rawValue: UInt64(flags.rawValue)))
    }

    public var carbon: UInt32 {
        var m = 0
        if contains(.command) { m |= cmdKey }
        if contains(.option) { m |= optionKey }
        if contains(.control) { m |= controlKey }
        if contains(.shift) { m |= shiftKey }
        return UInt32(m)
    }

    public var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
            + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

public struct KeyCombo: Codable, Hashable, Sendable {
    public var keyCode: Int
    public var modifiers: KeyModifiers
    public init(keyCode: Int, modifiers: KeyModifiers) { self.keyCode = keyCode; self.modifiers = modifiers }

    public var isFunctionKey: Bool { Self.functionKeys[keyCode] != nil }
    /// A shortcut must not swallow ordinary typing.
    public var isUsable: Bool { isFunctionKey || !modifiers.subtracting(.shift).isEmpty }

    /// Main thread only: reads the current keyboard layout.
    public var display: String { modifiers.symbols + (modifiers.isEmpty ? "" : " ") + Self.keyName(keyCode) }

    public static func keyName(_ code: Int) -> String {
        if let name = functionKeys[code] ?? named[code] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes { raw in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &length, &chars)
        }
        return length > 0 ? String(utf16CodeUnits: chars, count: length).uppercased() : "Key \(code)"
    }

    private static let named = [48: "Tab", 49: "Space", 36: "Return", 51: "Delete", 53: "Esc",
                                123: "←", 124: "→", 125: "↓", 126: "↑", 76: "Enter", 117: "⌦",
                                115: "Home", 119: "End", 116: "Page Up", 121: "Page Down"]
    private static let functionKeys = [122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
                                       100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13",
                                       107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19"]
}
