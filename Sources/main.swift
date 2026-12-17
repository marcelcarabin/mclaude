import AppKit
import ServiceManagement

// Mquota: Claude Code usage in the menu bar: the 5-hour session window and the 7-day window.
// The numbers come from ~/.claude/rate-limits.json, which the Claude Code status line command
// writes from its stdin `rate_limits` on every render: either Mquota itself (see "status line hook" below)
// or a script of the user's own that writes the same file.
// So they are as fresh as the last status line update of any open Claude Code session.

/// One rate limit window. `used` is 0...100. `resetsAt` is nil when unknown or already passed.
struct Window {
    let used: Double
    let resetsAt: Date?
}

struct Usage {
    var session: Window?
    var week: Window?
    var updated: Date?
}

/// The Claude Code config folder. `MQUOTA_CLAUDE_DIR` points it elsewhere, for tests.
let claudeDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MQUOTA_CLAUDE_DIR"] ?? NSHomeDirectory() + "/.claude")
let cacheFile = claudeDir.appendingPathComponent("rate-limits.json")
let settingsFile = claudeDir.appendingPathComponent("settings.json")
/// Holds the status line command that was set before the hook, so the hook can run it and removal can restore it.
let hookFile = claudeDir.appendingPathComponent("mquota.json")

func readUsage(now: Date = Date()) -> Usage {
    guard let data = try? Data(contentsOf: cacheFile),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Usage() }
    let limits = root["rate_limits"] as? [String: Any] ?? [:]
    func window(_ key: String) -> Window? {
        guard let w = limits[key] as? [String: Any],
              let used = (w["used_percentage"] as? NSNumber)?.doubleValue else { return nil }
        guard let reset = (w["resets_at"] as? NSNumber)?.doubleValue, reset > 0 else { return Window(used: used, resetsAt: nil) }
        let date = Date(timeIntervalSince1970: reset)
        // The window has reset since the file was written, so nothing of the new one is used yet.
        return date > now ? Window(used: used, resetsAt: date) : Window(used: 0, resetsAt: nil)
    }
    let updated = (root["updated_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
    return Usage(session: window("five_hour"), week: window("seven_day"), updated: updated)
}

func percent(_ w: Window?) -> String { w.map { "\(Int($0.used.rounded()))%" } ?? "–" }

/// A window counts as nearly used up from this percentage: its value is then drawn in red.
/// Change it with `defaults write com.marcelcarabin.mquota warnAt 80`, or for one run with `-warnAt 80`.
let warnAt: Double = { let v = UserDefaults.standard.double(forKey: "warnAt"); return v > 0 ? v : 90 }()

func isHigh(_ w: Window?) -> Bool { (w?.used ?? 0) >= warnAt }

/// "3h 32m" for a reset today, "Sat 14:00" for a later one.
func resetText(_ date: Date, now: Date = Date()) -> String {
    let left = Int(date.timeIntervalSince(now))
    if left < 24 * 3600 {
        let h = left / 3600, m = left % 3600 / 60
        return "resets in " + (h > 0 ? "\(h)h \(m)m" : "\(max(m, 1))m")
    }
    let f = DateFormatter()
    f.dateFormat = "EEE HH:mm"
    return "resets \(f.string(from: date))"
}

func menuLine(_ name: String, _ w: Window?) -> String {
    guard let w else { return "\(name): –" }
    return "\(name): \(percent(w))" + (w.resetsAt.map { " · \(resetText($0))" } ?? "")
}

/// What the menu bar shows: both percentages as "28/45" (session/week), and above them a small line.
struct Bar {
    var session = "–", week = "–"
    var sessionHigh = false, weekHigh = false
    var top = "5H/WEEK"
}

func bar(_ u: Usage, now: Date = Date()) -> Bar {
    func number(_ w: Window?) -> String { w.map { "\(Int($0.used.rounded()))" } ?? "–" }
    var b = Bar(session: number(u.session), week: number(u.week), sessionHigh: isHigh(u.session), weekHigh: isHigh(u.week))
    // The small line is the time until the session window resets. Without one, it names the two numbers.
    if let reset = u.session?.resetsAt {
        let left = Int(reset.timeIntervalSince(now)), h = left / 3600, m = left % 3600 / 60
        b.top = "↻ " + (h > 0 ? "\(h)h \(m)m" : "\(max(m, 1))m")
    }
    return b
}

/// The small line above, "28/45" below. A template image, so the menu bar colours it,
/// except while a value is high: then that value is red and the rest is drawn in `textColor`.
func render(_ bar: Bar, textColor: NSColor = .black) -> NSImage {
    let topFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
    let topAttrs: [NSAttributedString.Key: Any] = [.font: topFont, .foregroundColor: textColor]
    func valueAttrs(_ high: Bool) -> [NSAttributedString.Key: Any] {
        [.font: valueFont, .foregroundColor: high ? NSColor.systemRed : textColor]
    }
    // The 22 pt of the menu bar are used in full: the digits stand almost on the bottom edge,
    // and the capitals of the small line end almost at the top edge. What is left is the space between the rows.
    let valueY = 0.5 + valueFont.descender
    let topY = 21.5 - topFont.capHeight + topFont.descender
    let parts: [(String, Bool)] = [(bar.session, bar.sessionHigh), ("/", false), (bar.week, bar.weekHigh)]
    let widths = parts.map { ceil(($0.0 as NSString).size(withAttributes: valueAttrs(false)).width) }
    let topWidth = ceil((bar.top as NSString).size(withAttributes: topAttrs).width)
    let size = NSSize(width: max(widths.reduce(0, +), topWidth), height: 22)
    let image = NSImage(size: size, flipped: false) { _ in
        (bar.top as NSString).draw(at: NSPoint(x: 0, y: topY), withAttributes: topAttrs)
        var x: CGFloat = 0
        for (part, w) in zip(parts, widths) {
            (part.0 as NSString).draw(at: NSPoint(x: x, y: valueY), withAttributes: valueAttrs(part.1))
            x += w
        }
        return true
    }
    image.isTemplate = !(bar.sessionHigh || bar.weekHigh)
    return image
}

// ---- status line hook -----------------------------------------------------
// Claude Code gives its rate limits only to the status line command, on stdin. So Mquota can set itself
// as that command (`Mquota --statusline`): it saves the numbers, then runs the command that was set before
// and passes its output on. Without an earlier command it prints a short line of its own.

/// Marks a status line command as this hook, wherever the app is.
let hookMarker = "/Contents/MacOS/Mquota\" --statusline"
let hookCommand = "\"\(Bundle.main.executablePath ?? CommandLine.arguments[0])\" --statusline"

enum HookError: LocalizedError {
    case badSettings, translocated
    var errorDescription: String? {
        switch self {
        case .badSettings: return "\(settingsFile.path) is not valid JSON. Mquota did not change it."
        case .translocated: return "Move Mquota to the Applications folder and open it again first."
        }
    }
}

func readJSON(_ url: URL) -> [String: Any]? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

func writeJSON(_ object: [String: Any], to url: URL, pretty: Bool = false) throws {
    var options: JSONSerialization.WritingOptions = [.withoutEscapingSlashes]
    if pretty { options.formUnion([.prettyPrinted, .sortedKeys]) }
    // A settings file that is a link (dotfiles) stays a link: the file it points to is replaced.
    try JSONSerialization.data(withJSONObject: object, options: options).write(to: url.resolvingSymlinksInPath(), options: .atomic)
}

func statusLineCommand() -> String? {
    (readJSON(settingsFile)?["statusLine"] as? [String: Any])?["command"] as? String
}

func hookInstalled() -> Bool { statusLineCommand()?.contains(hookMarker) ?? false }

/// Sets or removes the hook in settings.json. The file as it was is kept as settings.json.mquota-backup.
func setHook(_ on: Bool) throws {
    let fm = FileManager.default
    let exists = fm.fileExists(atPath: settingsFile.path)
    guard var settings = exists ? readJSON(settingsFile) : [:] else { throw HookError.badSettings }
    var line = settings["statusLine"] as? [String: Any] ?? [:]
    let current = line["command"] as? String
    let ours = current?.contains(hookMarker) ?? false
    if on {
        // A quarantined app runs from a random read-only path that is gone after it quits.
        if hookCommand.contains("/AppTranslocation/") { throw HookError.translocated }
        if current == hookCommand { return }
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        if !ours { try writeJSON(current.map { ["wrapped": $0] } ?? [:], to: hookFile) }
        line["type"] = "command"
        line["command"] = hookCommand
        settings["statusLine"] = line
    } else {
        guard ours else { return }
        if let wrapped = readJSON(hookFile)?["wrapped"] as? String {
            line["command"] = wrapped
            settings["statusLine"] = line
        } else {
            settings["statusLine"] = nil
        }
    }
    if exists {
        let source = settingsFile.resolvingSymlinksInPath()
        // The first backup is the pristine original and is never overwritten; the second one is the file before the last change.
        let original = settingsFile.appendingPathExtension("mquota-backup")
        if !fm.fileExists(atPath: original.path) { try fm.copyItem(at: source, to: original) }
        let last = settingsFile.appendingPathExtension("mquota-backup-last")
        try? fm.removeItem(at: last)
        try fm.copyItem(at: source, to: last)
    }
    try writeJSON(settings, to: settingsFile, pretty: true)
    if !on { try? fm.removeItem(at: hookFile) }
}

/// Merges one session's `rate_limits` into the cache file. Several sessions write it, and an idle one may hold
/// old numbers: per window, the later reset wins, and within the same reset the higher percentage wins.
func saveRateLimits(_ limits: [String: Any]) {
    func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
    // An exclusive lock keeps concurrent sessions from overwriting each other's merge; writeJSON itself is atomic.
    let lock = open(cacheFile.path + ".lock", O_CREAT | O_RDWR, 0o600)
    if lock >= 0 { flock(lock, LOCK_EX) }
    defer { if lock >= 0 { close(lock) } }   // closing releases the lock
    let old = readJSON(cacheFile)?["rate_limits"] as? [String: Any] ?? [:]
    var out = old
    for (key, value) in limits {
        guard let w = value as? [String: Any], let used = number(w["used_percentage"]) else { continue }
        let o = old[key] as? [String: Any]
        let reset = number(w["resets_at"]) ?? 0, oldReset = number(o?["resets_at"]) ?? 0
        if o == nil || reset > oldReset || (reset == oldReset && used >= (number(o?["used_percentage"]) ?? 0)) { out[key] = w }
    }
    try? writeJSON(["updated_at": Int(Date().timeIntervalSince1970), "rate_limits": out], to: cacheFile)
}

/// `Mquota --statusline`: the status line command itself. It must never fail loudly: Claude Code shows what it prints.
func runStatusLine() -> Never {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    let root = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] ?? [:]
    if let limits = root["rate_limits"] as? [String: Any] { saveRateLimits(limits) }
    if let wrapped = readJSON(hookFile)?["wrapped"] as? String {
        signal(SIGPIPE, SIG_IGN)   // the earlier command may quit without reading its stdin
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", wrapped]
        process.standardInput = pipe
        do { try process.run() } catch { exit(0) }
        try? pipe.fileHandleForWriting.write(contentsOf: input)
        try? pipe.fileHandleForWriting.close()
        process.waitUntilExit()
        exit(process.terminationStatus)
    }
    let model = (root["model"] as? [String: Any])?["display_name"] as? String
    let folder = ((root["workspace"] as? [String: Any])?["current_dir"] as? String).map { ($0 as NSString).lastPathComponent }
    let usage = readUsage()
    print(([model, folder].compactMap { $0 } + ["5h \(percent(usage.session))", "7d \(percent(usage.week))"]).joined(separator: " · "))
    exit(0)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let sessionItem = NSMenuItem(title: "Session (5h): –", action: nil, keyEquivalent: "")
    let weekItem = NSMenuItem(title: "Week: –", action: nil, keyEquivalent: "")
    let updatedItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    let hookItem = NSMenuItem(title: "Status Line Hook", action: #selector(toggleHook), keyEquivalent: "")

    func applicationDidFinishLaunching(_ note: Notification) {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(sessionItem)
        menu.addItem(weekItem)
        menu.addItem(updatedItem)
        menu.addItem(.separator())
        loginItem.target = self
        menu.addItem(loginItem)
        hookItem.target = self
        hookItem.toolTip = "Lets Claude Code report its usage to Mquota. Your own status line keeps working."
        menu.addItem(hookItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Mquota", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        // The app was moved since the hook was set: point the hook at where it is now.
        if hookInstalled() { try? setHook(true) }
        refresh()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)   // keeps updating while the menu is open
    }

    func refresh() {
        let usage = readUsage()
        sessionItem.title = menuLine("Session (5h)", usage.session)
        weekItem.title = menuLine("Week", usage.week)
        if let updated = usage.updated {
            let f = RelativeDateTimeFormatter()
            f.unitsStyle = .full
            updatedItem.title = Date().timeIntervalSince(updated) < 60 ? "Updated just now"
                : "Updated \(f.localizedString(for: updated, relativeTo: Date()))"
        } else {
            updatedItem.title = hookInstalled() ? "No data yet: use a Claude Code session" : "No data yet: turn on Status Line Hook"
        }
        // A red value needs a picture with its own colours, so the text follows the menu bar's light or dark look itself.
        let dark = item.button?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        item.button?.image = render(bar(usage), textColor: dark ? .white : .black)
        item.button?.setAccessibilityLabel("Claude Code usage: \(sessionItem.title), \(weekItem.title)")
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        hookItem.state = hookInstalled() ? .on : .off
        refresh()
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSLog("Mquota: launch at login: \(error.localizedDescription)")
        }
    }

    @objc func toggleHook() {
        do {
            try setHook(!hookInstalled())
        } catch {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Status line hook not changed"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}

// `Mquota --statusline` is what Claude Code runs as its status line command once the hook is set.
if CommandLine.arguments.contains("--statusline") { runStatusLine() }

// `Mquota --hook on|off|status` sets, removes or reports the status line hook without opening the menu.
if let i = CommandLine.arguments.firstIndex(of: "--hook") {
    do {
        switch CommandLine.arguments.dropFirst(i + 1).first {
        case "on": try setHook(true)
        case "off": try setHook(false)
        default: break
        }
    } catch {
        print("error: \(error.localizedDescription)")
        exit(1)
    }
    print("status line hook: \(hookInstalled() ? "on" : "off")")
    exit(0)
}

// `Mquota --login on|off` sets launch at login without opening the menu.
if let i = CommandLine.arguments.firstIndex(of: "--login") {
    let on = CommandLine.arguments.dropFirst(i + 1).first != "off"
    do {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    } catch {
        print("error: \(error.localizedDescription)")
    }
    print("launch at login: \(SMAppService.mainApp.status == .enabled ? "enabled" : "not enabled (status \(SMAppService.mainApp.status.rawValue))")")
    exit(SMAppService.mainApp.status == .enabled ? 0 : 1)
}

// `Mquota --dump [file.png]` prints one reading and optionally saves the menu bar picture; used to check a build.
if CommandLine.arguments.contains("--dump") {
    let usage = readUsage()
    print(menuLine("Session (5h)", usage.session))
    print(menuLine("Week", usage.week))
    if let path = CommandLine.arguments.last, path.hasSuffix(".png") {
        let image = render(bar(usage))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 4), pixelsHigh: Int(image.size.height * 4),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: image.size).fill()
        image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.current = nil
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
