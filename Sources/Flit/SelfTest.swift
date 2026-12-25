#if FLIT_SELFTEST
import AppKit
import ApplicationServices
import FlitKit

/// Compiled only with -DFLIT_SELFTEST. Presses the real shortcuts and checks which window ends up in front.
enum SelfTest {
    static func say(_ s: String) { FileHandle.standardError.write(Data(("TEST " + s + "\n").utf8)) }

    static func press(_ code: Int, _ flags: CGEventFlags, down: Bool) {
        let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: CGKeyCode(code), keyDown: down)!
        e.flags = flags
        e.post(tap: .cghidEventTap)
        usleep(12_000)
    }
    static func tap(_ code: Int, _ flags: CGEventFlags) { press(code, flags, down: true); press(code, flags, down: false) }
    static func modifier(_ code: Int, _ flags: CGEventFlags, down: Bool) { press(code, down ? flags : [], down: down) }

    static func front() -> (app: String, pid: pid_t, window: UInt32) {
        let app = DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication }
        let pid = app?.processIdentifier ?? 0
        let w = AXUIElementCreateApplication(pid).element(kAXFocusedWindowAttribute).flatMap(SkyLight.windowID) ?? 0
        return (app?.localizedName ?? "?", pid, w)
    }

    /// `Flit --panel-test`: opens the switcher with a panel that will not appear and checks that it recovers.
    /// Presses no keys and changes no focus, so it can run beside an installed Flit.
    static func panelTest() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let tracker = WindowTracker(), controller = SwitcherController(settings: Settings(), tracker: tracker, tap: HotkeyTap())
        tracker.start()
        func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        var failed = false
        func open(_ name: String, replaced: Bool) {
            let before = controller.testPanel.number
            controller.handle(.begin(id: "apps", reverse: false), event: nil)
            spin(0.5)
            let now = controller.testPanel
            let ok = now.onScreen && now.alpha == 1 && now.hasContent && (now.number != before) == replaced
            if !ok { failed = true }
            say("\(ok ? "PASS" : "FAIL") \(name): panel \(before) -> \(now.number), on screen \(now.onScreen), alpha \(now.alpha), content \(now.hasContent)")
            controller.cancel()
            spin(0.3)
            if controller.testPanel.onScreen { failed = true; say("FAIL \(name): panel still on screen after closing") }
        }
        spin(1)
        open("healthy panel is kept", replaced: false)
        controller.testLosePanel()
        open("lost panel is replaced", replaced: true)
        open("replacement keeps working", replaced: false)
        exit(failed ? 1 : 0)
    }

    static func run(tracker: WindowTracker, controller: SwitcherController) {
        let thread = Thread {
            sleep(4)
            // Wait for a pause in real typing and clicking, so nobody is interrupted mid-word.
            let any = CGEventType(rawValue: ~0)!
            var waited = 0
            while CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any) < 3, waited < 45 { sleep(1); waited += 1 }
            if waited >= 45 { say("SKIPPED: Mac in use"); return }
            let cmd = 55, opt = 58, tab = 48, grave = 50, esc = 53
            func check(_ name: String, _ ok: Bool, _ detail: String) { say("\(ok ? "PASS" : "FAIL") \(name): \(detail)") }
            func listed() -> [(id: UInt32, app: String)] { DispatchQueue.main.sync { controller.testState.list } }
            func selected() -> Int { DispatchQueue.main.sync { controller.testState.selection } }
            let start = front()
            say("start \(start.app) window \(start.window), tracking \(DispatchQueue.main.sync { tracker.windows.count })")

            // How well are windows on other desktops found?
            DispatchQueue.main.sync {
                let map = SkyLight.spaceMap()
                say("spaces: \(map.values.filter(\.visible).count) visible of \(map.count)")
                for (pid, app) in tracker.apps {
                    let cg = WindowTracker.windowList(onScreen: false).filter { $0.pid == pid && $0.layer == 0 && $0.frame.width >= 100 && $0.frame.height >= 60 }
                    let real = cg.filter { SkyLight.spaces(of: $0.id)?.isEmpty == false }
                    let missing = real.filter { tracker.windows[$0.id] == nil }
                    guard !real.isEmpty, !missing.isEmpty else { continue }
                    let seen = missing.map { m in "\(m.id) \(Int(m.frame.width))x\(Int(m.frame.height)) \(SkyLight.spaces(of: m.id)!.contains { map[$0]?.visible == true } ? "here" : "elsewhere")" }
                    say("missing \(app.name): \(seen.joined(separator: "; "))")
                }
            }

            if ProcessInfo.processInfo.environment["FLIT_SCAN_ONLY"] != nil { say("DONE"); return }

            // Quick tap: previous app, then back.
            modifier(cmd, .maskCommand, down: true); tap(tab, .maskCommand); modifier(cmd, .maskCommand, down: false)
            usleep(700_000)
            let second = front()
            check("cmd-tab quick tap changes app", second.pid != start.pid, "\(start.app) -> \(second.app)")
            modifier(cmd, .maskCommand, down: true); tap(tab, .maskCommand); modifier(cmd, .maskCommand, down: false)
            usleep(700_000)
            let third = front()
            check("cmd-tab again returns", third.pid == start.pid && third.window == start.window, "\(second.app) -> \(third.app) window \(third.window)")

            // Hold: forwards, backwards, cancel.
            modifier(cmd, .maskCommand, down: true); tap(tab, .maskCommand); usleep(400_000)
            let list = listed(), a = selected()
            check("one entry per app", Set(list.map(\.app)).count == list.count, "\(list.count) entries: \(list.map(\.app).joined(separator: ", "))")
            tap(tab, .maskCommand); usleep(80_000); let b = selected()
            tap(grave, .maskCommand); usleep(80_000); let c = selected()
            check("cmd-` goes backwards", b == a + 1 && c == a, "\(a) -> \(b) -> \(c)")
            tap(esc, .maskCommand); usleep(150_000)
            check("escape closes", !DispatchQueue.main.sync { controller.isActive }, "")
            modifier(cmd, .maskCommand, down: false); usleep(500_000)
            check("escape keeps focus", front().window == start.window, front().app)

            // Windows of one app, on another Space: the throwaway test app.
            let groups = DispatchQueue.main.sync { Dictionary(grouping: tracker.windows.values.filter { !$0.minimized && $0.app.name == "FlitTestWindows" }, by: \.app.pid) }
            if let best = groups.values.max(by: { $0.count < $1.count }), best.count > 1 {
                let w = best[0]
                say("first window had element: \(DispatchQueue.main.sync { w.element != nil })")
                _ = SkyLight.focus(pid: w.app.pid, window: w.id, allWindows: false)
                usleep(1_800_000)
                let before = front()
                modifier(opt, .maskAlternate, down: true); tap(tab, .maskAlternate); usleep(500_000)
                let mine = listed(), s1 = selected()
                check("opt-tab lists only current app", Set(mine.map(\.app)).count == 1, "\(mine.count) windows of \(mine.first?.app ?? "?")")
                tap(grave, .maskAlternate); usleep(80_000); let s2 = selected()
                check("opt-` goes backwards", s2 == (s1 - 1 + mine.count) % mine.count, "\(s1) -> \(s2)")
                tap(tab, .maskAlternate); usleep(80_000)
                let target = mine[selected()].id
                modifier(opt, .maskAlternate, down: false); usleep(900_000)
                let after = front()
                check("opt-tab focuses the chosen window", after.window == target && after.pid == before.pid, "\(before.window) -> \(after.window), wanted \(target)")

                for n in 0..<4 {
                    let was = front().window
                    modifier(opt, .maskAlternate, down: true); tap(tab, .maskAlternate); usleep(n % 2 == 0 ? 20_000 : 300_000)
                    let want = listed()[selected()].id
                    let order = listed().map { "\($0.id)" }.joined(separator: ",")
                    modifier(opt, .maskAlternate, down: false)
                    usleep(150_000); let early = front().window; usleep(600_000); let late = front().window
                    check("opt-tab repeat \(n)", late == want && want != was, "was \(was), list \(order), wanted \(want), after 150 ms \(early), after 750 ms \(late)")
                }
                // Only ever closes or minimizes windows of the throwaway test app.
                if before.app == "FlitTestWindows" {
                    modifier(opt, .maskAlternate, down: true); tap(tab, .maskAlternate); usleep(300_000)
                    tap(44, .maskAlternate); usleep(80_000)
                    for code in [2, 14, 37] { tap(code, .maskAlternate) }  // d e l
                    usleep(200_000)
                    let found = listed()
                    modifier(opt, .maskAlternate, down: false); usleep(200_000)
                    check("search keeps panel open", DispatchQueue.main.sync { controller.isActive }, "\(found.count) match")
                    let wanted = found.first?.id ?? 0
                    let title = DispatchQueue.main.sync { tracker.windows[wanted]?.title ?? "" }
                    check("search finds Delta", found.count == 1 && title.hasSuffix("Delta"), title)
                    tap(36, []); usleep(800_000)
                    check("return focuses search result", front().window == wanted, "")

                    modifier(opt, .maskAlternate, down: true); tap(tab, .maskAlternate); usleep(300_000)
                    let all = listed()
                    let small = DispatchQueue.main.sync { all.firstIndex { tracker.windows[$0.id]?.minimized == true } }
                    check("minimized window is listed last", small == all.count - 1, "position \(small.map(String.init) ?? "missing") of \(all.count)")
                    if let small {
                        for _ in 0..<(small - selected() + all.count) % all.count { tap(tab, .maskAlternate) }
                        usleep(100_000)
                        modifier(opt, .maskAlternate, down: false); usleep(1_400_000)
                        check("minimized window comes back", front().window == all[small].id, "")
                    } else { tap(esc, .maskAlternate); modifier(opt, .maskAlternate, down: false) }

                    modifier(opt, .maskAlternate, down: true); tap(tab, .maskAlternate); usleep(300_000)
                    let had = listed().count
                    tap(13, .maskAlternate); usleep(900_000)
                    check("W closes and list updates", listed().count == had - 1 && DispatchQueue.main.sync { controller.isActive }, "\(had) -> \(listed().count)")
                    tap(esc, .maskAlternate); modifier(opt, .maskAlternate, down: false); usleep(300_000)
                }
            } else { say("SKIP opt-tab: test windows not found") }

            // Rapid presses.
            say("rapid start")
            for _ in 0..<6 { modifier(cmd, .maskCommand, down: true); tap(tab, .maskCommand); modifier(cmd, .maskCommand, down: false); usleep(120_000) }
            usleep(500_000)
            check("rapid tapping leaves nothing stuck", !DispatchQueue.main.sync { controller.isActive }, front().app)

            // Put things back.
            if let w = DispatchQueue.main.sync(execute: { tracker.windows[start.window] }) {
                _ = SkyLight.focus(pid: start.pid, window: start.window, allWindows: false)
                if let e = w.element { AXUIElementPerformAction(e, kAXRaiseAction as CFString) }
            }
            say("DONE")
        }
        thread.start()
    }
}

extension SwitcherController {
    var testState: (list: [(id: UInt32, app: String)], selection: Int) { testSnapshot() }
}
#endif
