import AppKit
import FridayUI
import IOKit.pwr_mgt
import ScreenCaptureKit

enum Screen {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    static var displayKeptAwake: Bool {
        var status: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess,
              let assertions = status?.takeRetainedValue() as? [String: NSNumber] else { return false }
        return (assertions[kIOPMAssertionTypePreventUserIdleDisplaySleep]?.intValue ?? 0) > 0
    }

    private static func displayKeptAwake(by app: NSRunningApplication) -> Bool {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess,
              let byPID = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return displayKeptAwake
        }
        let appPID = app.processIdentifier
        let appBundle = app.bundleIdentifier
        let appPath = app.bundleURL?.path
        let isSafari = appBundle == "com.apple.Safari"

        for (pidNum, list) in byPID {
            let hasDisplaySleep = list.contains {
                let type = $0[kIOPMAssertionTypeKey as String] as? String
                return type == kIOPMAssertionTypePreventUserIdleDisplaySleep as String || type == kIOPMAssertionTypeNoDisplaySleep as String
            }
            guard hasDisplaySleep else { continue }
            let pid = pidNum.int32Value
            if pid == appPID { return true }
            if let appBundle, NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == appBundle {
                return true
            }
            if let appPath {
                var buf = [CChar](repeating: 0, count: 4096)
                if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 {
                    let path = String(cString: buf)
                    if path.hasPrefix(appPath) { return true }
                    if isSafari && (path.contains("WebKit") || path.contains("Safari")) { return true }
                }
            }
        }
        return false
    }

    struct FullScreenState: Equatable {
        let apps: Set<String>
        let video: Set<String>
    }

    static func fullScreenState() -> FullScreenState {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return FullScreenState(apps: [], video: []) }
        let primaryMaxY = screens.first?.frame.maxY ?? 0
        let screenEntries: [(id: String, cgFrame: CGRect, safeTop: CGFloat)] = screens.map { s in
            let cgFrame = CGRect(
                x: s.frame.minX,
                y: primaryMaxY - s.frame.maxY,
                width: s.frame.width,
                height: s.frame.height
            )
            return (FridayScreen.identifier(for: s), cgFrame, s.safeAreaInsets.top)
        }

        let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let myPID = getpid()

        var screensWithMenuBar: Set<String> = []
        var layer0ByPID: [pid_t: [CGRect]] = [:]

        for info in windows {
            let layer = info[kCGWindowLayer as String] as? Int ?? -1
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            if layer == 24, (info[kCGWindowOwnerName as String] as? String) == "Window Server",
               bounds.height > 10, bounds.height <= 60, bounds.width >= 200 {
                let probe = CGPoint(x: bounds.midX, y: bounds.midY)
                if let match = screenEntries.first(where: { $0.cgFrame.contains(probe) }) {
                    screensWithMenuBar.insert(match.id)
                }
                continue
            }
            guard layer == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != myPID,
                  bounds.width >= 200, bounds.height >= 200 else { continue }
            layer0ByPID[pid, default: []].append(bounds)
        }

        var appScreens: Set<String> = []
        var videoScreens: Set<String> = []
        let axTrusted = AXIsProcessTrusted()

        for (pid, cgBoundsList) in layer0ByPID {
            var determinedByAX = false
            let runningApp = NSRunningApplication(processIdentifier: pid)
            if axTrusted {
                let app = AXUIElementCreateApplication(pid)
                var rawWindows: CFTypeRef?
                var elements: [AXUIElement] = []
                if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &rawWindows) == .success,
                   let arr = rawWindows as? [AXUIElement], !arr.isEmpty {
                    elements = arr
                } else {
                    var focused: CFTypeRef?
                    if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused) == .success,
                       let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
                        elements = [focused as! AXUIElement]
                    }
                }
                for element in elements {
                    var fullScreen: CFTypeRef?
                    guard AXUIElementCopyAttributeValue(element, "AXFullScreen" as CFString, &fullScreen) == .success,
                          let isFS = fullScreen as? Bool else { continue }
                    determinedByAX = true
                    guard isFS, let frame = axFrame(element), frame.width >= 200, frame.height >= 200 else { continue }
                    let onScreen = cgBoundsList.contains {
                        abs($0.minX - frame.minX) <= 4 && abs($0.minY - frame.minY) <= 4
                            && abs($0.width - frame.width) <= 4 && abs($0.height - frame.height) <= 4
                    }
                    guard onScreen else { continue }
                    let probe = CGPoint(x: frame.midX, y: frame.midY)
                    if let match = screenEntries.first(where: { $0.cgFrame.contains(probe) }) {
                        appScreens.insert(match.id)
                        if let runningApp, displayKeptAwake(by: runningApp) {
                            if let page = webArea(in: element) {
                                if let area = axFrame(page), area.width >= frame.width - 2 && area.height >= frame.height - 2 {
                                    videoScreens.insert(match.id)
                                }
                            } else {
                                videoScreens.insert(match.id)
                            }
                        }
                    }
                }
            }

            if !determinedByAX {
                for bounds in cgBoundsList {
                    let probe = CGPoint(x: bounds.midX, y: bounds.midY)
                    guard let match = screenEntries.first(where: { $0.cgFrame.contains(probe) }),
                          !screensWithMenuBar.contains(match.id) else { continue }
                    let maxAllowedTopInset = max(match.safeTop, 2) + 2
                    if bounds.width >= match.cgFrame.width - 2 && bounds.height >= match.cgFrame.height - maxAllowedTopInset {
                        appScreens.insert(match.id)
                        if let runningApp, displayKeptAwake(by: runningApp) {
                            videoScreens.insert(match.id)
                        }
                    }
                }
            }
        }

        return FullScreenState(apps: appScreens, video: videoScreens)
    }

    static func fullScreenVideo(on screen: NSScreen) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid() else { return false }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        var window: CFTypeRef?
        var fullScreen: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
        let element = window as! AXUIElement
        guard AXUIElementCopyAttributeValue(element, "AXFullScreen" as CFString, &fullScreen) == .success,
              fullScreen as? Bool == true,
              let frame = axFrame(element) else { return false }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        guard screen.frame.contains(CGPoint(x: frame.minX + 1, y: top - frame.minY - 1)),
              displayKeptAwake(by: front) else { return false }
        guard let page = webArea(in: element) else { return true }
        guard let area = axFrame(page) else { return false }
        return area.width >= frame.width - 2 && area.height >= frame.height - 2
    }

    private static func webArea(in window: AXUIElement) -> AXUIElement? {
        var queue = [window]
        var index = 0
        while index < queue.count, index < 300 {
            let node = queue[index]
            index += 1
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(node, kAXRoleAttribute as CFString, &role)
            if role as? String == "AXWebArea" { return node }
            var children: CFTypeRef?
            AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &children)
            if let children = children as? [AXUIElement] { queue.append(contentsOf: children.prefix(60)) }
        }
        return nil
    }

    private static func axFrame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?
        var size: CFTypeRef?
        var corner = CGPoint.zero
        var extent = CGSize.zero
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &corner),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: corner, size: extent)
    }

    static func capture(maxWidth: Double = 1440, quality: Double = 0.6, displayID: CGDirectDisplayID? = nil) async throws -> Data {
        if let file = Env.screen, let picture = try? Data(contentsOf: URL(fileURLWithPath: file)) { return picture }
        guard hasPermission else { throw FridayError("Screen Recording is not granted") }
        return try await queue.next {
            try await withDeadline(seconds: 6) {
                let image = try await shotWithDisplay(maxWidth: maxWidth, cursor: true, displayID: displayID).image
                guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
                    throw FridayError("Could not encode the screen capture")
                }
                return jpeg
            }
        }
    }

    static func captureImage(maxWidth: Double = 1440, displayID: CGDirectDisplayID? = nil) async throws -> (image: CGImage, displayID: CGDirectDisplayID, frame: CGRect) {
        if let file = Env.screen,
           let picture = try? Data(contentsOf: URL(fileURLWithPath: file)),
           let image = NSBitmapImageRep(data: picture)?.cgImage {
            let target = displayID ?? shownDisplay()
            let frame = displays().first(where: { $0.id == target })?.frame ?? CGRect(x: 0, y: 0, width: image.width, height: image.height)
            return (image, target, frame)
        }
        guard hasPermission else { throw FridayError("Screen Recording is not granted") }
        return try await queue.next { try await withDeadline(seconds: 6) { try await shotWithDisplay(maxWidth: maxWidth, cursor: true, displayID: displayID) } }
    }

    static func settle(limit: TimeInterval = 1.2) async {
        guard hasPermission else {
            try? await Task.sleep(nanoseconds: 350_000_000)
            return
        }
        let started = Date()
        var previous: [UInt8]?
        try? await Task.sleep(nanoseconds: 150_000_000)
        while Date().timeIntervalSince(started) < limit {
            guard let pixels = try? await queue.next({ try await withDeadline(seconds: 2) { try await thumbnail() } }) else { return }
            if let previous, changed(previous, pixels) < 0.002 { return }
            previous = pixels
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    static func fingerprint() async -> [UInt8]? {
        guard hasPermission else { return nil }
        return try? await queue.next { try await withDeadline(seconds: 2) { try await thumbnail() } }
    }

    static func differs(_ a: [UInt8], _ b: [UInt8]) -> Bool { changed(a, b) >= 0.002 }

    private static func changed(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        return Double(zip(a, b).count { abs(Int($0) - Int($1)) > 24 }) / Double(a.count)
    }

    private static func thumbnail() async throws -> [UInt8] {
        let image = try await shotWithDisplay(maxWidth: 240, cursor: false).image
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard drawn else { throw FridayError("Could not read the screen thumbnail") }
        return pixels
    }

    private static let queue = SerialQueue()
    private static let lock = NSLock()
    private static var pinned: (display: CGDirectDisplayID, pointerDisplay: CGDirectDisplayID)?

    struct Display {
        let id: CGDirectDisplayID
        let number: Int
        let frame: CGRect
        let summary: String
    }

    static func displays() -> [Display] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &ids, &count)
        let sorted = ids.prefix(Int(count)).sorted { CGDisplayBounds($0).minX < CGDisplayBounds($1).minX }
        let mainID = CGMainDisplayID()
        let main = CGDisplayBounds(mainID)
        return sorted.enumerated().map { index, id in
            let frame = CGDisplayBounds(id)
            let dx = frame.midX - main.midX
            let dy = frame.midY - main.midY
            let place: String
            if id == mainID {
                place = "main"
            } else if abs(dx) >= abs(dy) {
                place = dx < 0 ? "left of the main one" : "right of the main one"
            } else {
                place = dy < 0 ? "above the main one" : "below the main one"
            }
            let kind = CGDisplayIsBuiltin(id) != 0 ? "built-in" : "external"
            return Display(id: id, number: index + 1, frame: frame, summary: "screen \(index + 1): \(kind), \(place)")
        }
    }

    static func display(at point: CGPoint) -> Display? {
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &id, &count)
        let list = displays()
        if count > 0, let matched = list.first(where: { $0.id == id }) { return matched }
        return list.first { $0.frame.contains(point) } ?? list.first
    }

    static func number(of point: CGPoint) -> Int? {
        display(at: point)?.number
    }

    static var shownNumber: Int {
        let id = shownDisplay()
        return displays().first { $0.id == id }?.number ?? 1
    }

    static func show(_ number: Int) -> JSON {
        let list = displays()
        lock.lock()
        defer { lock.unlock() }
        if number == 0 {
            pinned = nil
            Computer.shared.setCaptureFrame(CGDisplayBounds(pointerDisplay()))
            return ["ok": true, "showing": "the screen with the pointer"]
        }
        guard let display = list.first(where: { $0.number == number }) else {
            return ["error": "There is no screen \(number); screens: \(list.map(\.summary).joined(separator: "; "))"]
        }
        pinned = (display.id, pointerDisplay())
        Computer.shared.setCaptureFrame(display.frame)
        return ["ok": true, "showing": display.summary, "note": "The next screen image shows it. It switches back to following the pointer when the pointer moves to another screen."]
    }

    private static func pointerDisplay() -> CGDirectDisplayID {
        let point = CGEvent(source: nil)?.location ?? .zero
        var id: CGDirectDisplayID = 0
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &id, &count)
        return count > 0 ? id : CGMainDisplayID()
    }

    private static func shownDisplay() -> CGDirectDisplayID {
        let pointer = pointerDisplay()
        lock.lock()
        defer { lock.unlock() }
        guard let pin = pinned else { return pointer }
        if pin.pointerDisplay == pointer { return pin.display }
        pinned = nil
        return pointer
    }

    private static func shotWithDisplay(maxWidth: Double, cursor: Bool, displayID: CGDirectDisplayID? = nil) async throws -> (image: CGImage, displayID: CGDirectDisplayID, frame: CGRect) {
        let shown = displayID ?? shownDisplay()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == shown }) ?? content.displays.first else {
            throw FridayError("No display available for capture")
        }
        let own = content.applications.filter { $0.processID == getpid() }
        let visibleOwn = await MainActor.run { FridayWindows.visibleIDs }
        let excepted = content.windows.filter {
            $0.owningApplication?.processID == getpid() && visibleOwn.contains($0.windowID)
        }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: excepted)
        let scale = min(1, maxWidth / Double(display.width))
        let configuration = SCStreamConfiguration()
        configuration.width = Int(Double(display.width) * scale)
        configuration.height = Int(Double(display.height) * scale)
        configuration.showsCursor = cursor
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        if shownDisplay() == display.displayID { Computer.shared.setCaptureFrame(display.frame) }
        return (image, display.displayID, display.frame)
    }

    @MainActor
    static func selftest() async -> Bool {
        guard hasPermission else { print("screen: no Screen Recording permission"); return false }
        guard let display = display(at: CGEvent(source: nil)?.location ?? .zero) else { print("screen: no display"); return false }
        let top = NSScreen.screens.first?.frame.height ?? display.frame.height
        let frameY = top - display.frame.minY - 260
        let contentWindow = NSWindow(contentRect: CGRect(x: display.frame.minX + 80, y: frameY, width: 160, height: 160),
                                     styleMask: .borderless, backing: .buffered, defer: false)
        contentWindow.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1)
        contentWindow.isOpaque = true
        contentWindow.level = .floating
        contentWindow.ignoresMouseEvents = true
        contentWindow.isReleasedWhenClosed = false
        contentWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        FridayWindows.include(contentWindow)

        let overlayPanel = NSPanel(contentRect: CGRect(x: display.frame.minX + 280, y: frameY, width: 160, height: 160),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        overlayPanel.backgroundColor = NSColor(srgbRed: 0, green: 1, blue: 1, alpha: 1)
        overlayPanel.isOpaque = true
        overlayPanel.hidesOnDeactivate = false
        overlayPanel.level = .floating
        overlayPanel.ignoresMouseEvents = true
        overlayPanel.isReleasedWhenClosed = false
        overlayPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        defer {
            contentWindow.close()
            overlayPanel.close()
        }
        contentWindow.orderFrontRegardless()
        overlayPanel.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(250))

        guard let jpeg = try? await capture(maxWidth: 1440, quality: 0.9),
              let rep = NSBitmapImageRep(data: jpeg) else {
            print("screen: capture failed")
            return false
        }
        func sample(xOffset: Double, yOffset: Double) -> (r: Double, g: Double, b: Double)? {
            let px = Int(xOffset / display.frame.width * Double(rep.pixelsWide))
            let py = Int(yOffset / display.frame.height * Double(rep.pixelsHigh))
            guard let color = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { return nil }
            // AUDIT COMPAT (2026-12-17): CGFloat -> Double on this SDK; audit-only edit.
            return (Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent))
        }
        let contentColor = sample(xOffset: 160, yOffset: 180)
        let overlayColor = sample(xOffset: 360, yOffset: 180)
        let seesContent = contentColor.map { $0.r > 0.7 && $0.g < 0.35 && $0.b > 0.7 } ?? false
        let hidesOverlay = overlayColor.map { !($0.r < 0.35 && $0.g > 0.7 && $0.b > 0.7) } ?? false
        print("screen: content visible \(seesContent) (\(String(describing: contentColor))), overlay hidden \(hidesOverlay) (\(String(describing: overlayColor)))")
        return seesContent && hidesOverlay
    }
}

actor SerialQueue {
    private var tail: Task<Void, Never>?

    func next<Value: Sendable>(_ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let previous = tail
        let current = Task { () throws -> Value in
            await previous?.value
            return try await work()
        }
        tail = Task { _ = try? await current.value }
        return try await current.value
    }
}

func withDeadline<Value: Sendable>(seconds: Double, _ work: @escaping @Sendable () async throws -> Value) async throws -> Value {
    let once = Once()
    return try await withCheckedThrowingContinuation { continuation in
        Task {
            do {
                let value = try await work()
                if once.claim() { continuation.resume(returning: value) }
            } catch {
                if once.claim() { continuation.resume(throwing: error) }
            }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if once.claim() { continuation.resume(throwing: FridayError("Timed out after \(Int(seconds)) seconds")) }
        }
    }
}

final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
