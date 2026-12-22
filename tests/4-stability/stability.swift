import Cocoa

// Requirement 4: Matte doesn't crash on what it analyzes, and a crash that keeps coming back stops it for
// good instead of restarting forever (2026-12-21: one frame, a small logo on black, restarted it ~7000 times).

// A gray still image from `f`.
func still(_ w: Int, _ h: Int, _ f: (Int, Int) -> Int) -> CGImage {
    var px = [UInt8](repeating: 0, count: w * h)
    for y in 0..<h { for x in 0..<w { px[y * w + x] = UInt8(f(x, y)) } }
    return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                   bitmapInfo: [], provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

private struct Verdict: Decodable { let top, bottom, left, right: Double, info: Bool, color: String? }

// Verdict for a frame that is black except for one lit rectangle.
private func verdict(_ w: Int, _ h: Int, x: Range<Int>, y: Range<Int>) -> Verdict? {
    ShotAnalyzer.analyze(still(w, h) { x.contains($0) && y.contains($1) ? 150 : 0 }, cfg: Config())
        .flatMap { try? JSONDecoder().decode(Verdict.self, from: Data($0.utf8)) }
}

func runStability() {
    // The crashing frame's own geometry, from the crash reports' registers (w 1918, h 886, top 313 dark
    // rows, bottom 474, left 573, right 556): the bottom run passes the middle, so top > h - bottom.
    let logo = verdict(1918, 886, x: 573..<1362, y: 313..<412)
    check(logo != nil && !logo!.info && logo!.color == nil, "the frame that crashed (logo on black, above the middle): not informative, no crash")
    var bad = 0, n = 0
    let xs = [0..<8, 10..<60, 40..<120, 70..<150, 100..<152, 152..<160, 0..<160], ys = [0..<6, 5..<30, 20..<70, 40..<80, 60..<85, 84..<90, 0..<90]
    for x in xs { for y in ys {
        n += 1
        guard let v = verdict(160, 90, x: x, y: y) else { bad += 1; continue }
        if v.info, max(v.top, v.bottom, v.left, v.right) >= 0.5 { bad += 1 }
    } }
    check(bad == 0, "\(n) positions of a lit area on black: never a crash, never a bar of half the frame or more")
    let film = verdict(1920, 1080, x: 0..<1920, y: 138..<942)
    check(film.map { $0.info && abs($0.top - 139.0 / 1080) < 1e-4 && abs($0.bottom - 139.0 / 1080) < 1e-4 && $0.color != nil } ?? false,
          "a letterboxed film still measures as before")

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("matte-guard-\(getpid())")
    defer { try? FileManager.default.removeItem(at: dir) }
    let g = CrashGuard(ledger: dir.appendingPathComponent("runs.json"), record: dir.appendingPathComponent("crash-stop.log"), alive: { $0 == 77 })
    func record() -> [Substring] { ((try? String(contentsOf: g.record, encoding: .utf8)) ?? "").split(separator: "\n") }
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let runs = (0..<4).map { g.begin(now: t0.addingTimeInterval(Double($0) * 10), pid: Int32(100 + $0)) }
    check(runs == [true, true, true, false], "three crashes in a row: the fourth start is refused (\(runs))")
    check(record().count == 1 && record()[0].contains("after 3 crashes"), "and the stop is on record")
    check(g.begin(now: t0.addingTimeInterval(60), pid: 110), "a later manual start runs again")
    g.end(pid: 110)
    let quits = (0..<6).map { i -> Bool in let ok = g.begin(now: t0.addingTimeInterval(100 + Double(i)), pid: Int32(120 + i)); g.end(pid: Int32(120 + i)); return ok }
    check(quits.allSatisfy { $0 }, "restarts that ended on purpose never count")
    let rare = (0..<6).map { g.begin(now: t0.addingTimeInterval(10_000 + Double($0) * CrashGuard.window), pid: Int32(130 + $0)) }
    check(rare.allSatisfy { $0 }, "crashes further apart than the window never add up")
    g.end(pid: 135)
    _ = g.begin(now: t0.addingTimeInterval(90_000), pid: 77)
    let twins = (0..<5).map { _ in g.begin(now: t0.addingTimeInterval(90_001), pid: 77) }
    check(twins.allSatisfy { $0 } && record().count == 1, "an agent that is still running is not a crash")
}
