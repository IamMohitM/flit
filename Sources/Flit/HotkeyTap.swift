import AppKit
import Carbon.HIToolbox
import FlitKit

/// Listens for shortcuts on its own thread, so typing is never delayed by the interface.
/// Nothing is changed system-wide: if Flit stops, every shortcut goes straight back to macOS.
final class HotkeyTap {
    /// Delivered on the main thread, in order.
    var onOutput: ((HotkeyEngine.Output, CGEvent?) -> Void)?

    private var engine = HotkeyEngine()
    private let lock = NSLock()
    private var port: CFMachPort?
    private var carbonKeys: [EventHotKeyRef] = []
    private var carbonCombos: [UInt32: KeyCombo] = [:]
    private var carbonHandler: EventHandlerRef?
    private var poll: Timer?
    private var lastSwallow = 0.0

    func with<T>(_ body: (inout HotkeyEngine) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(&engine)
    }

    func start() -> Bool {
        guard port == nil else { return true }
        let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<HotkeyTap>.fromOpaque(context).takeUnretainedValue()
            return tap.handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        self.port = port
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.name = "flit.keys"
        thread.qualityOfService = .userInteractive
        thread.stackSize = 256 << 10
        thread.start()
        return true
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode)), mods = KeyModifiers(event.flags)
        let input: HotkeyEngine.Input
        switch type {
        case .keyDown: input = .keyDown(code, mods)
        case .keyUp: input = .keyUp(code)
        case .flagsChanged: input = .flags(mods)
        default:
            // macOS switches a tap off if it ever stalls. Turn it back on.
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return false
        }
        return feed(input, event: event)
    }

    @discardableResult
    private func feed(_ input: HotkeyEngine.Input, event: CGEvent?) -> Bool {
        let (swallow, output) = with { engine in
            let result = engine.handle(input)
            if result.swallow, event != nil, case .keyDown = input { lastSwallow = ProcessInfo.processInfo.systemUptime }
            return result
        }
        if let output {
            let copy = event?.copy()
            DispatchQueue.main.async { [weak self] in self?.onOutput?(output, copy) }
        }
        return swallow
    }

    // MARK: Password fields

    /// While a password field has focus macOS hides key events from taps. Registered hot keys still arrive,
    /// so they cover that case; the release of the modifier is polled.
    func registerFallback(_ combos: [KeyCombo]) {
        carbonKeys.forEach { UnregisterEventHotKey($0) }
        carbonKeys = []; carbonCombos = [:]
        if carbonHandler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return noErr }
                var id = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &id)
                Unmanaged<HotkeyTap>.fromOpaque(context).takeUnretainedValue().fallback(id.id)
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &carbonHandler)
        }
        var next: UInt32 = 1
        for combo in combos {
            for extra in [KeyModifiers(), .shift] where extra.isEmpty || !combo.modifiers.contains(.shift) {
                let full = KeyCombo(keyCode: combo.keyCode, modifiers: combo.modifiers.union(extra))
                var ref: EventHotKeyRef?
                let id = EventHotKeyID(signature: 0x464C_4954, id: next)
                if RegisterEventHotKey(UInt32(full.keyCode), full.modifiers.carbon, id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                    carbonKeys.append(ref); carbonCombos[next] = full
                }
                next += 1
            }
        }
    }

    private func fallback(_ id: UInt32) {
        // If the tap already handled this press, ignore the second copy.
        guard let combo = carbonCombos[id], with({ _ in ProcessInfo.processInfo.systemUptime - lastSwallow > 0.05 }) else { return }
        feed(.keyDown(combo.keyCode, combo.modifiers), event: nil)
        _ = with { $0.handle(.keyUp(combo.keyCode)) }
        guard poll == nil else { return }
        poll = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { return }
            feed(.flags(KeyModifiers(CGEventSource.flagsState(.combinedSessionState))), event: nil)
            if !with({ $0.isActive }) { timer.invalidate(); poll = nil }
        }
    }
}
