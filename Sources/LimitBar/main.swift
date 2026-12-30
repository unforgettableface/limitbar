import AppKit
import SwiftUI
import Foundation
import LimitBarKit

let args = CommandLine.arguments

// `LimitBar --probe [--web]` asks every CLI once and prints what limitbar would show, as JSON
// (with --web also Muse, Devin and Claude Duet):
// state (ok / missing / untrusted / signedOut / failed), plan, windows. Nothing else of the account.
if args.contains("--probe") {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    enc.dateEncodingStrategy = .iso8601
    let onlyVendor: Vendor? = args.firstIndex(of: "--vendor").flatMap { i in
        i + 1 < args.count ? Vendor(rawValue: args[i + 1]) : nil
    }
    var all: [String: Snapshot] = [:]
    for v in Vendor.allCases {
        if let only = onlyVendor, v != only { continue }
        switch v {
        case .claude:
            var s: Snapshot
            let (bin, why) = Fetch.binary(.claude)
            if bin == nil { s = why! }
            else if let acct = Fetch.claudeAccount(), !acct.signedIn { s = .status(.claude, .signedOut) }
            else { s = Fetch.claudeFile() ?? Fetch.claudeUsage(); s.plan = Fetch.claudeAccount()?.plan ?? s.plan }
            all[v.rawValue] = s
        case .gemini: all[v.rawValue] = Fetch.gemini()
        case .codex: all[v.rawValue] = Fetch.codexFromServer()
        case .grok: all[v.rawValue] = Fetch.grok()
        case .copilot: all[v.rawValue] = Fetch.copilot()
        case .kiro: all[v.rawValue] = Fetch.kiro()
        case .amp: all[v.rawValue] = Fetch.amp()
        case .grokBot, .cursor, .openRouter, .muse, .devin, .geminiApp:
            // Web providers only with `--probe --web` (the plain probe stays the four CLIs, as upstream):
            // only when turned on and signed in here; one hidden fetch each, ≤ 30 s.
            guard args.contains("--web") else { continue }
            guard ProviderSettings.enabled(v) else { all[v.rawValue] = .status(v, .disabled); continue }
            guard ProviderSettings.signedIn(v) else { all[v.rawValue] = .status(v, .signedOut); continue }
            _ = NSApplication.shared
            var env: Envelope?
            MainActor.assumeIsolated { WebFetcher.run(v) { env = $0 } }
            while env == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            if args.contains("--verbose"), let e = env {      // outcome only: never the data, never a header
                FileHandle.standardError.write(Data("\(v.rawValue): \(e.outcome) status=\(e.status.map(String.init) ?? "-") detail=\(e.detail ?? "-")\n".utf8))
            }
            all[v.rawValue] = WebParse.snapshot(v, env!).0
        case .duet: break
        }
    }
    if args.contains("--web"), ProviderSettings.enabled(.duet) {
        var promo: DuetPromo? = nil, status: String? = "sign in to claude.ai under Providers to read it"
        if ProviderSettings.signedIn(.duet) {           // one live read of the promotional credit (claude.ai session)
            _ = NSApplication.shared
            var env: Envelope?
            let org = ProviderSettings.duetOrg
            MainActor.assumeIsolated {
                WebFetcher.run(.duet, script: WebScripts.duetPromo, args: ["org0": org ?? ""],
                               anchor: org == nil ? URL(string: "https://claude.ai/new") : nil, timeout: 45) { env = $0 }
            }
            while env == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            if args.contains("--verbose"), let e = env {
                FileHandle.standardError.write(Data("duet: \(e.outcome) status=\(e.status.map(String.init) ?? "-") detail=\(e.detail ?? "-")\n".utf8))
            }
            switch WebParse.duetPromo(env!) {
            case .ok(let p): promo = p; status = p == nil ? "none on this account" : nil
            case .signedOut, .staleOrg: status = "claude.ai session expired — sign in again under Providers"
            case .failed(let m, _): status = "couldn't read — \(m)"
            }
        }
        all[Vendor.duet.rawValue] = WebParse.duet(from: all[Vendor.claude.rawValue], promo: promo, promoStatus: status)
    }
    print(String(decoding: (try? enc.encode(all)) ?? Data(), as: UTF8.self))
    exit(0)
}

