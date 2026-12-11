import AppKit
import SwiftUI

struct InvitesSection: View {
    @ObservedObject private var account = Account.shared
    @State private var address = ""
    @State private var sending = false
    @State private var result: (text: String, ok: Bool)?
    @State private var loadFailed = false

    var body: some View {
        DashboardSection("Invites") {
            Text(summary)
                .foregroundStyle(.secondary)
            HStack(spacing: FridayStyle.Space.sm) {
                TextField("Email address", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(send)
                Button(sending ? "Sending…" : "Send Invite", action: send)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
            }
            if let result {
                Text(result.text)
                    .font(.caption)
                    .foregroundStyle(result.ok ? FridayStyle.statusOK : FridayStyle.statusError)
            }
            if !account.sentInvites.isEmpty {
                DashboardDivider()
                ForEach(account.sentInvites) { invite in
                    HStack {
                        Text(invite.email)
                        Spacer()
                        HStack(spacing: 6) {
                            StatusDot(color: invite.joined ? FridayStyle.statusOK : FridayStyle.statusMuted)
                            Text(invite.joined ? "Joined" : "Invited")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .task {
            do {
                try await account.loadInvites()
            } catch {
                loadFailed = true
                result = (error.localizedDescription, false)
            }
        }
    }

    private var summary: String {
        guard account.invitesLoaded else { return loadFailed ? "Couldn’t load invites" : "Loading…" }
        guard let left = account.invitesLeft else { return "Unlimited invites" }
        return left == 1 ? "1 invite left" : "\(left) invites left"
    }

    private var canSend: Bool {
        account.invitesLoaded && account.invitesLeft != 0 && !sending && address.contains("@")
    }

    private func send() {
        guard canSend else { return }
        let invitee = address.trimmingCharacters(in: .whitespacesAndNewlines)
        sending = true
        result = nil
        Task {
            do {
                try await account.sendInvite(invitee)
                result = ("Invite sent to \(invitee)", true)
                address = ""
            } catch {
                result = (error.localizedDescription, false)
            }
            sending = false
        }
    }
}

struct CloudContextSection: View {
    @ObservedObject private var cloud = CloudContext.shared
    @State private var name = ""
    @State private var write = false
    @State private var created: String?
    @State private var creating = false
    @State private var problem: String?
    @State private var confirmingEnable = false
    @State private var confirmingDisable = false
    @AppStorage("relayAutomatic") private var relayAutomatic = false

    var body: some View {
        DashboardSection("Cloud Context") {
            HStack(spacing: FridayStyle.Space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share context with Friday Cloud")
                        .font(.body.weight(.medium))
                    Text(cloud.statusText)
                        .font(.caption)
                        .foregroundStyle(cloud.failure == nil ? Color.secondary : FridayStyle.statusError)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { cloud.enabled },
                    set: { want in
                        if want {
                            confirmingEnable = true
                        } else {
                            confirmingDisable = true
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            if cloud.enabled {
                DashboardDivider()
                HStack(spacing: FridayStyle.Space.md) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Run tasks from your iPhone automatically")
                            .font(.body.weight(.medium))
                        Text("On: starts phone tasks as a Casual thread right away. Off: asks on the island first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $relayAutomatic).labelsHidden().toggleStyle(.switch)
                }
                DashboardDivider()
                HStack(spacing: FridayStyle.Space.sm) {
                    TextField("Agent name", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(create)
                    Toggle("Can write", isOn: $write)
                    Button(creating ? "Creating…" : "Create Token", action: create)
                        .buttonStyle(.borderedProminent)
                        .disabled(creating || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusError)
                }
                if let created {
                    let command = cloud.setupCommand(created)
                    VStack(alignment: .leading, spacing: FridayStyle.Space.xs) {
                        Text("Shown once. Add it to Claude Code:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(alignment: .top) {
                            Text(command)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(command, forType: .string)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                ForEach(cloud.tokens) { token in
                    HStack {
                        Text(token.name)
                        Text(token.write ? "read + write" : "read")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Revoke") { Task { await cloud.revoke(token.id) } }
                            .buttonStyle(.bordered)
                    }
                }
                if !cloud.audit.isEmpty {
                    DashboardDivider()
                    ForEach(cloud.audit) { event in
                        HStack {
                            Text(event.client)
                            Text(event.tool)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let at = event.at {
                                Text(at.formatted(.relative(presentation: .named)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .task(id: cloud.enabled) {
            if cloud.enabled { await cloud.loadAccess() }
        }
        .sheet(isPresented: $confirmingEnable) {
            CloudContextConfirmSheet { cloud.setEnabled(true) }
        }
        .alert("Turn off Cloud Context?", isPresented: $confirmingDisable) {
            Button("Cancel", role: .cancel) {}
            Button("Turn Off & Erase", role: .destructive) {
                cloud.setEnabled(false)
            }
        } message: {
            Text("This deletes your encrypted cloud vault, stops iPhone sync, and revokes all agent tokens.")
        }
    }

    private func create() {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, !creating else { return }
        creating = true
        problem = nil
        Task {
            do {
                created = try await cloud.createToken(name: label, write: write)
                name = ""
            } catch {
                problem = error.localizedDescription
            }
            creating = false
        }
    }
}

struct AccountPage: View {
    @ObservedObject private var account = Account.shared
    @ObservedObject private var provider = Provider.shared
    @State private var gatewayInput = Config.customGatewayURL
    @State private var firebaseInput = Config.customFirebaseAPIKey
    @State private var gatewayExpanded = Config.usingCustomGateway
    @State private var modelsExpanded = false
    @State private var gatewayStatus: String?
    @State private var testing = false
    @State private var testStatus: (ok: Bool, text: String)?
    @State private var billingError: String?

    private var gatewayDirty: Bool {
        gatewayInput.trimmingCharacters(in: .whitespacesAndNewlines) != Config.customGatewayURL ||
        firebaseInput.trimmingCharacters(in: .whitespacesAndNewlines) != Config.customFirebaseAPIKey
    }

    var body: some View {
        DashboardScroll {
            DashboardSection("Model Provider") {
                HStack(spacing: FridayStyle.Space.md) {
                    Picker("Provider", selection: $provider.settings.backend) {
                        ForEach(Provider.Backend.allCases.filter(\.isAvailable)) { backend in
                            Text(backend.title).tag(backend)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 200)
                    .onChange(of: provider.settings.backend) { _, _ in testStatus = nil }

                    Spacer()

                    Button {
                        runTest()
                    } label: {
                        if testing {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Test")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(testing || !provider.isReady)
                }

                HStack(spacing: 6) {
                    StatusDot(color: provider.isReady ? FridayStyle.statusOK : FridayStyle.statusWarn)
                    Text(provider.statusSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let testStatus {
                    Text(testStatus.text)
                        .font(.caption)
                        .foregroundStyle(testStatus.ok ? FridayStyle.statusOK : FridayStyle.statusError)
                }

                DashboardDivider()

                if provider.backend == .cloud {
                    cloudControls
                } else {
                    byokControls
                }
            }

            MobileAppSection()

            if account.isSignedIn && !account.waitlisted {
                CloudContextSection()
                InvitesSection()
            }
        }
    }

    @ViewBuilder
    private func planControls(_ plan: Account.Plan) -> some View {
        HStack(spacing: FridayStyle.Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.key == "free"
                     ? "Plus $\(plan.prices["plus"] ?? 20)/mo · Ultra $\(plan.prices["ultra"] ?? 100)/mo\(plan.trial ? ", first month free" : "")"
                     : "You’re on \(plan.title).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let billingError {
                    Text(billingError)
                        .font(.caption)
                        .foregroundStyle(FridayStyle.statusError)
                }
            }
            Spacer()
            if plan.key == "free" {
                Button("Ultra") { billing("ultra") }
                    .buttonStyle(.bordered)
                Button(plan.trial ? "Try Plus Free" : "Get Plus") { billing("plus") }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Manage Plan") { billing(plan.key) }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func billing(_ key: String) {
        billingError = nil
        Task {
            do { try await account.openBilling(key) } catch { billingError = error.localizedDescription }
        }
    }

    @ViewBuilder
    private var cloudControls: some View {
        if account.isSignedIn {
            HStack(spacing: FridayStyle.Space.md) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(FridayStyle.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.email ?? "Signed in")
                        .font(.headline)
                    Text(account.usageText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if account.waitlisted {
                    Button("Use own key") { provider.settings.backend = .gemini }
                        .buttonStyle(.borderedProminent)
                    Button("Check again") { account.checkAccess() }
                        .buttonStyle(.bordered)
                }
                Button("Sign Out") { account.signOut() }
                    .buttonStyle(.bordered)
            }
            .task(id: account.email) {
                do { try await account.loadPlan() } catch { Log.write("account: plan load failed: \(error.localizedDescription)") }
            }
            if let plan = account.plan, plan.purchasable {
                planControls(plan)
            }
        } else {
            HStack(spacing: FridayStyle.Space.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Config.usingCustomGateway ? "Custom Friday Gateway" : "Friday Cloud")
                        .font(.headline)
                    Text(account.signingIn ? "Finish signing in with Google in your browser…" : account.signInError ?? account.usageText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Use email") { account.signInWithEmail() }
                    .buttonStyle(.bordered)
                Button("Sign in with Google") { account.signIn() }
                    .buttonStyle(.borderedProminent)
                    .disabled(account.signingIn)
            }
        }

        DashboardDivider()

        DisclosureGroup("Self-hosted Gateway", isExpanded: $gatewayExpanded) {
            VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                Text("Point Friday at your own gateway deployment, or leave blank for Friday Cloud.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextField(Config.defaultGatewayURL, text: $gatewayInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())

                TextField("Firebase API key (optional)", text: $firebaseInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())

                HStack(spacing: FridayStyle.Space.sm) {
                    Button("Save Gateway") { saveGateway() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!gatewayDirty)

                    if Config.usingCustomGateway || !Config.customFirebaseAPIKey.isEmpty {
                        Button("Reset to Friday Cloud") {
                            gatewayInput = ""
                            firebaseInput = ""
                            Config.customGatewayURL = ""
                            Config.customFirebaseAPIKey = ""
                            gatewayStatus = "Reset to Friday Cloud."
                        }
                        .buttonStyle(.bordered)
                    }

                    if let gatewayStatus {
                        Text(gatewayStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, FridayStyle.Space.xs)
        }
        .font(.callout.weight(.medium))
    }

    private var byokControls: some View {
        VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
            Text(provider.backend.keyHint)
                .font(.caption)
                .foregroundStyle(.secondary)

            if provider.backend == .gemini {
                labeledField("Gemini API Key") {
                    SecureField(provider.backend.keyPlaceholder, text: $provider.settings.geminiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                }

                DisclosureGroup("Model Overrides", isExpanded: $modelsExpanded) {
                    VStack(alignment: .leading, spacing: FridayStyle.Space.sm) {
                        labeledField("Chat / Worker Model") {
                            TextField(Config.workerModel, text: $provider.settings.chatModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.body.monospaced())
                        }
                        labeledField("Fast / Writer / Memory Model") {
                            TextField(Config.memoryModel, text: $provider.settings.fastModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.body.monospaced())
                        }
                        labeledField("Live Voice Model") {
                            TextField(Config.liveModel, text: $provider.settings.liveModel)
                                .textFieldStyle(.roundedBorder)
                                .font(.body.monospaced())
                        }
                    }
                    .padding(.top, FridayStyle.Space.xs)
                }
                .font(.callout.weight(.medium))
            } else {
                if provider.backend == .custom {
                    labeledField("Base URL") {
                        TextField("https://api.example.com/v1", text: $provider.settings.baseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                    }
                }

                if !provider.backend.usesOmoSignIn {
                    labeledField("\(provider.backend.title) API Key") {
                        SecureField(provider.backend.keyPlaceholder, text: $provider.settings.textKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                    }
                }

                HStack(spacing: FridayStyle.Space.md) {
                    labeledField("Chat Model") {
                        TextField(provider.backend.defaultChatModel.isEmpty ? "model-id" : provider.backend.defaultChatModel,
                                  text: $provider.settings.chatModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                    }
                    labeledField("Fast Model") {
                        TextField(provider.backend.defaultFastModel.isEmpty ? "Optional" : provider.backend.defaultFastModel,
                                  text: $provider.settings.fastModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.body.monospaced())
                    }
                }

                DashboardDivider()

                labeledField("Gemini API Key (optional — voice & screen control)") {
                    SecureField("AIza...", text: $provider.settings.geminiKey)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                }
            }
        }
    }

    private func labeledField<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            field()
        }
    }

    private func saveGateway() {
        let trimmed = gatewayInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, Config.validServiceURL(trimmed) == nil {
            gatewayStatus = "Enter an https:// URL (or http://localhost / 127.0.0.1)."
            return
        }
        Config.customGatewayURL = trimmed
        Config.customFirebaseAPIKey = firebaseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        gatewayStatus = trimmed.isEmpty ? "Using Friday Cloud." : "Gateway saved."
        testStatus = nil
    }

    private func runTest() {
        testing = true
        testStatus = nil
        Task {
            do {
                let message = try await provider.testConnection()
                testStatus = (true, message)
            } catch {
                testStatus = (false, error.localizedDescription)
            }
            testing = false
        }
    }
}
