import AppKit
import ApplicationServices

/// macOS has no public API for Spaces, capturing minimized windows or raising one exact window.
/// Every symbol is looked up at run time, so a missing one disables a feature instead of crashing.
enum SkyLight {
    private static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static func load<T>(_ name: String, _ type: T.Type) -> T? {
        guard let symbol = dlsym(handle, name) ?? dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }

    private static let connection: UInt32 = load("CGSMainConnectionID", (@convention(c) () -> UInt32).self)?() ?? 0
    private static let captureList = load("CGSHWCaptureWindowList",
        (@convention(c) (UInt32, UnsafePointer<UInt32>, UInt32, UInt32) -> Unmanaged<CFArray>?).self)
    private static let spacesForWindows = load("CGSCopySpacesForWindows",
        (@convention(c) (UInt32, Int32, CFArray) -> Unmanaged<CFArray>?).self)
    private static let displaySpaces = load("CGSCopyManagedDisplaySpaces",
        (@convention(c) (UInt32) -> Unmanaged<CFArray>?).self)
    private static let setFront = load("_SLPSSetFrontProcessWithOptions",
        (@convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, UInt32) -> Int32).self)
    private static let postEvent = load("SLPSPostEventRecordTo",
        (@convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> Int32).self)
    private static let processForPID = load("GetProcessForPID",
        (@convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> Int32).self)
    private static let windowOf = load("_AXUIElementGetWindow",
        (@convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32).self)
    private static let remoteElement = load("_AXUIElementCreateWithRemoteToken",
        (@convention(c) (CFData) -> Unmanaged<AXUIElement>?).self)

    static func windowID(_ element: AXUIElement) -> UInt32? {
        var id: UInt32 = 0
        guard let windowOf, windowOf(element, &id) == 0, id != 0 else { return nil }
        return id
    }

    static func element(pid: pid_t, index: UInt64) -> AXUIElement? {
        guard let remoteElement else { return nil }
        var token = Data(count: 20)
        withUnsafeBytes(of: pid) { token.replaceSubrange(0..<4, with: $0) }
        withUnsafeBytes(of: Int32(0x636f_636f)) { token.replaceSubrange(8..<12, with: $0) }
        withUnsafeBytes(of: index) { token.replaceSubrange(12..<20, with: $0) }
        return remoteElement(token as CFData)?.takeRetainedValue()
    }

    /// Works for minimized windows and other Spaces. Uses 1x resolution to keep the temporary bitmap small.
    static func capture(_ id: UInt32) -> CGImage? {
        var id = id
        let ignoreClip: UInt32 = 1 << 11, nominal: UInt32 = 1 << 9
        let list = captureList?(connection, &id, 1, ignoreClip | nominal)?.takeRetainedValue() as? [CGImage]
        return list?.first
    }

    static func spaces(of id: UInt32) -> [UInt64]? {
        guard let spacesForWindows else { return nil }
        let list = spacesForWindows(connection, 7, [NSNumber(value: id)] as CFArray)?.takeRetainedValue()
        return (list as? [NSNumber])?.map(\.uint64Value) ?? []
    }

    struct Space { var number: Int?; var visible: Bool; var fullscreen: Bool }

    static func spaceMap() -> [UInt64: Space] {
        var map: [UInt64: Space] = [:], number = 0
        for display in displaySpaces?(connection)?.takeRetainedValue() as? [[String: Any]] ?? [] {
            let current = ((display["Current Space"] as? [String: Any])?["id64"] as? NSNumber)?.uint64Value
            for space in display["Spaces"] as? [[String: Any]] ?? [] {
                guard let id = (space["id64"] as? NSNumber)?.uint64Value else { continue }
                let fullscreen = (space["type"] as? NSNumber)?.intValue == 4
                if !fullscreen { number += 1 }
                map[id] = Space(number: fullscreen ? nil : number, visible: id == current, fullscreen: fullscreen)
            }
        }
        return map
    }

    /// Brings one window forward. The app's other windows stay where they are unless `allWindows` is set.
    static func focus(pid: pid_t, window: UInt32, allWindows: Bool) -> Bool {
        var psn = ProcessSerialNumber()
        guard let setFront, let postEvent, let processForPID, processForPID(pid, &psn) == 0 else { return false }
        if allWindows { _ = setFront(&psn, 0, 0x100) }
        guard setFront(&psn, window, 0x200) == 0 else { return false }
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        bytes[0x3a] = 0x10
        withUnsafeBytes(of: window) { for (i, b) in $0.enumerated() { bytes[0x3c + i] = b } }
        for i in 0x20..<0x30 { bytes[i] = 0xff }
        bytes[0x08] = 0x01
        _ = postEvent(&psn, &bytes)
        bytes[0x08] = 0x02
        _ = postEvent(&psn, &bytes)
        return true
    }
}

extension AXUIElement {
    func value(_ name: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, name as CFString, &out) == .success ? out : nil
    }
    func string(_ name: String) -> String? { value(name) as? String }
    func bool(_ name: String) -> Bool { (value(name) as? Bool) ?? false }
    func elements(_ name: String) -> [AXUIElement] { (value(name) as? [AXUIElement]) ?? [] }
    func element(_ name: String) -> AXUIElement? {
        guard let v = value(name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    func set(_ name: String, _ value: Bool) { AXUIElementSetAttributeValue(self, name as CFString, value as CFBoolean) }
    func press(_ button: String) { if let b = element(button) { AXUIElementPerformAction(b, kAXPressAction as CFString) } }
}
