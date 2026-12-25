import Foundation

/// Decides what each key event means. Pure state, no system calls, so it can be tested directly.
/// The owner is responsible for locking.
public struct HotkeyEngine {
    public struct Binding: Equatable {
        public let id: String
        public let combo: KeyCombo
        public let reverse: KeyCombo?
        public let sticky: Bool
        public init(id: String, combo: KeyCombo, reverse: KeyCombo? = nil, sticky: Bool) {
            self.id = id; self.combo = combo; self.reverse = reverse; self.sticky = sticky
        }
    }
    public enum Input { case keyDown(Int, KeyModifiers), keyUp(Int), flags(KeyModifiers) }
    public enum Output: Equatable {
        case begin(id: String, reverse: Bool)
        case step(reverse: Bool)
        case key(Int, KeyModifiers)
        case commit
        case recorded(KeyCombo)
    }
    private struct Session { var binding: Binding; var sticky: Bool }

    public var bindings: [Binding] = []
    /// True while the front app has a rule to keep its own shortcuts, or Flit is paused.
    public var suppressed = false
    public var recording = false
    private var session: Session?
    private var swallowed: Set<Int> = []

    public init() {}
    public var isActive: Bool { session != nil }

    public mutating func end() { session = nil }
    /// Keeps the switcher open after the modifiers are released.
    public mutating func makeSticky() { session?.sticky = true }

    public mutating func handle(_ input: Input) -> (swallow: Bool, output: Output?) {
        switch input {
        case .keyUp(let code):
            return (swallowed.remove(code) != nil, nil)

        case .flags(let mods):
            guard let s = session, !s.sticky, !mods.isSuperset(of: s.binding.combo.modifiers) else { return (false, nil) }
            session = nil
            return (false, .commit)

        case .keyDown(let code, let mods):
            if recording {
                let combo = KeyCombo(keyCode: code, modifiers: mods)
                guard combo.isUsable else { return (false, nil) }
                recording = false
                swallowed.insert(code)
                return (true, .recorded(combo))
            }
            if let s = session {
                swallowed.insert(code)
                if code == s.binding.combo.keyCode, s.sticky || mods.isSuperset(of: s.binding.combo.modifiers) {
                    let reverse = mods.contains(.shift) && !s.binding.combo.modifiers.contains(.shift)
                    return (true, .step(reverse: reverse))
                }
                if let back = s.binding.reverse, code == back.keyCode, mods.isSuperset(of: back.modifiers) {
                    return (true, .step(reverse: true))
                }
                if let other = match(code, mods), other.binding.id != s.binding.id {
                    session = Session(binding: other.binding, sticky: other.binding.sticky)
                    return (true, .begin(id: other.binding.id, reverse: other.reverse))
                }
                return (true, .key(code, mods))
            }
            guard !suppressed, let hit = match(code, mods) else { return (false, nil) }
            swallowed.insert(code)
            session = Session(binding: hit.binding, sticky: hit.binding.sticky || hit.binding.combo.modifiers.isEmpty)
            return (true, .begin(id: hit.binding.id, reverse: hit.reverse))
        }
    }

    private func match(_ code: Int, _ mods: KeyModifiers) -> (binding: Binding, reverse: Bool)? {
        if let exact = bindings.first(where: { $0.combo.keyCode == code && $0.combo.modifiers == mods }) { return (exact, false) }
        guard mods.contains(.shift) else { return nil }
        let base = mods.subtracting(.shift)
        return bindings.first { $0.combo.keyCode == code && $0.combo.modifiers == base }.map { ($0, true) }
    }
}
