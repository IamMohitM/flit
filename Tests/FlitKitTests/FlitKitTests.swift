import XCTest
@testable import FlitKit

final class HotkeyEngineTests: XCTestCase {
    private let tab = 48, grave = 50
    private func engine() -> HotkeyEngine {
        var e = HotkeyEngine()
        e.bindings = [.init(id: "all", combo: KeyCombo(keyCode: 48, modifiers: .option), sticky: false),
                      .init(id: "app", combo: KeyCombo(keyCode: 50, modifiers: .option), sticky: false),
                      .init(id: "f13", combo: KeyCombo(keyCode: 105, modifiers: []), sticky: false)]
        return e
    }

    func testHoldStepRelease() {
        var e = engine()
        var r = e.handle(.keyDown(tab, .option)); XCTAssertTrue(r.swallow); XCTAssertEqual(r.output, .begin(id: "all", reverse: false))
        r = e.handle(.keyUp(tab)); XCTAssertTrue(r.swallow)
        r = e.handle(.keyDown(tab, [.option, .shift])); XCTAssertEqual(r.output, .step(reverse: true))
        r = e.handle(.flags(.option)); XCTAssertNil(r.output)
        r = e.handle(.flags([])); XCTAssertFalse(r.swallow); XCTAssertEqual(r.output, .commit)
        XCTAssertFalse(e.isActive)
    }
    func testOrdinaryTypingPassesThrough() {
        var e = engine()
        for mods in [KeyModifiers(), .shift, .command, .control] { XCTAssertFalse(e.handle(.keyDown(tab, mods)).swallow) }
        XCTAssertFalse(e.handle(.keyUp(tab)).swallow)
        XCTAssertNil(e.handle(.flags([])).output)
    }
    func testSwitchingListsAndKeys() {
        var e = engine()
        _ = e.handle(.keyDown(tab, .option))
        XCTAssertEqual(e.handle(.keyDown(grave, .option)).output, .begin(id: "app", reverse: false))
        XCTAssertEqual(e.handle(.keyDown(13, .option)).output, .key(13, .option))
    }
    func testReverseKeyOnlyWorksWhileOpen() {
        var e = HotkeyEngine()
        for p in Profile.defaults where p.enabled { e.bindings.append(.init(id: p.id, combo: p.key!, reverse: p.reverseKey, sticky: false)) }
        for (mods, id) in [(KeyModifiers.command, "apps"), (.option, "windows")] {
            XCTAssertFalse(e.handle(.keyDown(grave, mods)).swallow, "macOS keeps the key while Flit is closed")
            XCTAssertEqual(e.handle(.keyDown(tab, mods)).output, .begin(id: id, reverse: false))
            XCTAssertEqual(e.handle(.keyDown(grave, mods)).output, .step(reverse: true))
            XCTAssertEqual(e.handle(.keyDown(grave, mods.union(.shift))).output, .step(reverse: true))
            XCTAssertEqual(e.handle(.keyDown(tab, mods)).output, .step(reverse: false))
            XCTAssertEqual(e.handle(.flags([])).output, .commit)
        }
    }
    func testStickyAndNoModifierShortcutsWaitForReturn() {
        var e = engine()
        _ = e.handle(.keyDown(tab, .option)); e.makeSticky()
        XCTAssertNil(e.handle(.flags([])).output); XCTAssertTrue(e.isActive)
        e.end()
        _ = e.handle(.keyDown(105, []))
        XCTAssertNil(e.handle(.flags([])).output); XCTAssertTrue(e.isActive)
    }
    func testSuppressedAndRecording() {
        var e = engine()
        e.suppressed = true
        XCTAssertFalse(e.handle(.keyDown(tab, .option)).swallow)
        e.recording = true
        XCTAssertFalse(e.handle(.keyDown(0, [])).swallow, "plain letters are never recorded")
        XCTAssertEqual(e.handle(.keyDown(tab, .command)).output, .recorded(KeyCombo(keyCode: tab, modifiers: .command)))
        XCTAssertFalse(e.recording)
    }
}