// `LimitBar --export-envelope <state.json> [<state-web.json> …] [--now <unix>]`: the iPhone companion envelope
// (LimitBarKit contract) built from cache files, for tests/companion.sh. Reads only the given files; writes nothing.
if let i = args.firstIndex(of: "--export-envelope") {
    let now = args.firstIndex(of: "--now").flatMap { j in j + 1 < args.count ? Double(args[j + 1]) : nil }
        .map { Date(timeIntervalSince1970: $0) } ?? Date()
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    var snaps: [Vendor: Snapshot] = [:]
    for path in args[(i + 1)...].prefix(while: { !$0.hasPrefix("--") }) {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let m = try? dec.decode([String: Snapshot].self, from: d) else { continue }
        for (k, s) in m { if let v = Vendor(rawValue: k) { snaps[v] = s } }
    }
    let e = CompanionExport.envelope(snaps, source: SourceDevice(id: "00000000-0000-0000-0000-000000000000", name: "Test Mac"),
                                     now: now, origin: .fixture)
    print(String(decoding: (try? QuotaCodec.encode(e)) ?? Data(), as: UTF8.self))
    exit(0)
}

// `LimitBar --publish-outbox`: write the companion outbox once from the cached readings (what the running menu bar
// would publish), without starting the app or asking any provider. Prints where it wrote.
if args.contains("--publish-outbox") {
    let store = Store(live: false)
    store.publish()
    print(CompanionExport.outboxPath)
    exit(0)
}

// `LimitBar --parse-cli <copilot|kiro|grok|amp> <file>`: pure CLI parser check on a fixture file (zero subprocesses).
if let i = args.firstIndex(of: "--parse-cli"), i + 2 < args.count,
   let v = Vendor(rawValue: args[i + 1]), (v == .copilot || v == .kiro || v == .grok || v == .amp) {
    let now = args.firstIndex(of: "--now").flatMap { j in j + 1 < args.count ? Double(args[j + 1]) : nil }
        .map { Date(timeIntervalSince1970: $0) } ?? Date()
    let raw = (try? Data(contentsOf: URL(fileURLWithPath: args[i + 2]))) ?? Data()
    let parsed: ParsedProviderReading
    switch v {
    case .copilot: parsed = CopilotUsageParser.parse(raw, now: now)
    case .kiro: parsed = KiroUsageParser.parse(String(decoding: raw, as: UTF8.self), now: now, timeZone: TimeZone(identifier: "UTC")!)
    case .grok: parsed = GrokUsageParser.parse(raw, now: now)
    case .amp: parsed = AmpUsageParser.parse(String(decoding: raw, as: UTF8.self), now: now, timeZone: TimeZone(identifier: "UTC")!)
    default: parsed = .status(.failed)
    }
    let snap = Fetch.snapshot(v, from: parsed)
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
    print(String(decoding: (try? enc.encode(snap)) ?? Data(), as: UTF8.self))
    exit(0)
}

