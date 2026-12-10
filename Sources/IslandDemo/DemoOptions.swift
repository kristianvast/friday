import AppKit
import Foundation
import FridayUI

private let inkSample = """
step(1); say("First I circle the thing and name it.");
ring(240, 160, 150, 60, "Save");
underline(520, 300, 180);
ink([[700, 420], [560, 320]], {arrow: true});
step(2); say("Then a badge, a highlight and a note.");
num(820, 180, 1);
highlight(240, 520, 360, 34);
label(900, 420, "Name pill");
write(900, 560, "A note from Friday");
line([[120, 700], [420, 690]], {tone: "orange", size: 4});
circle(160, 420, 46, {tone: "sky", size: 4});
"""

struct DemoOptions {
    var fixedPhase: AgentPhase?
    var edge: DropEdge?
    var fraction: CGFloat = 0.5
    var hover = false
    var hoverAction: DropAction?
    var compose = false
    var emptyChat = false
    var projects = false
    var replying = false
    var draftOverride: String?
    var animateHoverDelay: TimeInterval?
    var animateComposeDelay: TimeInterval?
    var nudge = false
    var agentNotice = false
    var agentQuestion = false
    var agentLongQuestion = false
    var agentFinished = false
    var agentShortFinished = false
    var agents = false
    var agentHome = false
    var agentHomeEmpty = false
    var agentLaunch = false
    var agentLaunchNotify = false
    var agentOpen: Int?
    var zoo = false
    var zooHover = false
    var zooCount: Int?
    var zooPointer: CGFloat?
    var zooShot: String?
    var micClosed = false
    var cursor = false
    var ink: String?
    var inkShot: String?
    var inkShotAfter: TimeInterval?
    var inkHidden = false
    var shotPath: String?
    var demoThrow = false
    var demoHoop = false
    var fridayOnboarding = false
    var fridayStep: FridayJumpStep?
    var fridayClean = false
    var fridayShot: String?
    var fridayShotsDir: String?
    var fridayFlightAt: Double?
    var fridayScreenShot: String?
    var glassStyle: GlassStyle?
    var clarity: Double?
    var appearance: NSAppearance.Name?
    var captionOverride: String?
    var actionOverride: String?
    var errorOverride: String?
    var avatar: EyeAvatar?
    var eyeColor: EyeColor?
    var mood: FaceMood?
    var notchWidgetDemo: String?
    var notchWidgetMode: NotchWidgetExpandedMode = .duo
    var nudgeText: String?
    var chatLines: [(fromUser: Bool, text: String)]?
    var finished: (title: String, summary: String)?
    var track: (title: String, artist: String)?
    var screenShotPath: String?
    var shotScale: CGFloat = 1
    var shotAfter: TimeInterval = 2.4
    var launch: (name: String, title: String, summary: String)?

    var holdsStaticState: Bool {
        fixedPhase != nil || edge != nil || hover || compose || animateHoverDelay != nil || animateComposeDelay != nil || nudge || agentNotice || agentQuestion || agentLongQuestion || agentFinished || agentShortFinished || agents || agentHome || agentHomeEmpty || agentLaunch || agentLaunchNotify || agentOpen != nil || zoo || micClosed || cursor || ink != nil || demoThrow || demoHoop || fridayOnboarding || notchWidgetDemo != nil
    }