final class LayoutTests: XCTestCase {
    func testEverythingFitsAndNothingOverlaps() {
        let bounds = CGSize(width: 1728, height: 1080)
        for style in LayoutStyle.allCases {
            for count in [1, 2, 5, 13, 40, 90] {
                let aspects = (0..<count).map { [1.6, 0.4, 2.4, 1.0, 5.0][$0 % 5] as CGFloat }
                let l = SwitcherLayout.compute(style: style, aspects: aspects, appearance: Appearance(), bounds: bounds, searching: count == 5)
                XCTAssertEqual(l.tiles.count, count)
                XCTAssertLessThanOrEqual(l.panel.width, bounds.width * 0.82 + 1)
                XCTAssertLessThanOrEqual(l.panel.height, bounds.height * 0.8 + 1)
                for (i, a) in l.tiles.enumerated() {
                    XCTAssertGreaterThanOrEqual(a.minX, 0)
                    XCTAssertLessThanOrEqual(a.maxX, l.panel.width - SwitcherLayout.edge * 2 + 1)
                    for b in l.tiles[(i + 1)...] { XCTAssertFalse(a.insetBy(dx: 0.5, dy: 0.5).intersects(b), "\(style) \(count)") }
                }
            }
        }
    }
    func testArrowsReachEveryTile() {
        let l = SwitcherLayout.compute(style: .thumbnails, aspects: Array(repeating: 1.6, count: 11), appearance: Appearance(), bounds: CGSize(width: 1440, height: 900), searching: false)
        XCTAssertEqual(l.neighbor(of: 10, .right, wrap: true), 0)
        XCTAssertEqual(l.neighbor(of: 10, .right, wrap: false), 10)
        let down = l.neighbor(of: 0, .down, wrap: false)
        XCTAssertGreaterThan(l.tiles[down].minY, l.tiles[0].minY)
    }
    func testEmpty() {
        for style in LayoutStyle.allCases {
            let l = SwitcherLayout.compute(style: style, aspects: [], appearance: Appearance(), bounds: CGSize(width: 1440, height: 900), searching: true)
            XCTAssertGreaterThan(l.panel.width, 300); XCTAssertGreaterThan(l.panel.height, 40)
        }
    }
}

final class SettingsTests: XCTestCase {
    func testRoundTrip() throws {
        var s = Settings()
        s.appearance.layout = .list; s.shortcuts[0].layout = .icons; s.shortcuts[1].key = nil
        s.rules = [AppRule(bundleID: "a.b", name: "A", hide: .always)]
        XCTAssertEqual(Settings.decode(s.encoded()), s)
    }
    func testHandEditedFileKeepsWhatIsValid() throws {
        let json = #"{"appearance":{"layout":"list","material":"marble","iconSize":"big","fontSize":15},"shortcuts":[{"id":"x","apps":"nope","key":{"keyCode":48,"modifiers":1}}],"rules":[{"bundleID":"a.b","hide":"always"}],"future":{"a":1}}"#
        let s = try XCTUnwrap(Settings.decode(Data(json.utf8)))
        XCTAssertEqual(s.appearance.layout, .list)
        XCTAssertEqual(s.appearance.material, .glass)
        XCTAssertEqual(s.appearance.iconSize, Appearance().iconSize)
        XCTAssertEqual(s.appearance.fontSize, 15)
        XCTAssertEqual(s.shortcuts.count, 1)
        XCTAssertEqual(s.shortcuts[0].apps, .all)
        XCTAssertEqual(s.shortcuts[0].key?.modifiers, .command)
        XCTAssertEqual(s.rules[0].hide, .always)
        XCTAssertNil(Settings.decode(Data("not json".utf8)))
    }
}

final class FuzzyTests: XCTestCase {
    func testMatching() {
        XCTAssertNil(Fuzzy.score("xyz", "Safari"))
        XCTAssertNotNil(Fuzzy.score("sfr", "Safari"))
        XCTAssertNotNil(Fuzzy.score("cafe", "Café menu"))
        XCTAssertGreaterThan(Fuzzy.score("ma", "Mail")!, Fuzzy.score("ma", "Diorama")!)
        XCTAssertGreaterThan(Fuzzy.score("sv", "Switcher View")!, Fuzzy.score("sv", "disservice")!)
    }
}

final class UpdaterTests: XCTestCase {
    func testVersionOrder() {
        XCTAssertTrue(Updater.isNewer("1.0.1", than: "1.0"))
        XCTAssertTrue(Updater.isNewer("1.0.10", than: "1.0.9"))
        XCTAssertFalse(Updater.isNewer("1.0.9", than: "1.0.9"))
        XCTAssertFalse(Updater.isNewer("1.0.9", than: "1.0.10"))
    }
    func testReadsRelease() throws {
        func answer(_ name: String, _ url: String) -> Data {
            Data(#"{"tag_name":"v1.0.7","assets":[{"name":"\#(name)","browser_download_url":"\#(url)"}]}"#.utf8)
        }
        XCTAssertEqual(try Updater.parse(answer("Flit.dmg", "https://example.com/Flit.dmg")),
                       Updater.Release(version: "1.0.7", download: URL(string: "https://example.com/Flit.dmg")!))
        XCTAssertThrowsError(try Updater.parse(answer("notes.txt", "https://example.com/notes.txt")))
        XCTAssertThrowsError(try Updater.parse(answer("Flit.dmg", "http://example.com/Flit.dmg")))
        XCTAssertThrowsError(try Updater.parse(Data("{}".utf8)))
    }
    func testRejectsAppsFromOtherDevelopers() {
        XCTAssertThrowsError(try Updater.verify(URL(fileURLWithPath: "/System/Applications/Calculator.app"), version: "1.0"))
    }
}
