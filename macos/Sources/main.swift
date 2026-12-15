// SPDX-FileCopyrightText: 2026 Solarity AI LLC <https://solarityai.com>
// SPDX-License-Identifier: LicenseRef-Solarity-AI-Use
// Entry point. With no arguments it runs the menu-bar app. Test modes:
//   --self-test                         parsing and pace checks, no network, no sign-in
//   --parse <file>                      parse a saved usage response and print the reading
//   --once [--url <http://127.0.0.1:…>] [--credentials-file <file>]
//                                       one live reading, printed as JSON (the token is never printed)

import AppKit

/// Prints the value as JSON. false (and a message on stderr) when it can't be encoded.
func printJSON<T: Encodable>(_ v: T) -> Bool {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    e.dateEncodingStrategy = .iso8601
    do {
        print(String(decoding: try e.encode(v), as: UTF8.self))
        return true
    } catch {
        FileHandle.standardError.write("could not encode the reading as JSON: \(error)\n".data(using: .utf8)!)
        return false
    }
}

func argValue(_ name: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
    return a[i + 1]
}

func selfTest() -> Int32 {
    var failed = 0, passed = 0
    func check(_ name: String, _ ok: Bool) {
        if ok { passed += 1; print("✅ \(name)") } else { failed += 1; print("❌ \(name)") }
    }
    let now = parseDate("2026-11-17T12:00:00Z")!
    let body = """
    {"five_hour":{"utilization":22.5,"resets_at":"2026-11-17T13:59:59.912345+00:00"},
     "seven_day":{"utilization":61,"resets_at":"2026-11-19T02:59:41.5+00:00"},
     "seven_day_oauth_apps":null,
     "seven_day_opus":{"utilization":80,"resets_at":"2026-11-19T02:59:41+00:00"},
     "seven_day_sonnet":{"utilization":null,"resets_at":null},
     "seven_day_new_model":{"utilization":"5","resets_at":1795143581},
     "extra_usage":{"is_enabled":true,"monthly_limit":5000,"used_credits":1250,"utilization":25.0}}
    """
    let r = parseUsage(body.data(using: .utf8)!, now: now)
    check("parses the full response", r != nil)
    check("seven_day -> weekly, 39% left", r?.weekly?.left == 39 && r?.weekly?.windowSeconds == weekSeconds)
    check("five_hour -> session, 77.5% left", r?.session?.left == 77.5 && r?.session?.kind == "session")
    check("6-digit fraction and offset in resets_at", r?.session?.resetsAt.map { abs($0.timeIntervalSince1970 - 1_794_923_999.912345) < 0.001 } == true)
    check("Opus kept as a scoped weekly limit", r?.scoped.contains { $0.name == "Opus" && $0.left == 20 } == true)
    check("null utilization (Sonnet) and null slot skipped", r?.scoped.contains { $0.id == "seven_day_sonnet" || $0.id == "seven_day_oauth_apps" } == false)
    check("unknown seven_day_* key kept with its own name", r?.scoped.contains { $0.name == "New Model" && $0.used == 5 } == true)
    check("Unix-seconds reset parsed", r?.scoped.first { $0.id == "seven_day_new_model" }?.resetsAt?.timeIntervalSince1970 == 1_795_143_581)
    check("extra usage read", r?.extra?.enabled == true && r?.extra?.utilization == 25)
    // limits[] array: Fable weekly scoped limit with percent_precise, plus cedar_ember redeemable resets.
    let limitsBody = """
    {"five_hour":{"utilization":12,"utilization_precise":11.8,"resets_at":"2026-11-17T14:00:00+00:00"},
     "seven_day":{"utilization":3,"utilization_precise":3.4,"resets_at":"2026-11-24T20:00:00+00:00"},
     "limits":[
       {"kind":"weekly_all","group":"weekly","percent":3,"percent_precise":3.4,"resets_at":"2026-11-24T20:00:00+00:00","scope":{"model":null,"surface":null}},
       {"kind":"weekly_scoped","group":"weekly","percent":7,"percent_precise":6.7,"resets_at":"2026-11-24T20:00:00+00:00","scope":{"model":{"id":null,"display_name":"Fable"},"surface":null}}
     ],
     "cedar_ember":{"grants":[{"gives_back_weekly":true,"resets_left":1,"ends_at":"2026-12-31T00:00:00Z","paused":false}]}}
    """
    let rf = parseUsage(limitsBody.data(using: .utf8)!, now: now)
    let fable = rf?.scoped.first { $0.id == "seven_day_fable" }
    check("limits[] Fable parsed with percent_precise (6.7%) and reset", fable?.name == "Fable" && fable?.kind == "weekly" && fable?.used == 6.7 && fable?.wholePercent == false && fable?.resetsAt != nil)
    check("utilization_precise keeps fractional precision on seven_day", rf?.weekly?.used == 3.4 && rf?.weekly?.wholePercent == false)
    check("cedar_ember parsed as redeemable resets", rf?.redeemableResets?.status == "available" && rf?.redeemableResets?.count == 1)
    let noFable = parseUsage(#"{"seven_day":{"utilization":20,"resets_at":"2026-11-24T20:00:00Z"},"limits":[]}"#.data(using: .utf8)!, now: now)
    check("absent Fable in limits[] is never fabricated", noFable?.scoped.isEmpty == true && noFable?.redeemableResets?.status == "unreadable")
    // After a reset with no use since, both main windows come back null: 0% used, reset after first use (#334).
    let nul = parseUsage(#"{"five_hour":null,"seven_day":null,"seven_day_opus":null}"#.data(using: .utf8)!, now: now)
    check("null seven_day -> weekly 0% used, no reset", nul?.weekly?.used == 0 && nul?.weekly?.resetsAt == nil && nul?.weekly?.kind == "weekly")
    check("null five_hour -> session 0% used, no reset", nul?.session?.used == 0 && nul?.session?.resetsAt == nil && nul?.session?.kind == "session")
    check("null scoped limit still skipped", nul?.scoped.isEmpty == true)
    check("binding limit of a null reply is the 0% week", nul.flatMap { bindingLimit($0, now: now) }?.id == "seven_day")
    if let nw = nul?.weekly {
        check("a null window says Resets after first use", resetNote(nw, now: now) == "Resets after first use")
        let h1 = addSample([], t: now.timeIntervalSince1970, window: nw)
        check("a null window is written to history (0% used)", h1.count == 1 && h1[0].u == 0 && h1[0].r == 0)
        check("a null window adds at most 1 sample per 5 minutes", addSample(h1, t: now.timeIntervalSince1970 + 120, window: nw).count == 1
              && addSample(h1, t: now.timeIntervalSince1970 + 300, window: nw).count == 2)
        var used = nw; used.used = 3; used.resetsAt = now.addingTimeInterval(weekSeconds - 60)
        check("the first reading after first use is added at once", addSample(h1, t: now.timeIntervalSince1970 + 60, window: used).count == 2)
        check("a null window has no pace and no alert", paceInfo(nw, samples: h1, now: now) == nil
              && weeklyAlert(nw, thresholds: [25, 10], state: AlertState(), samples: h1, now: now) == nil)
    } else { check("null seven_day parsed", false) }
    check("a used limit without a reset has no reset note", resetNote(LimitWindow(id: "seven_day", name: "", kind: "weekly", used: 40, windowSeconds: weekSeconds, resetsAt: nil), now: now) == nil)
    check("a limit with a reset ahead keeps its reset note", r?.weekly.map { resetNote($0, now: now)?.hasPrefix("Resets ") == true && resetNote($0, now: now) != "Resets after first use" } == true)
    check("unexpected shape rejected", parseUsage(#"{"error":"x"}"#.data(using: .utf8)!) == nil)
    check("non-JSON rejected", parseUsage("<html>".data(using: .utf8)!) == nil)
    check("milliseconds date", parseDate(4_102_444_800_000)?.timeIntervalSince1970 == 4_102_444_800)
    check("boolean is not a number", parseNumber(true) == nil)

    // Binding limit: session when less of it is left and it has not reset.
    var b = Reading(fetchedAt: now)
    b.weekly = LimitWindow(id: "seven_day", name: "", kind: "weekly", used: 40, windowSeconds: weekSeconds, resetsAt: now.addingTimeInterval(86400))
    b.session = LimitWindow(id: "five_hour", name: "", kind: "session", used: 90, windowSeconds: sessionSeconds, resetsAt: now.addingTimeInterval(3600))
    check("binding limit is the 5-hour session when it has less left", bindingLimit(b, now: now)?.kind == "session")
    b.session?.resetsAt = now.addingTimeInterval(-60)
    check("binding limit is weekly once the session has reset", bindingLimit(b, now: now)?.kind == "weekly")

    // Pace: 3.5 days gone of the week.
    let reset = now.addingTimeInterval(3.5 * 86400)
    var w = LimitWindow(id: "seven_day", name: "", kind: "weekly", used: 50, windowSeconds: weekSeconds, resetsAt: reset)
    w.used = 40
    let even = paceSummary(paceInfo(w, samples: [], now: now), now: now)
    check("slower than even use is On pace (\(even?.status ?? "nil"))", even?.status == "On pace")
    w.used = 90
    let fast = paceSummary(paceInfo(w, samples: [], now: now), now: now)
    check("90% used half way is Too fast (\(fast?.status ?? "nil"))", fast?.status == "Too fast")
    w.used = 30
    let recent = [Sample(t: now.timeIntervalSince1970 - 3 * 3600, u: 15, r: reset.timeIntervalSince1970)]
    let burst = paceInfo(w, samples: recent, now: now)
    check("recent 2–6 h rate wins over the average (5%/h)", burst.map { abs(($0.rate ?? 0) - 5) < 0.001 } == true && burst?.runsOut == true)
    w.used = 100
    check("100% used is Limit reached", paceSummary(paceInfo(w, samples: [], now: now), now: now)?.status == "Limit reached")
    w.resetsAt = now.addingTimeInterval(weekSeconds - 600)
    w.used = 1
    check("first hour of the week is Too early to tell", paceSummary(paceInfo(w, samples: [], now: now), now: now)?.status == "Too early to tell")

    // Pace for the 5-hour session: 2.5 h gone, 90% used -> runs out in about 17 min.
    let sw = LimitWindow(id: "five_hour", name: "", kind: "session", used: 90, windowSeconds: sessionSeconds, resetsAt: now.addingTimeInterval(2.5 * 3600))
    if let sp = paceInfo(sw, samples: [], now: now), let ss = paceSummary(sp, now: now) {
        check("5-hour session pace: Too fast, titled per session (\(paceTitle(sp)))", ss.status == "Too fast" && paceTitle(sp) == "Pace this 5-hour session")
        check("5-hour session pace: run-out time in about 17 min", sp.runOutAt.map { abs($0.timeIntervalSince(now) - 1000) < 1 } == true)
        check("5-hour session pace text names the session (\(ss.text))", ss.text.hasSuffix("90% used · 50% of the session gone"))
    } else { check("5-hour session pace exists", false) }
    // No session running: the 5-hour row still shows, as "No session".
    let idleW = LimitWindow(id: "five_hour", name: "", kind: "session", used: 0, windowSeconds: sessionSeconds, resetsAt: nil)
    let idle = idleSessionPace(idleW, now: now)
    check("no session running -> 5-hour row \"No session\" (\(idle?.summary.text ?? "none"))", idle?.summary.status == "No session" && idle?.title == "Pace this 5-hour session")
    check("a running session gets no idle row", idleSessionPace(sw, now: now) == nil && idleSessionPace(w, now: now) == nil)

    // History: 3 h of 2-minute readings keep one sample per 5 minutes, enough for a recent rate.
    var hist: [Sample] = []
    var hw = LimitWindow(id: "seven_day", name: "", kind: "weekly", used: 20, windowSeconds: weekSeconds, resetsAt: reset)
    for i in 0...90 {
        hw.used = 20 + Double(i) * 0.1
        hist = addSample(hist, t: now.timeIntervalSince1970 - Double(90 - i) * 120, window: hw)
    }
    check("2-minute readings thinned to 5-minute samples (\(hist.count))", hist.count >= 30 && hist.count <= 40)
    check("history gives a recent rate", paceInfo(hw, samples: hist, now: now).map { $0.rate != nil && abs($0.rate! - 3) < 0.5 } == true)
    check("older readings never added", addSample(hist, t: hist.last!.t - 200, window: hw).count == hist.count)
    // Same rule as Windows (#91): after the clock ran a day ahead, new 5-minute samples are kept again.
    var ahead = addSample([], t: now.timeIntervalSince1970 + 86400, window: hw)
    var kept = 0
    for i in 0..<12 {
        let t = now.timeIntervalSince1970 + Double(i) * 300
        ahead = addSample(ahead, t: t, window: hw)
        if ahead.last?.t == t { kept += 1 }
    }
    check("#91: after a clock ran a day ahead, new 5-minute samples are kept (\(ahead.count))", kept == 12 && ahead.count == 12)

    check("span 2d 3h", formatSpan(hours: 51) == "2d 3h")
    check("span 45m", formatSpan(hours: 0.75) == "45m")
    check("Retry-After seconds", retryAfterSeconds("120") == 120)
    check("back-off capped at 30 min even with a huge Retry-After (QA-11)", backoffDelay(retryAfter: 86_400, backoffMinutes: 2) == 1800 && backoffDelay(retryAfter: 90, backoffMinutes: 2) == 120 && backoffDelay(retryAfter: nil, backoffMinutes: 4) == 240)
    check("keychain service default name", keychainServices().last == "Claude Code-credentials")
    check("sha256", sha256Hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")

    // Out-of-range numbers (#61): dates after 9999 count as missing, and formatting never traps.
    check("dates up to 9999-12-31T23:59:59Z kept, later ones dropped",
          parseDate("9999-12-31T23:59:59Z") != nil && parseDate(253_402_300_799_000) != nil
          && parseDate(253_402_300_800_000) == nil && parseDate(1e20) == nil && parseDate(1e30) == nil)
    let far = parseUsage(#"{"seven_day":{"utilization":40,"resets_at":1e30}}"#.data(using: .utf8)!, now: now)
    check("a reset after 9999 leaves the limit without a reset", far?.weekly?.used == 40 && far?.weekly != nil && far?.weekly?.resetsAt == nil)
    check("a share that isn't plausible shows a dash", formatPct(1e30) == "—" && formatPct(-1e30) == "—" && formatPct(.nan) == "—" && formatPct(.infinity) == "—")
    check("plausible shares unchanged (105%, 61%)", formatPct(105) == "105%" && formatPct(61.4) == "61%")
    check("a span that isn't plausible shows a dash", formatSpan(hours: 1e30) == "—" && formatSpan(hours: -1e30) == "—" && formatSpan(hours: .nan) == "—")

    // Alerts: thresholds are shares left (25 and 10 = 75% and 90% used). Only titles and alert keys are checked:
    // the bodies hold local times, which depend on the Mac's time zone.
    var aw = LimitWindow(id: "seven_day", name: "", kind: "weekly", used: 76, windowSeconds: weekSeconds, resetsAt: now.addingTimeInterval(12 * 3600))
    let a1 = weeklyAlert(aw, thresholds: [25, 10], state: AlertState(), samples: [], now: now)
    check("76% used alerts once", a1?.alert?.title == "Claude: 76% of the week used" && a1?.state.fired == ["25"])
    aw.used = 80
    let a2 = weeklyAlert(aw, thresholds: [25, 10], state: a1?.state ?? AlertState(), samples: [], now: now)
    check("80% used does not alert again", a2 != nil && a2?.alert == nil && a2?.state.fired == ["25"])
    aw.used = 91
    let a3 = weeklyAlert(aw, thresholds: [25, 10], state: a2?.state ?? AlertState(), samples: [], now: now)
    check("91% used alerts for the 90% mark", a3?.alert?.title == "Claude: 91% of the week used" && Set(a3?.state.fired ?? []) == ["25", "10"])
    aw.used = 100
    let a4 = weeklyAlert(aw, thresholds: [25, 10], state: a3?.state ?? AlertState(), samples: [], now: now)
    check("100% used alerts that the limit is reached", a4?.alert?.title == "Claude: weekly limit reached" && a4?.state.fired.contains("limit") == true)
    var nw = aw
    nw.used = 0.5
    nw.resetsAt = now.addingTimeInterval(weekSeconds - 3600)
    let a5 = weeklyAlert(nw, thresholds: [25, 10], state: a4?.state ?? AlertState(), samples: [], now: now)
    check("a new week starts with no alerts shown", a5 != nil && a5?.alert == nil && a5?.state.fired == [] && a5?.state.reset == nw.resetsAt?.timeIntervalSince1970)
    let pw = LimitWindow(id: "seven_day", name: "", kind: "weekly", used: 90, windowSeconds: weekSeconds, resetsAt: now.addingTimeInterval(3.5 * 86400))
    let p1 = weeklyAlert(pw, thresholds: [], state: AlertState(), samples: [], now: now)
    let p2 = weeklyAlert(pw, thresholds: [], state: p1?.state ?? AlertState(), samples: [], now: now)
    check("a too-fast pace alerts once", p1?.alert?.title == "Claude: on track to run out before the reset" && p1?.state.fired == ["pace"] && p2 != nil && p2?.alert == nil)
    aw.used = 95
    let odd = weeklyAlert(aw, thresholds: [-5, 0, 150, 1e30, .nan, .infinity], state: AlertState(), samples: [], now: now)
    check("thresholds outside 0–100 ignored", odd?.state.fired == ["pace"])
    check("a share shown as a dash sends no alert", weeklyAlert(LimitWindow(id: "seven_day", name: "", kind: "weekly", used: 1e30, windowSeconds: weekSeconds, resetsAt: now.addingTimeInterval(86400)),
                                                               thresholds: [25, 10], state: AlertState(), samples: [], now: now) == nil)
    check("no reset time, no alert decision", weeklyAlert(LimitWindow(id: "seven_day", name: "", kind: "weekly", used: 95, windowSeconds: weekSeconds, resetsAt: nil),
                                                         thresholds: [25, 10], state: AlertState(), samples: [], now: now) == nil)
    let oldAlerts = try? JSONDecoder().decode([String: AlertState].self, from: #"{"weekly":{"reset":1795143581,"fired":["25","pace"]}}"#.data(using: .utf8)!)
    check("alerts.json from 1.4.2 still loads", oldAlerts?["weekly"]?.fired == ["25", "pace"] && oldAlerts?["weekly"]?.reset == 1_795_143_581)
    let oldSettings = try? JSONDecoder().decode(Settings.self, from: #"{"refreshMinutes":5,"alertsOn":false,"alertAt":[25,10]}"#.data(using: .utf8)!)
    check("brand line names Solarity AI and opens solarityai.com", brandText == "by Solarity AI · solarityai.com" && brandURL.absoluteString == "https://solarityai.com")
    check("settings.json from 1.4.2 still loads", oldSettings?.refreshMinutes == 5 && oldSettings?.alertsOn == false && oldSettings?.alertAt == [25, 10])

    print("\n\(passed) passed, \(failed) failed")
    return failed == 0 ? 0 : 1
}

func once() -> Int32 {
    var url = usageURL
    if let u = argValue("--url") {
        // Test override: only a local mock may receive a token other than the real usage endpoint.
        guard let parsed = URL(string: u), parsed.scheme == "http", parsed.host == "127.0.0.1" else {
            FileHandle.standardError.write("--url must be http://127.0.0.1:<port>/…\n".data(using: .utf8)!)
            return 2
        }
        url = parsed
    }
    let credFile = argValue("--credentials-file").map { URL(fileURLWithPath: $0) }
    let auth: AuthContext
    switch readAuth(credentialsFile: credFile) {
    case .success(let a): auth = a
    case .failure(let e): print("{\"ok\":false,\"error\":\(String(reflecting: e.message))}"); return 1
    }
    switch fetchUsage(auth: auth, url: url) {
    case .success(let r): return printJSON(r) ? 0 : 1
    case .failure(let e): print("{\"ok\":false,\"error\":\(String(reflecting: e.message))}"); return 1
    }
}

let args = CommandLine.arguments
if args.contains("--self-test") { exit(selfTest()) }
if let f = argValue("--parse") {
    guard let d = FileManager.default.contents(atPath: f), let r = parseUsage(d) else { print("unexpected response"); exit(1) }
    exit(printJSON(r) ? 0 : 1)
}
if args.contains("--once") { exit(once()) }
if let png = argValue("--render-preview"), let f = argValue("--from") {
    // Draws the menu's rows for a saved usage response into a PNG (layout check, no menu bar needed).
    guard let d = FileManager.default.contents(atPath: f), let r = parseUsage(d) else { print("unexpected response"); exit(1) }
    _ = NSApplication.shared
    let del = AppDelegate()
    del.reading = r; del.plan = "max"; del.history = [:]
    let menu = NSMenu()
    del.menuNeedsUpdate(menu)
    var views: [NSView] = []
    for i in menu.items {
        if let v = i.view { views.append(v) }
        else if i.isSeparatorItem { views.append(NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 9))) }
        else { let t = label("   " + i.title + (i.submenu != nil ? "  ▸" : "") + (i.state == .on ? "  ✓" : "")); t.frame = NSRect(x: 0, y: 2, width: 320, height: 18)
               let v = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 22)); v.addSubview(t); views.append(v) }
    }
    let h = views.reduce(0) { $0 + $1.frame.height }
    // Each row is drawn on its own (as NSMenu hosts it), then stacked into one image.
    let scale: CGFloat = 2
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(320 * scale), pixelsHigh: Int(h * scale), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 320, height: h)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
        NSColor.windowBackgroundColor.setFill()
        NSRect(x: 0, y: 0, width: 320, height: h).fill()
        var y = h
        for v in views {
            y -= v.frame.height
            v.appearance = NSAppearance(named: .aqua)
            let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
            v.cacheDisplay(in: v.bounds, to: r)
            r.draw(in: NSRect(x: 0, y: y, width: 320, height: v.frame.height))
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    do {
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: URL(fileURLWithPath: png))
    } catch {
        FileHandle.standardError.write("could not write \(png): \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
    print("wrote \(png) (\(Int(h)) pt tall)")
    exit(0)
}
if args.contains("--version") { print(appVersion); print(brandText); exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