    static func parse(arguments: [String]) -> DemoOptions {
        var opts = DemoOptions()
        var i = 1
        func parseEnum<T: RawRepresentable & CaseIterable>(
            _ raw: String?,
            label: String,
            lowercase: Bool = true
        ) -> T where T.RawValue == String {
            if let raw, let value = T(rawValue: lowercase ? raw.lowercased() : raw) {
                i += 1
                return value
            }
            let valid = T.allCases.map(\.rawValue).joined(separator: ", ")
            fputs("Unknown \(label). Valid values: \(valid)\n", stderr)
            exit(2)
        }
        while i < arguments.count {
            let arg = arguments[i]
            let next = i + 1 < arguments.count ? arguments[i + 1] : nil
            switch arg {
            case "--phase":
                opts.fixedPhase = parseEnum(next, label: "phase")
            case "--edge":
                opts.edge = parseEnum(next, label: "edge")
            case "--fraction":
                if let num = next.flatMap(Double.init) {
                    opts.fraction = CGFloat(min(1, max(0, num)))
                    i += 1
                }
            case "--hover":
                opts.hover = true
            case "--hover-action":
                opts.hoverAction = parseEnum(next, label: "hover action")
            case "--compose":
                opts.compose = true
            case "--empty-chat":
                opts.compose = true
                opts.emptyChat = true
            case "--projects":
                opts.compose = true
                opts.projects = true
            case "--replying":
                opts.replying = true
            case "--draft":
                if let val = next {
                    opts.draftOverride = val
                    i += 1
                }
            case "--animate-hover", "--hover-after":
                if let num = next.flatMap(Double.init) {
                    opts.animateHoverDelay = max(0.05, num)
                    i += 1
                } else {
                    opts.animateHoverDelay = 1.5
                }
            case "--animate-compose", "--compose-after":
                if let num = next.flatMap(Double.init) {
                    opts.animateComposeDelay = max(0.05, num)
                    i += 1
                } else {
                    opts.animateComposeDelay = 1.5
                }
            case "--nudge":
                opts.nudge = true
            case "--nudge-text":
                if let val = next {
                    opts.nudge = true
                    opts.nudgeText = val
                    i += 1
                }
            case "--chat":
                if let val = next {
                    opts.chatLines = val.components(separatedBy: "||").map { line in
                        (fromUser: !line.hasPrefix("f:"), text: String(line.drop(while: { $0 != ":" }).dropFirst()))
                    }
                    i += 1
                }
            case "--finished":
                if let val = next {
                    let parts = val.components(separatedBy: "|")
                    opts.finished = (title: parts[0], summary: parts.count > 1 ? parts[1] : parts[0])
                    i += 1
                }
            case "--track":
                if let val = next {
                    let parts = val.components(separatedBy: "|")
                    opts.track = (title: parts[0], artist: parts.count > 1 ? parts[1] : "")
                    i += 1
                }
            case "--screen-shot":
                if let val = next {
                    opts.screenShotPath = val
                    i += 1
                }
            case "--shot-scale":
                if let num = next.flatMap(Double.init) {
                    opts.shotScale = CGFloat(max(1, num))
                    i += 1
                }
            case "--shot-after":
                if let num = next.flatMap(Double.init) {
                    opts.shotAfter = max(0.1, num)
                    i += 1
                }
            case "--launch":
                if let val = next {
                    let parts = val.components(separatedBy: "|")
                    opts.agentLaunch = true
                    opts.launch = (name: parts[0], title: parts.count > 1 ? parts[1] : parts[0], summary: parts.count > 2 ? parts[2] : "")
                    i += 1
                }
            case "--agent-notice":
                opts.agentNotice = true
            case "--agent-question":
                opts.agentQuestion = true
            case "--agent-long-question":
                opts.agentLongQuestion = true
            case "--agent-finished":
                opts.agentFinished = true
            case "--agent-short-finished":
                opts.agentShortFinished = true
            case "--agents":
                opts.agents = true
            case "--agent-home":
                opts.agentHome = true
            case "--agent-home-empty":
                opts.agentHomeEmpty = true
            case "--agent-launch":
                opts.agentLaunch = true
            case "--agent-launch-notify":
                opts.agentLaunchNotify = true
            case "--agent-open":
                if let num = next.flatMap(Int.init) {
                    opts.agentOpen = max(1, num)
                    i += 1
                } else {
                    opts.agentOpen = 1
                }
            case "--zoo":
                opts.zoo = true
            case "--zoo-hover":
                opts.zoo = true
                opts.zooHover = true
            case "--zoo-count":
                opts.zoo = true
                if let raw = next, let n = Int(raw) {
                    opts.zooCount = max(1, n)
                    i += 1
                }
            case "--zoo-pointer":
                opts.zoo = true
                opts.zooHover = true
                if let raw = next, let f = Double(raw) {
                    opts.zooPointer = CGFloat(f)
                    i += 1
                }
            case "--zoo-shot":
                opts.zoo = true
                if let p = next {
                    opts.zooShot = p
                    i += 1
                }
            case "--mic-closed":
                opts.micClosed = true
            case "--cursor":
                opts.cursor = true
            case "--ink":
                if let path = next, !path.hasPrefix("--"), let program = try? String(contentsOfFile: path, encoding: .utf8) {
                    opts.ink = program
                    i += 1
                } else {
                    opts.ink = inkSample
                }
            case "--ink-shot":
                opts.inkShot = next
                i += 1
            case "--throw":
                opts.demoThrow = true
            case "--hoop":
                opts.demoHoop = true
            case "--friday-onboarding":
                opts.fridayOnboarding = true
            case "--friday-step":
                opts.fridayOnboarding = true
                opts.fridayStep = parseEnum(next, label: "friday step", lowercase: false)
            case "--friday-clean":
                opts.fridayClean = true
            case "--friday-shot":
                if let path = next {
                    opts.fridayOnboarding = true
                    opts.fridayShot = path
                    i += 1
                }
            case "--friday-shots-dir":
                if let path = next {
                    opts.fridayOnboarding = true
                    opts.fridayShotsDir = path
                    i += 1
                }
            case "--friday-flight":
                opts.fridayOnboarding = true
                if let raw = next, let t = Double(raw) {
                    opts.fridayFlightAt = t
                    i += 1
                } else {
                    opts.fridayFlightAt = 0.48
                }
            case "--friday-screen-shot":
                if let path = next {
                    opts.fridayOnboarding = true
                    opts.fridayScreenShot = path
                    i += 1
                }
            case "--ink-hidden":
                opts.inkHidden = true
            case "--shot":
                if let p = next {
                    opts.shotPath = p
                    i += 1
                }
            case "--ink-shot-after":
                opts.inkShotAfter = next.flatMap(Double.init)
                i += 1
            case "--glass":
                opts.glassStyle = parseEnum(next, label: "glass style")
            case "--clarity":
                if let num = next.flatMap(Double.init) {
                    opts.clarity = min(1, max(0, num))
                    i += 1
                } else {
                    fputs("Invalid clarity value. Expected 0..1\n", stderr)
                    exit(2)
                }
            case "--appearance":
                guard let name = next?.lowercased() else { break }
                switch name {
                case "light":
                    opts.appearance = .aqua
                case "dark":
                    opts.appearance = .darkAqua
                default:
                    fputs("Unknown appearance. Valid values: light, dark\n", stderr)
                    exit(2)
                }
                i += 1
            case "--avatar":
                opts.avatar = parseEnum(next, label: "avatar")
            case "--eye-color":
                opts.eyeColor = parseEnum(next, label: "eye color")
            case "--mood":
                opts.mood = parseEnum(next, label: "mood")
            case "--caption":
                if let val = next {
                    opts.captionOverride = val
                    i += 1
                }
            case "--action":
                if let val = next {
                    opts.actionOverride = val
                    i += 1
                }
            case "--error":
                if let val = next {
                    opts.errorOverride = val
                    i += 1
                }
            case "--notch-widget":
                if let val = next {
                    opts.notchWidgetDemo = val.lowercased()
                    i += 1
                }
            case "--notch-widget-mode":
                if let val = next, let mode = NotchWidgetExpandedMode(rawValue: val) {
                    opts.notchWidgetMode = mode
                    i += 1
                }
            default:
                break
            }
            i += 1
        }
        return opts
    }
}

func speechLevel(at t: Double, seed: Double) -> Float {
    let phraseGate = sin(t * 0.85 + seed) * 0.5 + 0.5
    let pauseDamp = phraseGate < 0.14 ? (phraseGate / 0.14) * 0.25 : 1.0
    let syllable1 = sin(t * 4.9 + seed) * 0.5 + 0.5
    let syllable2 = sin(t * 7.6 + seed * 1.7) * 0.5 + 0.5
    let cadence = sin(t * 2.1 + seed * 0.6) * 0.5 + 0.5
    let combined = (syllable1 * 0.45 + syllable2 * 0.30 + cadence * 0.25) * pauseDamp
    let shaped = pow(combined, 1.15)
    return Float(min(0.95, max(0.06, 0.08 + shaped * 0.84)))
}

struct DemoStage {
    let phase: AgentPhase
    let duration: TimeInterval
    let caption: String
    let actionText: String
    let errorText: String
}
