import AppKit
import ApplicationServices
import FridayUI

final class Computer: @unchecked Sendable {
    static let shared = Computer()

    private let lock = NSLock()
    private var elements: [String: AXUIElement] = [:]
    private var captureFrame = CGDisplayBounds(CGMainDisplayID())
    private var shells: [Process] = []

    static var isTrusted: Bool { AXIsProcessTrusted() }

    func setCaptureFrame(_ frame: CGRect) {
        lock.lock()
        captureFrame = frame
        lock.unlock()
    }

    private func screenPoint(x: Double, y: Double) -> CGPoint {
        lock.lock()
        let frame = captureFrame
        lock.unlock()
        return CGPoint(x: frame.minX + x / 1000 * frame.width, y: frame.minY + y / 1000 * frame.height)
    }

    func openApp(_ name: String) -> JSON {
        let wanted = Computer.squashed(name)
        guard !wanted.isEmpty else { return ["error": "Name the app to open."] }
        let matches = Computer.installedApps().filter { Computer.squashed($0.deletingPathExtension().lastPathComponent).contains(wanted) }
        let exact = matches.filter { Computer.squashed($0.deletingPathExtension().lastPathComponent) == wanted }
        let picked: [URL]
        if exact.count == 1 {
            picked = exact
        } else if matches.count <= 1 {
            picked = matches
        } else {
            let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.standardizedFileURL.path })
            picked = matches.filter { running.contains($0.standardizedFileURL.path) }
        }
        guard picked.count == 1 || matches.isEmpty else {
            return ["note": "Several installed apps match \"\(name)\"; nothing was opened. Call open_app again with the full name of the one meant.",
                    "matches": matches.map { $0.deletingPathExtension().lastPathComponent }]
        }
        let target = picked.first?.path ?? name
        let result = run(executable: "/usr/bin/open", arguments: ["-a", target], timeout: 15)
        guard result.status == 0 else { return ["error": "No installed app matches \"\(name)\"."] }
        return ["ok": true, "opened": (target as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")]
    }

    private static func squashed(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func installedApps() -> [URL] {
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        return folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { $0.hasSuffix(".app") }
                .map { URL(fileURLWithPath: folder).appendingPathComponent($0) }
        }
    }

    /// Opens a link in a new tab of the Chrome window that has a tab mentioning `account`
    /// (Gmail titles carry the address), so the right Google profile gets it; else the front window.
    func openInChrome(_ link: String, windowMentioning account: String) -> JSON {
        let script = """
            on run argv
                set wanted to item 1 of argv
                set link to item 2 of argv
                set found to "no"
                tell application "Google Chrome"
                    if (count of windows) = 0 then make new window
                    set chosen to window 1
                    repeat with w in windows
                        if found is "no" then
                            repeat with t in tabs of w
                                if (title of t) contains wanted then
                                    set chosen to w
                                    set found to "yes"
                                    exit repeat
                                end if
                            end repeat
                        end if
                    end repeat
                    tell chosen to make new tab with properties {URL:link}
                    set index of chosen to 1
                    activate
                end tell
                return found
            end run
            """
        let result = run(executable: "/usr/bin/osascript", arguments: ["-e", script, account, link], timeout: 15)
        guard result.status == 0 else { return ["error": "Could not open Chrome: \(Computer.oneLine(result.output))"] }
        return result.output.contains("yes")
            ? ["ok": true, "opened": "new tab in the Chrome window that has \(account) open"]
            : ["ok": true, "opened": "new tab in the front Chrome window",
               "note": "No Chrome tab mentions \(account), so check the account at the top right of the form. If Google shows an account chooser or the wrong account, stop and tell the user."]
    }

    func openURL(_ address: String) -> JSON {
        guard let url = URL(string: address), NSWorkspace.shared.open(url) else {
            return ["error": "Could not open \(address)"]
        }
        return ["ok": true]
    }

    func uiSummary(limit: Int = 35) -> String {
        guard Computer.isTrusted, let app = focusedApp(), let window = windows(of: app).first else { return "" }
        lock.lock()
        let frame = captureFrame
        lock.unlock()
        guard frame.width > 0, frame.height > 0 else { return "" }
        let wantedRoles: Set<String> = [
            "AXButton", "AXTextField", "AXTextArea", "AXSearchField", "AXComboBox",
            "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXLink", "AXTab", "AXRow",
        ]
        var lines: [String] = []
        var queue: [AXUIElement] = [window]
        var head = 0
        while head < queue.count, head < 450, lines.count < limit {
            let node = queue[head]
            head += 1
            if let role = attribute(node, kAXRoleAttribute) as? String, wantedRoles.contains(role),
               let pt = center(of: node) {
                let nx = Int(((pt.x - frame.minX) / frame.width * 1000).rounded())
                let ny = Int(((pt.y - frame.minY) / frame.height * 1000).rounded())
                if nx >= 0, nx <= 1000, ny >= 0, ny <= 1000 {
                    let title = (attribute(node, kAXTitleAttribute) as? String) ?? ""
                    let desc = (attribute(node, kAXDescriptionAttribute) as? String) ?? ""
                    let secondary = desc.isEmpty ? ((attribute(node, kAXPlaceholderValueAttribute) as? String) ?? "") : desc
                    let text = Computer.label(title: title, description: secondary)
                    if !text.isEmpty {
                        let shortRole = role.hasPrefix("AX") ? String(role.dropFirst(2)) : role
                        lines.append("- \(shortRole) \"\(String(text.prefix(50)))\" at (\(nx), \(ny))")
                    }
                }
            }
            if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.prefix(80))
            }
        }
        guard !lines.isEmpty else { return "" }
        let appName = app.localizedName ?? "front app"
        return "Interactive UI in \(appName) (0-1000 coords for click):\n" + lines.joined(separator: "\n")
    }

    private func runningApp(named wanted: String) -> NSRunningApplication? {
        let matches = { (candidate: String?) in candidate?.localizedCaseInsensitiveContains(wanted) == true }
        let candidates = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                && (matches($0.localizedName) || matches($0.bundleURL?.deletingPathExtension().lastPathComponent) || matches($0.bundleIdentifier))
        }
        guard candidates.count > 1 else { return candidates.first }
        return candidates.first { !windows(of: $0).isEmpty } ?? candidates.first
    }

    private func windows(of app: NSRunningApplication) -> [AXUIElement] {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.5)
        return ((attribute(element, kAXWindowsAttribute) as? [AXUIElement]) ?? []).filter {
            [kAXStandardWindowSubrole, kAXDialogSubrole].contains((attribute($0, kAXSubroleAttribute) as? String) ?? "")
        }
    }

    private func focusedApp() -> NSRunningApplication? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &value) == .success,
              let value else { return NSWorkspace.shared.frontmostApplication }
        var pid: pid_t = 0
        AXUIElementGetPid(value as! AXUIElement, &pid)
        return NSRunningApplication(processIdentifier: pid)
    }

    private func keyboardResult() -> JSON {
        ["ok": true, "received_by": focusedApp()?.localizedName ?? "unknown"]
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    private static func label(title: String, description: String) -> String {
        if title.isEmpty || description.contains(title) { return description }
        if description.isEmpty || title.contains(description) { return title }
        return "\(title) / \(description)"
    }

    func click(x: Double, y: Double, right: Bool, double: Bool) -> JSON {
        let point = screenPoint(x: x, y: y)
        let target = describeElement(at: point)
        click(at: point, right: right, double: double)
        return ["ok": true, "clicked": target, "at_screen": Screen.number(of: point) ?? 1]
    }

    func move(x: Double, y: Double) -> JSON {
        glide(to: screenPoint(x: x, y: y), source: CGEventSource(stateID: .hidSystemState))
        return ["ok": true]
    }

    func drag(fromX: Double, fromY: Double, toX: Double, toY: Double) -> JSON {
        let source = CGEventSource(stateID: .hidSystemState)
        let start = screenPoint(x: fromX, y: fromY), end = screenPoint(x: toX, y: toY)
        let post = { (type: CGEventType, point: CGPoint) in
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        glide(to: start, source: source)
        post(.leftMouseDown, start)
        usleep(120_000)
        for step in 1...24 {
            let t = Double(step) / 24
            post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
            usleep(12_000)
        }
        usleep(80_000)
        post(.leftMouseUp, end)
        return ["ok": true]
    }

    func scroll(x: Double, y: Double, pages: Double, to edge: String, horizontal: Bool) -> JSON {
        let source = CGEventSource(stateID: .hidSystemState)
        let point = screenPoint(x: x, y: y)
        glide(to: point, source: source)
        usleep(150_000)
        lock.lock()
        let frame = captureFrame
        lock.unlock()
        let total: Double
        switch edge.lowercased() {
        case "top", "start", "left": total = -200_000
        case "bottom", "end", "right": total = 200_000
        case "": total = pages * (horizontal ? frame.width : frame.height) * 0.8
        default: return ["error": "to must be top or bottom"]
        }
        guard total != 0 else { return ["error": "Pass pages or to"] }
        let step = abs(total) > 20_000 ? 2000.0 : 100.0
        var left = abs(total)
        while left > 0 {
            let delta = Int32((total < 0 ? 1 : -1) * min(step, left))
            let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                wheel1: horizontal ? 0 : delta, wheel2: horizontal ? delta : 0, wheel3: 0)
            event?.location = point
            event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event?.post(tap: .cghidEventTap)
            left -= step
            usleep(8000)
        }
        return ["ok": true, "at_screen": Screen.number(of: point) ?? 1, "scrolled_over": describeElement(at: point)]
    }

    func describeElement(at point: CGPoint) -> String {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found) == .success,
              var element = found else { return "unknown" }
        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid) == .success, pid == getpid() {
            let raw = attribute(element, kAXWindowAttribute)
            let window = (raw != nil && CFGetTypeID(raw!) == AXUIElementGetTypeID()) ? (raw as! AXUIElement) : element
            let subrole = (attribute(window, kAXSubroleAttribute) as? String) ?? ""
            if ![kAXStandardWindowSubrole, kAXDialogSubrole].contains(subrole) {
                return "one of Friday's own overlays"
            }
        }
        var role = ""
        var label = ""
        for _ in 0..<7 {
            role = ((attribute(element, kAXRoleAttribute) as? String) ?? "").replacingOccurrences(of: "AX", with: "")
            label = Computer.label(title: Computer.oneLine((attribute(element, kAXTitleAttribute) as? String) ?? ""),
                                   description: Computer.oneLine((attribute(element, kAXDescriptionAttribute) as? String) ?? ""))
            guard label.isEmpty, let parent = attribute(element, kAXParentAttribute) else { break }
            element = parent as! AXUIElement
        }
        let owner = NSRunningApplication(processIdentifier: pid)?.localizedName.map { " in \($0)" } ?? ""
        return (label.isEmpty ? role : "\(role) \"\(label.prefix(60))\"") + owner
    }

    func front() -> String {
        let app = focusedApp()?.localizedName ?? "unknown"
        let field = focusedField()
        return field == "no focused field" ? app : "\(app), focus on \(field.components(separatedBy: " now ending").first ?? field)"
    }

    func listOpen() -> JSON {
        let displays = Screen.displays()
        let front = focusedApp()?.processIdentifier
        var apps: [String] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular || app.processIdentifier == getpid() {
            let windows = windowList(app, screens: displays.count > 1)
            if app.processIdentifier == getpid(), windows.isEmpty { continue }
            var line = app.localizedName ?? "?"
            var notes: [String] = []
            if app.processIdentifier == front { notes.append("frontmost") }
            if app.isHidden { notes.append("hidden") }
            if !notes.isEmpty { line += " (\(notes.joined(separator: ", ")))" }
            line += windows.isEmpty ? ": no windows on this desktop" : ": " + windows.joined(separator: "; ")
            apps.append(line)
        }
        return ["screens": displays.map(\.summary), "screen_in_view": Screen.shownNumber, "apps": apps]
    }

    private func windowList(_ app: NSRunningApplication, screens: Bool) -> [String] {
        guard Computer.isTrusted else { return [] }
        return windows(of: app).prefix(12).map { window in
            var text = "\"\(Computer.oneLine((attribute(window, kAXTitleAttribute) as? String) ?? "").prefix(70))\""
            if (attribute(window, kAXMinimizedAttribute) as? Bool) == true {
                text += " minimized"
            } else if screens, let center = center(of: window), let number = Screen.number(of: center) {
                text += " on screen \(number)"
            }
            return text
        }
    }

    func listTabs() -> JSON {
        var result: JSON = [:]
        if runningApp(named: "Google Chrome") != nil { result["chrome_tabs"] = chromeTabs() }
        if runningApp(named: "Safari") != nil { result["safari_tabs"] = safariTabs() }
        return result.isEmpty ? ["note": "Neither Safari nor Google Chrome is running."] : result
    }

    private static func tabLine(_ line: Substring, id: (String) -> String) -> String {
        let fields = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard fields.count == 4 else { return String(line.prefix(200)) }
        return "tab \(id(fields[0]))\(fields[1] == "true" ? " (active in its window)" : ""): \(fields[2].prefix(80)) | \(fields[3].prefix(100))"
    }

    private func safariTabs() -> [String] {
        let script = """
            set sep to character id 9
            set out to ""
            tell application "Safari"
                repeat with w in windows
                    try
                        set wid to id of w
                        set a to index of current tab of w
                        set titles to name of every tab of w
                        set urls to URL of every tab of w
                        repeat with i from 1 to count of titles
                            set out to out & wid & "." & i & sep & (i = a) & sep & (item i of titles as text) & sep & (item i of urls as text) & linefeed
                        end repeat
                    end try
                end repeat
            end tell
            return out
            """
        let result = run(executable: "/usr/bin/osascript", arguments: ["-e", script], timeout: 10)
        guard result.status == 0 else { return ["Could not read Safari tabs: \(Computer.oneLine(result.output))"] }
        let lines = result.output.split(whereSeparator: \.isNewline).prefix(250).map { Computer.tabLine($0) { "s" + $0 } }
        return lines.isEmpty ? ["(no tabs)"] : lines
    }

    private func chromeTabs() -> [String] {
        let script = """
            set sep to character id 9
            set out to ""
            tell application "Google Chrome"
                repeat with w in windows
                    set a to active tab index of w
                    set ids to id of every tab of w
                    set titles to title of every tab of w
                    set urls to URL of every tab of w
                    repeat with i from 1 to count of ids
                        set out to out & (item i of ids) & sep & (i = a) & sep & (item i of titles) & sep & (item i of urls) & linefeed
                    end repeat
                end repeat
            end tell
            return out
            """
        let result = run(executable: "/usr/bin/osascript", arguments: ["-e", script], timeout: 10)
        let lines = result.output.split(whereSeparator: \.isNewline).prefix(250).map { Computer.tabLine($0) { $0 } }
        if result.status == 0 && !lines.isEmpty { return lines }
        let fallback = accessibilityTabs()
        if !fallback.isEmpty { return fallback }
        return [result.status == 0 ? "(no tabs)" : "Could not read Chrome tabs: \(Computer.oneLine(result.output))"]
    }

    private func accessibilityTabs() -> [String] {
        guard Computer.isTrusted, let chrome = runningApp(named: "Google Chrome") else { return [] }
        var lines: [String] = []
        var found: [String: AXUIElement] = [:]
        for window in windows(of: chrome) {
            var queue = [window]
            var head = 0
            while head < queue.count && head < 3000 && found.count < 250 {
                let element = queue[head]
                head += 1
                let role = (attribute(element, kAXRoleAttribute) as? String) ?? ""
                if role == "AXWebArea" { continue }
                if role == "AXRadioButton" || role == "AXTab" {
                    let reference = "t\(found.count + 1)"
                    found[reference] = element
                    let active = (attribute(element, kAXValueAttribute) as? NSNumber)?.intValue == 1
                    let title = Computer.oneLine((attribute(element, kAXTitleAttribute) as? String) ?? "")
                    lines.append("tab \(reference)\(active ? " (active in its window)" : ""): \(title.prefix(80))")
                    continue
                }
                queue += (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
            }
        }
        lock.lock()
        elements.merge(found) { $1 }
        lock.unlock()
        return lines
    }

    func switchTab(_ id: String) -> JSON {
        if id.hasPrefix("t") {
            guard let tab = element(id) else { return ["error": "Unknown tab id; call list_tabs again"] }
            guard AXUIElementPerformAction(tab, kAXPressAction as CFString) == .success else { return ["error": "Could not press that tab"] }
            if let window = attribute(tab, kAXWindowAttribute) { AXUIElementPerformAction(window as! AXUIElement, kAXRaiseAction as CFString) }
            runningApp(named: "Google Chrome")?.activate()
            return ["ok": true]
        }
        if id.hasPrefix("s") { return switchSafariTab(String(id.dropFirst())) }
        let script = """
            on run argv
                set wanted to item 1 of argv
                tell application "Google Chrome"
                    repeat with w in windows
                        set ids to id of every tab of w
                        repeat with i from 1 to count of ids
                            if ((item i of ids) as text) is wanted then
                                set active tab index of w to i
                                set index of w to 1
                                activate
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end tell
                return "missing"
            end run
            """
        let result = run(executable: "/usr/bin/osascript", arguments: ["-e", script, id], timeout: 10)
        let output = Computer.oneLine(result.output)
        if result.status == 0 && output == "ok" { return ["ok": true] }
        return ["error": output == "missing" ? "No Chrome tab \(id); call list_tabs again" : output]
    }

    private func switchSafariTab(_ id: String) -> JSON {
        let parts = id.split(separator: ".")
        guard parts.count == 2, let window = Int(parts[0]), let tab = Int(parts[1]) else { return ["error": "Unknown tab id; call list_tabs again"] }
        let script = """
            on run argv
                tell application "Safari"
                    set w to window id ((item 1 of argv) as integer)
                    set current tab of w to tab ((item 2 of argv) as integer) of w
                    set index of w to 1
                    activate
                end tell
                return "ok"
            end run
            """
        let result = run(executable: "/usr/bin/osascript", arguments: ["-e", script, "\(window)", "\(tab)"], timeout: 10)
        let output = Computer.oneLine(result.output)
        return result.status == 0 && output == "ok" ? ["ok": true] : ["error": "No Safari tab s\(id); call list_tabs again (\(output))"]
    }

    func typeText(_ text: String) -> JSON {
        let source = CGEventSource(stateID: .privateState)
        for character in text {
            switch character {
            case "\n": tap(key: 36, flags: [], source: source)
            case "\t": tap(key: 48, flags: [], source: source)
            default:
                let units = Array(String(character).utf16)
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    event?.flags = []
                    event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    event?.post(tap: .cghidEventTap)
                }
            }
            usleep(4000)
        }
        usleep(80_000)
        var result = keyboardResult()
        let empty = " now ending \"\""
        let hasVisibleText = text.contains { !$0.isNewline }
        var field = focusedField()
        if hasVisibleText {
            for _ in 0..<5 where field.hasSuffix(empty) {
                usleep(120_000)
                field = focusedField()
            }
        }
        result["typed_into"] = field.hasSuffix(empty) ? String(field.dropLast(empty.count)) + ", which does not report its text: look at the screen" : field
        return result
    }

    private func focusedField() -> String {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        guard let focused = attribute(system, kAXFocusedUIElementAttribute) else { return "no focused field" }
        let element = focused as! AXUIElement
        let role = ((attribute(element, kAXRoleAttribute) as? String) ?? "").replacingOccurrences(of: "AX", with: "")
        var label = Computer.label(title: Computer.oneLine((attribute(element, kAXTitleAttribute) as? String) ?? ""),
                                   description: Computer.oneLine((attribute(element, kAXDescriptionAttribute) as? String) ?? ""))
        if label.isEmpty { label = Computer.oneLine((attribute(element, kAXPlaceholderValueAttribute) as? String) ?? "") }
        var text = role + (label.isEmpty ? "" : " \"\(label.prefix(60))\"")
        let secure = (attribute(element, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
        if !secure, let value = attribute(element, kAXValueAttribute) as? String {
            text += " now ending \"\(Computer.oneLine(String(value.suffix(80))))\""
        }
        return text
    }

    func pressKeys(_ combination: String) -> JSON {
        var flags: CGEventFlags = []
        var key: CGKeyCode?
        for part in combination.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "cmd", "command", "meta": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default:
                guard let code = Computer.keyCodes[part] else { return ["error": "Unknown key '\(part)'"] }
                key = code
            }
        }
        guard let key else { return ["error": "No key in '\(combination)'"] }
        tap(key: key, flags: flags, source: CGEventSource(stateID: .hidSystemState))
        return keyboardResult()
    }

    func shell(_ command: String, timeout: TimeInterval = 60) -> JSON {
        let result = run(executable: "/bin/zsh", arguments: ["-lc", command], timeout: timeout)
        return ["exit_code": Int(result.status), "output": String(result.output.suffix(6000))]
    }

    func stopShells() {
        lock.lock()
        let active = shells
        shells = []
        lock.unlock()
        active.forEach { $0.terminate() }
    }

    func finderSelection() -> [String]? {
        let script = """
            set out to ""
            tell application "Finder" to set picked to selection as alias list
            repeat with f in picked
                set out to out & POSIX path of f & linefeed
            end repeat
            return out
            """
        let result = run(executable: "/usr/bin/osascript", arguments: ["-e", script], timeout: 10)
        guard result.status == 0 else {
            Log.write("computer: Finder selection failed: \(Computer.oneLine(result.output))")
            return nil
        }
        return result.output.split(whereSeparator: \.isNewline).map(String.init)
    }

    private func run(executable: String, arguments: [String], timeout: TimeInterval) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        lock.lock()
        shells.append(process)
        lock.unlock()
        let deadline = DispatchWorkItem { process.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        lock.lock()
        shells.removeAll { $0 === process }
        lock.unlock()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    private func element(_ reference: String) -> AXUIElement? {
        lock.lock()
        defer { lock.unlock() }
        return elements[reference]
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func center(of element: AXUIElement) -> CGPoint? {
        guard let positionValue = attribute(element, kAXPositionAttribute), let sizeValue = attribute(element, kAXSizeAttribute) else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
    }

    private func glide(to target: CGPoint, source: CGEventSource?) {
        CursorHalo.glide(from: CGEvent(source: nil)?.location ?? target, to: target) { point in
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
    }

    private func click(at point: CGPoint, right: Bool, double: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        let button: CGMouseButton = right ? .right : .left
        glide(to: point, source: source)
        usleep(70_000)
        CursorHalo.press(at: point)
        for press in 1...(double ? 2 : 1) {
            for type in [right ? CGEventType.rightMouseDown : .leftMouseDown, right ? .rightMouseUp : .leftMouseUp] {
                let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(press))
                event?.post(tap: .cghidEventTap)
                usleep(45_000)
            }
            usleep(40_000)
        }
    }

    private func tap(key: CGKeyCode, flags: CGEventFlags, source: CGEventSource?) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
            if down { usleep(10_000) }
        }
        if !flags.isEmpty, let clear = CGEvent(source: source) {
            usleep(20_000)
            clear.type = .flagsChanged
            clear.flags = []
            clear.post(tap: .cghidEventTap)
        }
    }

    private static let keyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111,
    ]

    @MainActor
    static func selftest() async -> Bool {
        let computer = Computer.shared
        let previous = NSWorkspace.shared.frontmostApplication
        defer { previous?.activate() }
        func run(_ work: @escaping () -> JSON) async -> JSON {
            await withCheckedContinuation { c in DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: work()) } }
        }

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Friday keyboard selftest"
        window.isReleasedWhenClosed = false
        let field = NSTextField(frame: CGRect(x: 16, y: 24, width: 288, height: 24))
        field.stringValue = "old text"
        window.contentView?.addSubview(field)
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
        try? await Task.sleep(for: .milliseconds(200))

        _ = await run { computer.pressKeys("command+a") }
        try? await Task.sleep(for: .milliseconds(100))
        let cmdAfterSelect = CGEventSource.flagsState(.hidSystemState).contains(.maskCommand)
        _ = await run { computer.typeText("Hello World") }
        try? await Task.sleep(for: .milliseconds(150))
        let fieldText = field.stringValue
        window.orderOut(nil)
        window.close()
        previous?.activate()
        try? await Task.sleep(for: .milliseconds(250))

        let openRes = await run { computer.pressKeys("command+space") }
        try? await Task.sleep(for: .milliseconds(450))
        let spotFront = computer.front()
        let cmdAfterSpot = CGEventSource.flagsState(.hidSystemState).contains(.maskCommand)
        let spotOpened = spotFront.contains("Spotlight")
        var received = "", typedInto = "", spotAfter = ""
        var cmdAfterType = false
        if spotOpened {
            let typeRes = await run { computer.typeText("Chrome") }
            try? await Task.sleep(for: .milliseconds(200))
            spotAfter = computer.front()
            cmdAfterType = CGEventSource.flagsState(.hidSystemState).contains(.maskCommand)
            received = (typeRes["received_by"] as? String) ?? ""
            typedInto = (typeRes["typed_into"] as? String) ?? ""
            _ = await run { computer.pressKeys("escape") }
            try? await Task.sleep(for: .milliseconds(150))
        }

        print("keyboard: field=\"\(fieldText)\" cmdAfterSelect=\(cmdAfterSelect)")
        print("keyboard: spotlight open=\(openRes["received_by"] ?? "") front=\"\(spotFront)\" opened=\(spotOpened) cmdAfterSpot=\(cmdAfterSpot)")
        print("keyboard: spotlight type received_by=\"\(received)\" typed_into=\"\(typedInto)\" after=\"\(spotAfter)\" cmdAfterType=\(cmdAfterType)")
        return !cmdAfterSelect && fieldText == "Hello World" && spotOpened && !cmdAfterSpot && !cmdAfterType
            && received != "Tips" && !spotAfter.contains("Tips")
            && (spotAfter.contains("Spotlight") || received == "Siri")
            && (typedInto.contains("Chrome") || spotAfter.contains("Chrome"))
    }
}