// `LimitBar --parse <cursor|muse|devin|duet> <file.json> [--prev <snapshot.json>] [--promo <duet-promo.json>] [--now <unix>]`: the pure part of a web
// provider read, for tests/web.sh. <file.json> is what the in-page script returns (for duet: a Claude snapshot).
// Prints the snapshot limitbar would keep and the wait before the next try. Reads only the given files.
if let i = args.firstIndex(of: "--parse"), i + 2 < args.count, let v = Vendor(rawValue: args[i + 1]), v.kind != .cli {
    let now = args.firstIndex(of: "--now").flatMap { j in j + 1 < args.count ? Double(args[j + 1]) : nil }
        .map { Date(timeIntervalSince1970: $0) } ?? Date()
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
    let raw = (try? Data(contentsOf: URL(fileURLWithPath: args[i + 2]))) ?? Data()
    let prev = args.firstIndex(of: "--prev").flatMap { j in j + 1 < args.count ? args[j + 1] : nil }
        .flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.flatMap { try? dec.decode(Snapshot.self, from: $0) }
    var snap: Snapshot, retry: TimeInterval? = nil
    if v == .duet {
        let promo = args.firstIndex(of: "--promo").flatMap { j in j + 1 < args.count ? args[j + 1] : nil }
            .flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.flatMap { try? dec.decode(DuetPromo.self, from: $0) }
        snap = WebParse.duet(from: try? dec.decode(Snapshot.self, from: raw), promo: promo, now: now)
    } else {
        let obj = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
        (snap, retry) = WebParse.snapshot(v, obj.map(Envelope.init) ?? .failure("changed"), now: now)
        snap = Store.merge(old: prev, new: snap, hadSession: prev != nil)
    }
    var out = (try? JSONSerialization.jsonObject(with: (try? enc.encode(snap)) ?? Data())) as? [String: Any] ?? [:]
    out["retryAfter"] = retry ?? NSNull()
    out["backoff"] = (1...4).map { Backoff.delay(failures: $0, retryAfter: retry) }
    let d = (try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    print(String(decoding: d, as: UTF8.self))
    exit(0)
}

// `LimitBar --shape duet </api/...>`: one read of a same-origin claude.ai API path in Duet's own signed-in session,
// printed as structure (numbers kept, most strings reduced to their length). Used once to pick the promo-credit source.
if let i = args.firstIndex(of: "--shape"), i + 2 < args.count, args[i + 1] == "duet" {
    _ = NSApplication.shared
    var env: Envelope?
    MainActor.assumeIsolated { WebFetcher.run(.duet, script: WebScripts.shape, args: ["path": args[i + 2]],
                                                anchor: URL(string: "https://claude.ai/new"), timeout: 45) { env = $0 } }
    while env == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let e = env!
    FileHandle.standardError.write(Data("duet: \(e.outcome) status=\(e.status.map(String.init) ?? "-") detail=\(e.detail ?? "-")\n".utf8))
    let d = (try? JSONSerialization.data(withJSONObject: e.data, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    print(String(decoding: d, as: UTF8.self))
    exit(e.outcome == "ok" ? 0 : 1)
}

// `LimitBar --shape geminiapp` or `--shape grokbot`: the structure of the provider's usage answer in its own
// signed-in session (keys, numbers and enum-like strings only; other strings reduced to their length). Diagnostic, never cached.
if let i = args.firstIndex(of: "--shape"), i + 1 < args.count, (args[i + 1] == "geminiapp" || args[i + 1] == "grokbot") {
    let target: Vendor = args[i + 1] == "grokbot" ? .grokBot : .geminiApp
    _ = NSApplication.shared
    var env: Envelope?
    MainActor.assumeIsolated {
        WebFetcher.run(target,
                       script: target == .grokBot ? WebScripts.grokBot : WebScripts.geminiApp,
                       args: target == .grokBot ? ["wantShape": true] : ["qid0": ProviderSettings.geminiQueryID(Vendor.geminiApp.legacyAccount) ?? "", "wantShape": true],
                       anchor: nil, timeout: 45) { env = $0 }
    }
    while env == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let e = env!
    FileHandle.standardError.write(Data("\(target.rawValue): \(e.outcome) status=\(e.status.map(String.init) ?? "-") detail=\(e.detail ?? "-")\n".utf8))
    let d = (try? JSONSerialization.data(withJSONObject: e.data, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    print(String(decoding: d, as: UTF8.self))
    exit(0)
}

// `LimitBar --parse-duet-promo <envelope.json> [--claude <snapshot.json>] [--now <unix>]`: the claude.ai promo answer
// (what WebScripts.duetPromo returns) → the Duet row. Pure; tests/web.sh.
if let i = args.firstIndex(of: "--parse-duet-promo"), i + 1 < args.count {
    let now = args.firstIndex(of: "--now").flatMap { j in j + 1 < args.count ? Double(args[j + 1]) : nil }
        .map { Date(timeIntervalSince1970: $0) } ?? Date()
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
    let raw = (try? Data(contentsOf: URL(fileURLWithPath: args[i + 1]))) ?? Data()
    let obj = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any]
    let claude = args.firstIndex(of: "--claude").flatMap { j in j + 1 < args.count ? args[j + 1] : nil }
        .flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.flatMap { try? dec.decode(Snapshot.self, from: $0) }
    var promo: DuetPromo? = nil, status: String? = nil, read = "ok"
    switch WebParse.duetPromo(obj.map(Envelope.init) ?? .failure("changed"), now: now) {
    case .ok(let p): promo = p; if p == nil { status = "none on this account"; read = "none" }
    case .signedOut: status = "claude.ai session expired — sign in again under Providers"; read = "signedOut"
    case .staleOrg: read = "staleOrg"
    case .failed(let m, _): status = "couldn't read — \(m)"; read = "failed"
    }
    let snap = WebParse.duet(from: claude, promo: promo, promoStatus: status, now: now)
    var out = (try? JSONSerialization.jsonObject(with: (try? enc.encode(snap)) ?? Data())) as? [String: Any] ?? [:]
    out["read"] = read
    out["promo"] = promo.flatMap { try? JSONSerialization.jsonObject(with: (try? enc.encode($0)) ?? Data()) } ?? NSNull()
    let d = (try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    print(String(decoding: d, as: UTF8.self))
    exit(0)
}

// `LimitBar --usage [--home <dir>]` reads the token logs once, the way the Usage view does, and prints per
// vendor the totals per day and per model for the last 7 days as JSON. Model names and numbers only.
// `--home` reads the logs under another folder instead (tests/usage.sh), with its own index next to them.
if args.contains("--usage") {
    var home = CLI.home, cache = "\(Paths.cache)/usage.json"
    if let i = args.firstIndex(of: "--home"), i + 1 < args.count {
        home = args[i + 1]
        cache = "\(home)/limitbar-usage-index.json"
    }
    guard let sum = UsageScanner(home: home, cacheFile: cache).scan() else {
        FileHandle.standardError.write(Data("limitbar: the usage read was interrupted\n".utf8)); exit(1)
    }
    var out: [String: Any] = ["days": sum.keys]
    for (v, u) in sum.vendors {
        guard u.reported else { out[v.rawValue] = ["reported": false]; continue }
        let t = u.total(sum.keys), today = u.total([sum.keys.last!])
        out[v.rawValue] = ["reported": true, "tokens": t.tokens, "calls": t.calls, "today": ["tokens": today.tokens, "calls": today.calls],
                           "perDay": sum.keys.map { u.tokens(on: $0) },
                           "models": Dictionary(uniqueKeysWithValues: u.models(sum.keys).map { ($0.model, ["tokens": $0.total.tokens, "calls": $0.total.calls]) })]
    }
    let d = (try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    print(String(decoding: d, as: UTF8.self))
    exit(0)
}

// `LimitBar --statusline` — optional Claude Code status line (see README). Claude Code pipes a JSON blob
// with the current rate limits to it on every refresh; we keep only the limits, in
// ~/Library/Caches/limitbar/claude-status.json, and print one short line, e.g. "5h 23% · 7d 41%".
// The menu bar then reads Claude's numbers for free instead of running `claude -p /usage`.
if args.contains("--statusline") {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let blob = Fetch.json(input) ?? [:]
    let rl = (blob["rate_limits"] ?? blob["rateLimits"]) as? [String: Any] ?? [:]
    var limits: [String: Any] = [:]
    for (kind, value) in rl {
        guard let w = value as? [String: Any] else { continue }
        var pct = ["used_percentage", "used_percent", "percentUsed", "percent", "utilization"].lazy
            .compactMap { w[$0] as? Double }.first
        if let p = pct, p <= 1, w["utilization"] != nil { pct = p * 100 }
        guard let p = percent(pct) else { continue }
        limits[kind] = ["percent": p, "resets_at": w["resets_at"] ?? w["resetsAt"] ?? w["reset_at"] ?? NSNull()]
    }
    if !limits.isEmpty,   // only a refresh that carries limits replaces the last good file
       let d = try? JSONSerialization.data(withJSONObject: ["at": Date().timeIntervalSince1970, "limits": limits]) {
        Paths.write(d, to: Fetch.claudeFilePath)
    }
    let parts = [("five_hour", "5h"), ("seven_day", "7d")].compactMap { k, label -> String? in
        guard let p = (limits[k] as? [String: Any])?["percent"] as? Double else { return nil }
        return "\(label) \(percentText(p))%"
    }
    let model = ((blob["model"] as? [String: Any])?["display_name"] as? String) ?? "Claude"
    print(([model] + parts).joined(separator: " · "))
    exit(0)
}

#if DEBUG
/// Renders any SwiftUI view to a 2x Retina PNG offscreen via AppKit `NSHostingView` (without showing any window
/// on screen) so `NSViewRepresentable` hover trackers and dynamic `NSAppearance` ink tokens render cleanly.
@MainActor
private func writeOffscreenRetinaPNG<V: View>(_ rootView: V, light: Bool, to outPath: String) {
    _ = NSApplication.shared
    let appearance = NSAppearance(named: light ? .aqua : .darkAqua)
    let host = NSHostingView(rootView: rootView.environment(\.colorScheme, light ? .light : .dark))
    host.appearance = appearance
    host.layoutSubtreeIfNeeded()
    let size = host.fittingSize
    guard size.width > 0, size.height > 0 else { return }
    let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.isOpaque = false
    window.backgroundColor = .clear
    window.appearance = appearance
    window.contentView = host
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    let pxW = max(1, Int(ceil(size.width * 2)))
    let pxH = max(1, Int(ceil(size.height * 2)))
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxW,
        pixelsHigh: pxH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return }
    rep.size = size
    NSAppearance.currentDrawing()
    appearance?.performAsCurrentDrawingAppearance {
        host.cacheDisplay(in: host.bounds, to: rep)
    }
    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: outPath))
    }
}

// `LimitBar --render-panel <out.png> [limits|usage|providers] [today|week] [light|solid|clear]` (debug builds only):
// the panel drawn offscreen from the cached limits and the real usage logs, for checking layout without the menu bar.
if let i = args.firstIndex(of: "--render-panel"), i + 1 < args.count {
    let isLight = args.contains("light")
    let ui = PanelState()
    ui.page = args.contains("limits") ? .limits : args.contains("providers") ? .providers : .usage
    ui.range = args.contains("today") ? .today : .week
    if let j = args.firstIndex(of: "--max-height"), j + 1 < args.count, let h = Double(args[j + 1]) { ui.maxHeight = h; ui.scrolls = true }
    let usage = UsageStore()
    if ui.page == .usage {
        usage.refresh()
        while usage.summary == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    ui.look = args.contains("solid") ? .solid : args.contains("clear") ? .clear : .glass
    ui.edgeGlow = args.contains("edge-glow")
    ui.visible = true
    if args.contains("adding") { ui.addingReset = .claude }
    let glassStandIn = isLight
        ? Color(red: 0.90, green: 0.92, blue: 0.96)
        : Color(red: 0.16, green: 0.19, blue: 0.25)
    let outerCanvas = isLight ? Color(white: 0.84) : Color(white: 0.22)
    let view = PanelView(store: Store(live: false), usage: usage, ui: ui, onQuit: {})
        .background(PanelBackdrop(ui: ui))
        .background(glassStandIn)     // stands in for the glass, which needs a live compositor backdrop
        .overlay(PanelRim(ui: ui))
        .overlay(OptionalEdgeGlow(ui: ui))
        .clipShape(RoundedRectangle(cornerRadius: PanelSurface.cornerRadius, style: .continuous))
        .padding(16)
        .background(outerCanvas)
    MainActor.assumeIsolated {
        writeOffscreenRetinaPNG(view, light: isLight, to: args[i + 1])
    }
    exit(0)
}

// `LimitBar --render-tray <out.png> [light] [--bar-host-budget] [-hostBudgetPath <file>]` (debug builds only):
// renders the menu-bar TrayView strip at 2x Retina offscreen.
if let i = args.firstIndex(of: "--render-tray"), i + 1 < args.count {
    let isLight = args.contains("light")
    let ui = PanelState()
    let store = Store(live: false)
    let barBg = isLight
        ? Color(red: 0.93, green: 0.94, blue: 0.96)
        : Color(red: 0.13, green: 0.15, blue: 0.19)
    let view = TrayView(store: store, ui: ui)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(barBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.12), lineWidth: 0.5)
                )
        )
        .padding(8)
        .background(isLight ? Color(white: 0.86) : Color(white: 0.08))
    MainActor.assumeIsolated {
        writeOffscreenRetinaPNG(view, light: isLight, to: args[i + 1])
    }
    exit(0)
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
