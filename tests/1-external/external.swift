import Cocoa
import JavaScriptCore

// Requirement 1: the external display is never affected. Matte runs only on the built-in display and only
// while no external one is connected (unless the user turns on "all"), and since a browser blacks out protected video when any capture runs anywhere,
// a DRM movie on the external display stops every capture of ours.
func runExternal() {
    let lid = Attached(id: 900_001, builtin: true), ext = Attached(id: 900_002, builtin: false), ext2 = Attached(id: 900_003, builtin: false)
    let plans: [(String, [Attached], String, [CGDirectDisplayID])] = [
        ("built-in display only: works on it", [lid], "builtin", [lid.id]),
        ("lid open + external: asleep", [lid, ext], "builtin", []),
        ("external listed first + lid open: asleep", [ext, lid], "builtin", []),
        ("lid closed + external: asleep", [ext], "builtin", []),
        ("two externals, lid open: asleep", [lid, ext, ext2], "builtin", []),
        ("two externals, lid closed: asleep", [ext, ext2], "builtin", []),
        ("no display at all (lid closed, nothing connected): asleep", [], "builtin", []),
        ("\"all\" (user's switch): every display", [lid, ext], "all", [lid.id, ext.id]),
    ]
    for (what, attached, mode, want) in plans { check(Display.targets(attached, displays: mode) == want, what) }
    runSwitching(lid: lid, ext: ext)
    runReplays()
    runEvidence(lid: lid, ext: ext)
    runPlugin()

    let chrome = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper --type=utility --utility-sub-type=media.mojom.CdmServiceBroker"
    let edge = "/Applications/Microsoft Edge.app/Contents/Frameworks/Microsoft Edge Framework.framework/Helpers/Microsoft Edge Helper.app/Contents/MacOS/Microsoft Edge Helper --type=utility --utility-sub-type=media.mojom.CdmServiceBroker"
    let spotify = "/Applications/Spotify.app/Contents/Frameworks/Spotify Helper.app/Contents/MacOS/Spotify Helper --type=utility --utility-sub-type=media.mojom.CdmServiceBroker"
    let renderer = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer) --type=renderer"
    check(ProtectedPlayback.isBrowserCDM(chrome), "Chrome's CDM counts as protected playback (on any display)")
    check(ProtectedPlayback.isBrowserCDM(edge), "Edge's CDM counts as protected playback")
    check(!ProtectedPlayback.isBrowserCDM(spotify), "Spotify's CDM (audio) does not count")
    check(!ProtectedPlayback.isBrowserCDM(renderer), "a browser renderer without a CDM does not count")

    check(ProtectedPlayback.protects([4242]), "a browser CDM alive (playing, paused or buffering): protected")
    check(!ProtectedPlayback.protects([]), "no browser CDM: not protected")

    var any = false
    for settled in [false, true] { for win in [false, true] { for legacy in [false, true] { for t in [0.0, 5.0] {
        any = any || Session.captureAllowed(shown: true, protected: true, exiting: false, settledSpace: settled,
                                            windowSettled: win, legacyFullScreen: legacy, sinceShown: t)
    } } } }
    check(!any, "protected playback anywhere: no capture in any state")
}

// Runs `body` with the Controller's files in a scratch folder.
private func isolated(_ body: (URL) -> Void) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("matte-tests-\(getpid())")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let (state, data) = (Config.stateFile, Config.iinaData)
    Config.stateFile = dir.appendingPathComponent("state.json"); Config.iinaData = dir
    defer { Config.stateFile = state; Config.iinaData = data }
    body(dir)
}

