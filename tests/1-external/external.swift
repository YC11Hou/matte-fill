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

// The real Controller through a day of plugging and lid moves, on simulated displays (their ids match no
// real screen, so no window is ever created) and with its files in a scratch folder.
private func runSwitching(lid: Attached, ext: Attached) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("matte-tests-\(getpid())")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let (state, data) = (Config.stateFile, Config.iinaData)
    Config.stateFile = dir.appendingPathComponent("state.json"); Config.iinaData = dir
    defer { Config.stateFile = state; Config.iinaData = data }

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

// The IINA plugin with mpv and IINA mocked: it takes screenshots only on a display Matte works on.
private func runPlugin() {
    let main = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../iina-plugin/matte-fill.iinaplugin/main.js").standardized
    func screenshots(_ screens: String) -> Int32 {
        guard let js = JSContext(), let src = try? String(contentsOf: main, encoding: .utf8) else { return -1 }
        js.evaluateScript("""
        var shots = 0, ticks = [], clock = 1000000; Date.now = () => clock;
        const setInterval = (f, ms) => ticks.push(f);
        const frame = { x: 0, y: 0, width: 1470, height: 956 };
        const iina = {
          core: { window: { loaded: true, fullscreen: false, screens: [{ current: true, frame }] }, status: { url: "file:///a.mkv", paused: false } },
          event: { on() {} }, utils: { resolvePath: (p) => p },
          mpv: { getString: () => "#000000", getNumber: () => 1, getFlag: () => true, set() {},
                 getNative: (k) => ({ dw: 1920, dh: 1080, w: 1470, h: 956 }), command(name, a) { if (a[1] === "screenshot-to-file") shots++; } },
          file: { exists: (p) => p.endsWith("state.json"), read: () => JSON.stringify({ fade: 0, screens: \(screens) }), write() {}, delete() {} },
        };
        """)
        js.evaluateScript(src)
        js.evaluateScript("for (let i = 0; i < 80; i++) { clock += 250; ticks.forEach((f) => f()); }")
        return js.exception == nil ? js.objectForKeyedSubscript("shots").toInt32() : -1
    }
    check(screenshots("[]") == 0, "IINA plugin, Matte asleep: no screenshot in 20 s of playback")
    check(screenshots("[{\"x\":0,\"y\":0,\"w\":1470,\"h\":956,\"top\":32,\"active\":false,\"color\":\"#3A3733\"}]") > 0,
          "IINA plugin, on Matte's display: screenshots as before")
}
