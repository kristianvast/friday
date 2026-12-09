import AppKit
import FridayUI

MCPCommandLine.runIfRequested()
if let flag = CommandLine.arguments.firstIndex(of: "--agent-relay"), flag + 1 < CommandLine.arguments.count {
    AgentBridgeSocket.relay(path: CommandLine.arguments[flag + 1])
}
let application = NSApplication.shared
application.setActivationPolicy(FridayAgents.dockPolicy(chatOpen: FridayAgents.runningApp != nil))

if CommandLine.arguments.contains("--friday-onboarding"), CommandLine.arguments.contains("--friday-clean") {
    application.setActivationPolicy(.regular)
    let stepArg = CommandLine.arguments.firstIndex(of: "--friday-step").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? FridayJumpStep(rawValue: CommandLine.arguments[idx + 1]) : nil
    }
    MainActor.assumeIsolated {
        AppDelegate.installMainMenu()
        FridayOnboardingCoordinator.shared.show(
            initialStep: stepArg,
            clean: true
        )
    }
    application.run()
} else if let flag = CommandLine.arguments.firstIndex(of: "--selftest") {
    let arguments = Array(CommandLine.arguments[(flag + 1)...])
    Task { @MainActor in
        exit(await Selftest.run(arguments))
    }
    application.run()
} else {
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    application.delegate = delegate
    application.run()
}