// Display events recorded by macOS (WindowServer, powerd), fed one by one to the real Controller. After each
// change it must be awake exactly when the built-in display is on and no real external one is. Display ids get
// an offset so that they match no real screen; display 1 is the built-in one.
func replay(_ title: String, _ lines: [String], verbose: Bool = false) {
    isolated { _ in
        var now: [Attached] = [], closed: Bool?, identity: (UInt32, UInt32) = (0, 0), last: UInt32 = 0
        var bad = 0, woke = 0, slept = 0, seen: [String] = []
        let c = Controller()
        c.cfg = Config(); c.attached = { now }; c.lidClosed = { closed }; c.fill = { nil }; c.note = { _ in }
        func hex(_ s: Substring) -> UInt32 { UInt32(s.dropFirst(2), radix: 16)! }
        func step(_ what: String) {
            let was = c.awake
            c.rebuild()
            let ext = now.contains { !$0.builtin && !($0.vendor == 0x756e6b6e && $0.model == 0x76697274) }
            let want = !ext && now.contains(where: \.builtin)
            if c.awake != want { bad += 1 }
            if c.awake, !was { woke += 1 }
            if !c.awake, was { slept += 1 }
            seen.append("         \(what) -> \(c.awake ? "ENABLED" : "asleep")\(c.awake == want ? "" : " (WRONG)")  \(now) lid=\(closed.map { $0 ? "closed" : "open" } ?? "?")")
        }
        for l in lines {
            let stamp = l.prefix { $0 != "[" && $0 != "S" && $0 != "W" && $0 != "p" }.trimmingCharacters(in: .whitespaces)
            if let m = l.firstMatch(of: #/v: (0x[0-9a-f]+) m: (0x[0-9a-f]+)/#) { identity = (hex(m.1), hex(m.2)) }
            else if let m = l.firstMatch(of: #/clamshell state closed: ([01])/#) { closed = m.1 == "1"; step("\(stamp) lid \(closed! ? "closed" : "opened")") }
            else if let m = l.firstMatch(of: #/display (0x[0-9a-f]+) removed/#) { now.removeAll { $0.id == 900_000 + hex(m.1) }; step("\(stamp) \(m.1) removed") }
            else if let m = l.firstMatch(of: #/ display (0x[0-9a-f]+)$/#) { last = hex(m.1) }
            else if l.hasSuffix(" added"), !now.contains(where: { $0.id == 900_000 + last }) {
                now.append(last == 1 ? Attached(id: 900_001, builtin: true, vendor: 0x610, model: 0)
                                     : Attached(id: 900_000 + last, builtin: false, vendor: identity.0, model: identity.1))
                step("\(stamp) 0x\(String(last, radix: 16)) added")
            }
        }
        check(bad == 0 && !seen.isEmpty, "\(title): \(seen.count) changes, enabled \(woke)x, asleep again \(slept)x")
        if verbose || bad > 0 { seen.forEach { print($0) } }
        c.timers.forEach { $0.invalidate() }
    }
}

private func runReplays() {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("display-events.txt")
    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    let cases = text.components(separatedBy: "\n== ").dropFirst()
    check(cases.count == 6, "recorded display events: 6 sequences")
    for c in cases {
        let lines = c.components(separatedBy: "\n")
        replay(lines[0], Array(lines.dropFirst()))
    }
}

// The log lines that prove a stretch on the built-in display.
private func runEvidence(lid: Attached, ext: Attached) {
    let d = CGRect(x: 0, y: 0, width: 1470, height: 956)
    func judge(on: Bool = true, alpha: Double = 1, at: CGRect? = nil, band: CGFloat = 33, yielded: Bool = false, color: String = "#3A3733", waited: Double = 1) -> Fill? {
        Fill.judge(onScreen: on, alpha: alpha, frame: at ?? d, display: d, band: band, yielded: yielded, bars: 0, color: color, waited: waited)
    }
    check(judge()?.ok == true, "fill check: window up, on its display, colored: ok")
    check(judge(on: false) == nil && judge(on: false, waited: 3)?.ok == false, "fill check: window not up: waits, then failed at 3 s")
    let wrong = [judge(alpha: 0, waited: 3), judge(at: d.offsetBy(dx: 1470, dy: 0), waited: 3), judge(band: 0, waited: 3), judge(yielded: true, waited: 3), judge(color: "#000000", waited: 3)]
    check(wrong.allSatisfy { $0?.ok == false }, "fill check: transparent, on another display, nothing to fill, yielded or black: failed")

    isolated { _ in
        var now = [ext], result: Fill?, log: [String] = []
        let c = Controller()
        c.cfg = Config(); c.attached = { now }; c.lidClosed = { now.contains(lid) ? false : true }; c.fill = { result }; c.note = { log.append($0) }
        func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        c.rebuild()
        check(log.isEmpty, "started asleep: no evidence lines")
        now = [lid]; c.rebuild(); c.rebuild(); spin(0.5)
        check(log.count == 1 && log[0].hasPrefix("ENABLED at 20") && log[0].contains("displays=[built-in id=900001") && log[0].contains("lid=open") && log[0].contains("firstFill=pending"),
              "enabled: one line with the time, the displays and the lid")
        result = Fill(ok: false, detail: "window not on screen"); spin(0.7)
        check(log.count == 2 && log[1].hasPrefix("FIRST FILL FAILED at 20"), "a failed first fill is logged once")
        result = Fill(ok: true, detail: "color=#3A3733 band=33.0pt bars=0"); spin(0.7)
        check(log.count == 3 && log[2].hasPrefix("FIRST FILL ok at 20") && ["enabledAt=20", "displays=[built-in", "lid=open", "color=#3A3733"].allSatisfy(log[2].contains),
              "the first fill that works is logged once, on one line with everything")
        now = [ext]; c.rebuild()
        check(log.count == 4 && log[3].hasPrefix("ASLEEP at 20") && log[3].contains("external"), "external plugged in: logged as asleep")
        result = nil; now = [lid]; c.rebuild(); now = [ext]; c.rebuild()
        check(log.count == 7 && log[5].hasPrefix("FIRST FILL none"), "a stretch without full screen says so")
        print("       sample lines (simulated displays):"); log.prefix(4).forEach { print("       matte-fill: \($0)") }
        c.timers.forEach { $0.invalidate() }
    }
}

// The real Controller through a day of plugging and lid moves, on simulated displays (their ids match no
// real screen, so no window is ever created) and with its files in a scratch folder.
private func runSwitching(lid: Attached, ext: Attached) {
    isolated { dir in
        var now = [ext]
        let c = Controller()
        c.cfg = Config()
        c.attached = { now }
        func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func shot() -> URL {
            let u = dir.appendingPathComponent("shot-x-0.jpg")
            let rep = NSBitmapImageRep(cgImage: still(192, 108) { _, y in y < 12 || y >= 96 ? 0 : 150 })
            try? rep.representation(using: .jpeg, properties: [:])!.write(to: u)
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-1)], ofItemAtPath: u.path)
            return u
        }
        let verdict = dir.appendingPathComponent("shot-x-0.json")
        func asleep() -> Bool { !c.awake && c.sessions.isEmpty && c.timers.count == 1 && c.timers[0].isValid && c.timers[0].timeInterval >= 1 }
        func working() -> Bool { c.awake && c.timers.count == 3 && c.timers.allSatisfy(\.isValid) }

        c.rebuild()
        check(asleep(), "started with the lid closed on an external display: asleep, one slow timer, no session")
        let waiting = shot()
        spin(1.8)
        check(FileManager.default.fileExists(atPath: waiting.path) && !FileManager.default.fileExists(atPath: verdict.path),
              "asleep: a screenshot is not analyzed")

        let steps: [(String, [Attached], Bool)] = [
            ("external unplugged, lid opened", [lid], true), ("external plugged in, lid open", [lid, ext], false),
            ("lid closed", [ext], false), ("lid opened again", [lid, ext], false),
            ("external unplugged", [lid], true), ("lid closed, nothing connected", [], false), ("lid opened", [lid], true),
        ]
        for (i, (what, displays, on)) in steps.enumerated() {
            now = displays
            let old = c.timers
            // Odd steps arrive as the system notification, even ones only through the once-a-second fallback.
            if i % 2 == 1 { c.rebuild() } else { spin(1.8) }
            check((on ? working() : asleep()) && c.awake == on, "\(what): \(on ? "awake" : "asleep") by itself")
            if on != (i == 0 ? false : steps[i - 1].2) { check(old.allSatisfy { !$0.isValid }, "  and the previous timers are gone") }
            let json = (try? String(contentsOf: Config.stateFile, encoding: .utf8)) ?? ""
            check(json.contains("\"screens\":[]"), "  and the state file is up to date (no display is painted)")
        }
        _ = shot()
        spin(0.6)
        check(FileManager.default.fileExists(atPath: verdict.path), "awake: a screenshot is analyzed again")
        now = [ext]; c.rebuild()
        check(asleep(), "external plugged in: asleep again")
        c.timers.forEach { $0.invalidate() }
    }
}

// The IINA plugin with mpv and IINA mocked: it takes screenshots only on a display Matte works on.
private func runPlugin() {
    let main = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../iina-plugin/matte-fill.iinaplugin/main.js").standardized
    func count(_ screens: String, then: String = "", _ what: String = "shots") -> Int32 {
        guard let js = JSContext(), let src = try? String(contentsOf: main, encoding: .utf8) else { return -1 }
        js.evaluateScript("""
        var shots = 0, writes = 0, last = {}, screens = \(screens), ticks = [], clock = 1000000; Date.now = () => clock;
        const setInterval = (f, ms) => ticks.push(f);
        const frame = { x: 0, y: 0, width: 1470, height: 956 };
        const iina = {
          core: { window: { loaded: true, fullscreen: false, screens: [{ current: true, frame }] }, status: { url: "file:///a.mkv", paused: false } },
          event: { on() {} }, utils: { resolvePath: (p) => p },
          mpv: { getString: () => "#000000", getNumber: () => 1, getFlag: () => true, set() {},
                 getNative: (k) => ({ dw: 1920, dh: 1080, w: 1470, h: 956 }), command(name, a) { if (a[1] === "screenshot-to-file") shots++; } },
          file: { exists: (p) => p.endsWith("state.json"), read: () => JSON.stringify({ fade: 0, screens }), write(p, s) { if (p.endsWith("status.json")) { writes++; last = JSON.parse(s); } }, delete() {} },
        };
        """)
        js.evaluateScript(src)
        js.evaluateScript("const run = (n) => { for (let i = 0; i < n; i++) { clock += 250; ticks.forEach((f) => f()); } }; run(80); \(then)")
        return js.exception == nil ? (js.evaluateScript("Number(\(what))")?.toInt32() ?? -1) : -1
    }
    let screenshots = { (s: String) in count(s) }
    let painted = "[{\"x\":0,\"y\":0,\"w\":1470,\"h\":956,\"top\":32,\"active\":false,\"color\":\"#3A3733\"}]"
    check(screenshots("[]") == 0, "IINA plugin, Matte asleep: no screenshot in 20 s of playback")
    check(screenshots(painted) > 0,
          "IINA plugin, on Matte's display: screenshots as before")
    check(count("[]", "writes") == 1, "IINA plugin, Matte asleep: its status is written once, not every second")
    check(count("[]", then: "iina.core.window.fullscreen = true; writes = 0; run(1);", "writes === 1 && last.fullscreen") == 1,
          "  and at once when full screen flips")
    check(count("[]", then: "writes = 0; screens = \(painted); run(8);", "writes >= 2 && last.targeted && clock - last.t < 1000") == 1,
          "  and every second again once Matte has its display back")
    check(count(painted, "writes") >= 19, "IINA plugin, on Matte's display: its status stays fresh, the agent's sign that it is alive")
    check(count(painted, then: "writes = 0; screens = []; run(40);", "writes === 1 && !last.targeted") == 1,
          "  and the external display plugged in: one last write, then silence")
}
