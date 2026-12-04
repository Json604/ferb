import AppKit
import SwiftUI
import NotchCore
import FerbKit

// Settings → AI (T-1369, APP-1161: today's "Thinking"): which AI FERB uses, in three plain rows (the provider, its model,
// its effort); the accounts and keys FERB can use, each one step in; a model and effort for each step, one step in;
// and the test of the provider in use. Every call is the setup model's (plan C): sign in with ChatGPT or Claude, Use
// (one tiny call first; what FERB uses stays when it fails, APP-792), a key into the Keychain and never shown (APP-792,
// rule 7), a model and an effort (RUN-429, APP-881, APP-885), each role's own (APP-793), and the test of five calls
// (T-1069, RUN-439). A change made anywhere re-reads the page (APP-882).

/// The AI tab's lines, one line each.
enum AILines {
    static let nothingToThinkWith = "FERB has nothing to think with until you choose one"

    /// The first runtime in use that refused FERB's last call for its account, and the refusal (APP-882).
    static func refusal(_ ai: AISnapshot) -> (String, RuntimeRefusal)? {
        for runtime in ai.runtimesInUse { if let refused = ai.row(runtime)?.refused { return (runtime, refused) } }
        return nil
    }

    /// A refusal on the provider's row, in one line.
    static func refused(_ runtime: String, _ refused: RuntimeRefusal) -> String {
        let name = ProviderNames.name(runtime)
        switch refused.account {
        case "signed_out":
            let when = refused.at.map { " at " + SetupDates.clock($0) } ?? ""
            return "Your \(name) sign-in ended. FERB’s last call was refused\(when)."
        case "usage_limit": return "\(name) refused it: your plan’s usage limit is reached."
        default: return refused.text()
        }
    }

    /// What a provider is, said under its name on the tab.
    static func kind(_ runtime: String) -> String {
        switch runtime {
        case "codex", "claude": return "Your \(ProviderNames.name(runtime)) account"
        case "agy": return "Your own agy sign-in"
        default: return "Your \(ProviderNames.name(runtime)) API key"
        }
    }

    /// The providers FERB can use now: the accounts signed in, the keys saved, Antigravity where it is installed.
    static func connected(_ ai: AISnapshot) -> [String] {
        var all: [String] = []
        for runtime in ["codex", "claude"] where ai.signedIn(runtime) || ai.usable(runtime) || ai.inUse(runtime) {
            all.append(runtime)
        }
        all += ai.savedKeys.map(\.rawValue)
        if ai.usable("agy") || ai.inUse("agy") { all.append("agy") }      // RUN-492, APP-1154
        return all
    }

    /// The steps not on the first provider in use, as the lab says it: "The Worker runs on Claude" (ST-G28).
    static func runsElsewhere(_ ai: AISnapshot) -> String {
        ai.runtimesInUse.dropFirst().map { runtime in
            let roles = AISnapshot.roleOrder.filter { ai.roles[$0] == runtime }.map(RoleCopy.label)
            return "The " + joinedWords(roles) + (roles.count == 1 ? " runs" : " run") + " on " + ProviderNames.name(runtime)
        }.joined(separator: ". ")
    }

    /// "Planner and Checker on ChatGPT; Worker on Claude".
    static func mixed(_ ai: AISnapshot) -> String {
        ai.runtimesInUse.map { runtime in
            let roles = AISnapshot.roleOrder.filter { ai.roles[$0] == runtime }.map(RoleCopy.label)
            return joinedWords(roles) + " on " + ProviderNames.name(runtime)
        }.joined(separator: "; ")
    }
}

/// What the tab and its pages are doing with the setup model now, so its one line (`aiMessage`) is said on the row
/// that started it, and the row says how it went.
enum AIAction: Equatable {
    case switching(String)
    case signingIn(String)
    case savingKey(APIProvider)
}

// MARK: - The tab

struct AITab: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var setup: SetupModel
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var models: SettingsModels
    @State private var action: AIAction?
    /// A Use under way (its one tiny call first).
    @State private var busy = false
    /// The test's running count for the provider being tested (`runtimes.check.progress`).
    @State private var progress: (runtime: String, done: Int, total: Int)?

    var body: some View {
        Group {
            if let ai = setup.ai, !setup.daemonSilent {
                tab(ai)
            } else if setup.daemonSilent {
                SettingsWait(words: "FERB isn’t answering yet", detail: "This fills in as soon as it’s back. Nothing here is from before.",
                             working: false)
                SettingsSkeleton(rows: 3, control: 110)
                SettingsSkeleton(rows: 4, title: 70, control: 70)
            } else {
                SettingsWait(words: "Asking FERB which AI it uses")
                SettingsSkeleton(rows: 3, control: 110)
                SettingsSkeleton(rows: 4, title: 70, control: 70)
            }
        }
        .modifier(AIRefresh(setup: setup))
        .onReceive(NotificationCenter.default.publisher(for: .ferbCheckProgress)) { note in
            let info = note.userInfo ?? [:]
            guard let runtime = info["runtime"] as? String, let done = info["done"] as? Int, let total = info["total"] as? Int,
                  total > 0 else { return }
            progress = (runtime, done, total)
        }
        .onChange(of: store.checkingRuntimeName) { _, _ in progress = nil }
    }

    @ViewBuilder private func tab(_ ai: AISnapshot) -> some View {
        let refusal = AILines.refusal(ai)
        let nothing = ai.runtimesInUse.isEmpty
        let runtime = ai.runtimesInUse.first
        ListCard(tint: refusal != nil ? .failed : (nothing ? .asks : .none)) {
            ListRow("Provider", note: providerNote(ai, refusal: refusal)) { providerControl(ai, refusal: refusal) }
            if let runtime {
                ModelEffortRows(setup: setup, runtime: runtime, dimmed: refusal != nil)
                    .id(runtime)
            } else {
                // pop-ups with nothing to choose until a provider is chosen (ST-G29)
                ListRow("Model", dimmed: true) { noneYet("Model") }
                ListRow("Effort", dimmed: true) { noneYet("Effort") }
            }
        }
        ListCard("Your accounts and keys") {
            ForEach(["codex", "claude"], id: \.self) { runtime in
                SettingsLinkRow(action: { selection.open(.provider(runtime)) }) {
                    ListRow(ProviderNames.name(runtime), note: rowNote(ai, runtime)) { RowChevron(accountValue(ai, runtime)) }
                }
            }
            ForEach(ai.savedKeys) { provider in
                SettingsLinkRow(action: { selection.open(.provider(provider.rawValue)) }) {
                    ListRow(provider.label, note: rowNote(ai, provider.rawValue)) { RowChevron("Key saved") }
                }
            }
            if ai.usable("agy") || ai.inUse("agy") {
                SettingsLinkRow(action: { selection.open(.provider("agy")) }) {
                    ListRow(ProviderNames.name("agy"), note: rowNote(ai, "agy")) { RowChevron("Installed") }
                }
            }
            SettingsLinkRow(action: { selection.open(.addProvider) }) {
                ListRow("Add a provider", note: models.said["ai.addProvider"]) { RowChevron() }
            }
        }
        ListCard {
            SettingsLinkRow(action: { selection.open(.steps) }) {
                ListRow("A model and effort for each step",
                        note: .plain(ai.runtimesInUse.count > 1 ? AILines.runsElsewhere(ai) : "Planning, doing and checking can each have their own"),
                        dimmed: nothing) {
                    RowChevron(stepsValue(ai))
                }
            }
            .disabled(nothing)
            ListRow(ai.runtimesInUse.count > 1 ? "Test both providers" : "Test the connection", note: testNote(ai)) {
                ActionButton(testedAll(ai) ? "Test Again" : "Test", phase: store.checkingRuntime ? .working("Testing") : .idle,
                             compact: true) { test(ai) }
                    .disabled(nothing || models.aiOutput.running)
            }
            if ai.runtimesInUse.contains(where: { store.checkResults[$0] != nil }) {
                SettingsLinkRow(action: { selection.open(.testResults) }) {
                    ListRow("Test results") { RowChevron(resultsValue(ai)) }
                }
            }
        }
    }

    // MARK: The provider

    private func providerNote(_ ai: AISnapshot, refusal: (String, RuntimeRefusal)?) -> RowNote? {
        if case .switching(let runtime)? = action {
            if busy { return .working(workingWords(setup.aiMessage ?? "Checking that \(ProviderNames.name(runtime)) answers…")) }
            if let line = setup.aiMessage { return ai.inUse(runtime) ? .done(line) : .failed(line) }
        }
        if case .signingIn(let runtime)? = action, signingIn(runtime) { return .working("Waiting for your browser…") }
        if case let (runtime, refused)? = refusal { return .failed(AILines.refused(runtime, refused)) }
        if ai.runtimesInUse.isEmpty { return .asks(AILines.nothingToThinkWith) }
        if ai.runtimesInUse.count > 1 { return .plain(AILines.mixed(ai)) }
        return ai.runtimesInUse.first.map { .plain(AILines.kind($0)) }
    }

    @ViewBuilder private func providerControl(_ ai: AISnapshot, refusal: (String, RuntimeRefusal)?) -> some View {
        if case .signingIn(let runtime)? = action, signingIn(runtime) {
            Button("Cancel") { cancelSignIn(runtime) }.buttonStyle(.ferb(.regular, compact: true))
        } else if case let (runtime, refused)? = refusal, refused.account == "signed_out", runtime == "codex" || runtime == "claude" {
            ActionButton("Sign In Again", rank: .primary, compact: true) { signIn(runtime) }
        } else if case let (runtime, refused)? = refusal, refused.account == "usage_limit",
                  let other = AILines.connected(ai).first(where: { $0 != runtime && ai.row($0)?.refused == nil }) {
            ActionButton("Use \(ProviderNames.name(other))", rank: .primary, compact: true) { use(other) }
        } else {
            let connected = AILines.connected(ai)
            let shown = ai.runtimesInUse.isEmpty ? "Choose…" : ProviderNames.list(ai.runtimesInUse)
            SettingsPicker(shown: shown, label: "Provider",
                           selection: Binding(get: { ai.current ?? "" }, set: { use($0) }),
                           choices: connected.map { SettingsChoice($0, ProviderNames.name($0), note: ProviderNames.kind($0)) },
                           actions: [SettingsMenuAction("Add a provider…") { selection.open(.addProvider) }])
        }
    }

    private func accountValue(_ ai: AISnapshot, _ runtime: String) -> String {
        if ai.row(runtime)?.refused?.account == "signed_out" { return "Signed out" }
        return ai.signedIn(runtime) ? "Signed in" : "Not signed in"
    }

    private func rowNote(_ ai: AISnapshot, _ runtime: String) -> RowNote? {
        .plain(ProviderNames.kind(runtime))
    }

    private func stepsValue(_ ai: AISnapshot) -> String {
        if ai.runtimesInUse.count > 1 { return "Mixed" }
        let own = AISnapshot.roleOrder.contains { !(ai.roleDetails[$0]?.model ?? "").isEmpty || !(ai.roleDetails[$0]?.effort ?? "").isEmpty }
        return own ? "Their own" : "As the provider’s"
    }

    private func noneYet(_ label: String) -> some View {
        // the lab draws it as a pop-up at full strength; with nothing in it, it chooses nothing
        SettingsPicker(shown: "None yet", label: label, selection: .constant(""), choices: [SettingsChoice<String>]())
    }

    private func signingIn(_ runtime: String) -> Bool { runtime == "codex" ? setup.signingIn : setup.claudeSigningIn }

    private func use(_ runtime: String) {
        guard !busy, !runtime.isEmpty,
              setup.ai?.inUse(runtime) != true || (setup.ai?.runtimesInUse.count ?? 0) > 1 else { return }
        action = .switching(runtime)
        busy = true
        Task {
            await AIUse.use(runtime, setup)
            busy = false
        }
    }

    private func signIn(_ runtime: String) {
        action = .signingIn(runtime)
        if runtime == "codex" { setup.signInWithChatGPT() } else { Task { await setup.signInWithClaude() } }
    }

    private func cancelSignIn(_ runtime: String) {
        if runtime == "codex" { setup.cancelSignIn() } else { Task { await setup.cancelClaudeSignIn() } }
    }

    // MARK: The test (T-1069, RUN-439)

    private func testedAll(_ ai: AISnapshot) -> Bool {
        !ai.runtimesInUse.isEmpty && ai.runtimesInUse.allSatisfy { store.checkResults[$0] != nil }
    }

    private func testNote(_ ai: AISnapshot) -> RowNote {
        if ai.runtimesInUse.isEmpty { return .plain("No role runs on a connection yet.") }
        if let name = store.checkingRuntimeName {
            let several = ai.runtimesInUse.count > 1
            let who = several ? "Testing " + ai.runtimesInUse.map(ProviderNames.name).joined(separator: ", then ") : "Testing"
            // the running count, when FERB says it (runtimes.check.progress, contract e2 ST-G27)
            let before = ai.runtimesInUse.prefix { $0 != name }.compactMap { store.checkResults[$0]?.lines.count }.reduce(0, +)
            if let progress, progress.runtime == name {
                let total = several ? progress.total * ai.runtimesInUse.count : progress.total
                return .working("\(who): \(before + progress.done) of \(total) calls")
            }
            return .working(several ? who : "Testing \(ProviderNames.name(name))")
        }
        let results = ai.runtimesInUse.compactMap { name in store.checkResults[name].map { (name, $0) } }
        guard !results.isEmpty else { return .plain("Five small calls, about a cent") }
        let ok = results.allSatisfy { TestLines.passed($0.1) }
        if results.count == 1 {
            let at = " Tested at \(SetupDates.clock(results[0].1.at))."
            return ok ? .done(TestLines.summary(results[0].1) + at) : .failed(TestLines.summary(results[0].1))
        }
        let at = results.map(\.1.at).max().map { " At \(SetupDates.clock($0))." } ?? ""
        let words = results.map { "\(ProviderNames.name($0.0)): \(TestLines.count($0.1))." }.joined(separator: " ")
        return ok ? .done(words + at) : .failed(words + at)
    }

    private func resultsValue(_ ai: AISnapshot) -> String {
        let results = ai.runtimesInUse.compactMap { store.checkResults[$0] }
        let passed = results.reduce(0) { $0 + $1.lines.filter(\.ok).count }
        let total = results.reduce(0) { $0 + $1.lines.count }
        return "\(passed) of \(total)"
    }

    /// Each connection a role runs on now (several when the roles are mixed), one after another (APP-882).
    private func test(_ ai: AISnapshot) {
        guard !store.checkingRuntime else { return }
        let names = ai.runtimesInUse
        Task { for name in names { await store.checkRuntime(name) } }
    }
}

/// Reading the AI again: when a page shows, when a change made anywhere arrives (runtimes.changed), and when FERB comes
/// forward (APP-882).
struct AIRefresh: ViewModifier {
    let setup: SetupModel
    func body(content: Content) -> some View {
        content
            .task { await setup.refreshAI() }
            .onReceive(NotificationCenter.default.publisher(for: .ferbRuntimesChanged)) { _ in
                Task { await setup.refreshAI(changedElsewhere: true) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await setup.refreshAI(changedElsewhere: true) }
            }
    }
}

/// Use: the provider's own Use, each checked with one tiny call first (APP-792).
@MainActor
enum AIUse {
    static func use(_ runtime: String, _ setup: SetupModel) async {
        switch runtime {
        case "codex": await setup.useChatGPT()
        case "claude": await setup.useClaude()
        case "agy": await setup.useAntigravity()
        default:
            if let provider = APIProvider(rawValue: runtime) { await setup.useAPIKey(provider) }
        }
    }
}

/// The test's words (`runtimes.check_calls`, T-1069), one line each.
enum TestLines {
    static func passed(_ result: CheckResult) -> Bool { !result.lines.isEmpty && result.lines.allSatisfy(\.ok) }

    static func count(_ result: CheckResult) -> String {
        result.lines.isEmpty ? firstSentence(result.summary)
            : "\(result.lines.filter(\.ok).count) of \(result.lines.count) worked"
    }

    /// "All 5 calls worked. Cost: $0.0124." or "4 of 5 calls worked. The Checker’s call didn’t answer." (the lab's words).
    static func summary(_ result: CheckResult) -> String {
        guard !result.lines.isEmpty else { return result.summary }
        let passed = result.lines.filter(\.ok).count, all = result.lines.count
        guard passed < all else {
            let cost = result.lines.compactMap(\.cost).reduce(0, +)
            let costWords = result.lines.contains { $0.cost != nil } ? String(format: " Cost: $%.4f.", cost) : ""
            return "All \(all) calls worked.\(costWords)"
        }
        let failed = result.lines.first { !$0.ok }.map { line -> String in
            let name = callName(line.name)
            let whose = name.hasSuffix(" call") ? "The " + name.dropLast(5) + "’s call" : name
            return " \(whose) " + (line.detail.isEmpty ? "didn’t answer." : "didn’t work.")
        } ?? ""
        return "\(passed) of \(all) calls worked.\(failed)"
    }

    /// A call's name without what it checks: "Planner call (its real schema, lookups offered)" → "Planner call".
    static func callName(_ name: String) -> String {
        guard let open = name.firstIndex(of: "("), name.hasSuffix(")") else { return name }
        return String(name[..<open]).trimmingCharacters(in: .whitespaces)
    }

    /// What a call checks, from its name's brackets: "Its real schema, lookups offered" (empty when it doesn't say).
    static func checks(_ name: String) -> String {
        guard let open = name.firstIndex(of: "("), name.hasSuffix(")") else { return "" }
        let inside = name[name.index(after: open)..<name.index(before: name.endIndex)]
        return inside.prefix(1).uppercased() + inside.dropFirst()
    }

    /// A call's facts at its row's end: the model, the time and the cost.
    static func facts(_ line: ConnectionCheck.Line) -> String {
        guard line.partOf.isEmpty else { return "" }
        var facts = [line.model, String(format: "%.1f s", line.seconds)].filter { !$0.isEmpty }
        if let cost = line.cost { facts.append(String(format: "$%.4f", cost)) }
        return facts.joined(separator: " · ")
    }
}

// MARK: - A provider's model and effort

/// A provider's model (RUN-429) and effort (APP-881, APP-885), or one step's own on it (APP-793), as two rows: each a
/// pop-up of the provider's list with "Other…" for a typed id or level. A pick is checked before FERB uses it, and the
/// Model row says how it went: what FERB uses now, "Saved for …" when no role runs there (APP-882), or what didn't work
/// and that FERB kept what it had.
struct ModelEffortRows: View {
    @ObservedObject var setup: SetupModel
    let runtime: String
    /// A role's own model and effort (nil: the provider's own).
    var role: String? = nil
    /// The Model row's line at rest.
    var resting: RowNote? = nil
    var dimmed = false
    @State private var list: ModelList?
    @State private var typing: Typing?
    @State private var typed = ""
    @State private var checking: String?
    @State private var said: RowNote?

    enum Typing: Equatable { case model, effort }

    var body: some View {
        ListRow("Model", note: modelNote, dimmed: dimmed) { modelControl }
            .help(list?.problem.map { "No model list from the provider (\($0)). You can type a model id under Other…." } ?? "")
        ListRow("Effort", note: typing == .effort ? .plain("A level the list doesn’t have. FERB checks it with the model") : nil,
                dimmed: dimmed) {
            effortControl
        }
        .task(id: savedKey) { await load() }
    }

    /// What the daemon says this row runs now, so a change made elsewhere reloads it.
    private var savedKey: String {
        if let role { let r = setup.ai?.roleDetails[role]; return "\(r?.runtime ?? "")|\(r?.model ?? "")|\(r?.effort ?? "")" }
        let row = setup.ai?.row(runtime)
        return "\(runtime)|\(row?.model ?? "")|\(row?.effort ?? "")"
    }

    private var currentModel: String { list?.current(for: role) ?? (role == nil ? (setup.ai?.row(runtime)?.model ?? "") : "") }
    private var currentEffort: String { list?.effort(for: role) ?? "" }

    private var modelNote: RowNote? {
        if let checking { return .working("Checking \(checking)") }
        if let said { return said }
        if typing == .model { return .plain("Any model id your provider has. FERB checks it before using it") }
        if role == nil, list?.problem != nil { return .plain("No model list from the provider. Type a model id under Other…") }
        return resting
    }

    @ViewBuilder private var modelControl: some View {
        if typing == .model {
            typedField("Model id, e.g. claude-opus-5-5", width: 190)
        } else {
            SettingsPicker(shown: modelShown, label: "Model",
                           selection: Binding(get: { currentModel }, set: { save(model: $0, effort: currentEffort) }),
                           choices: modelChoices,
                           actions: [SettingsMenuAction("Other…") { typed = ""; typing = .model }])
                .disabled(list == nil || checking != nil)
        }
    }

    @ViewBuilder private var effortControl: some View {
        if typing == .effort {
            typedField("Effort level, e.g. high", width: 150)
        } else {
            SettingsPicker(shown: currentEffort.isEmpty ? defaultLabel : currentEffort, label: "Effort",
                           selection: Binding(get: { currentEffort }, set: { save(model: currentModel, effort: $0) }),
                           choices: [SettingsChoice("", defaultLabel, lineAfter: true)]
                               + (list?.levels(for: currentModel, keeping: currentEffort) ?? []).map { SettingsChoice($0, $0) },
                           actions: [SettingsMenuAction("Other…") { typed = ""; typing = .effort }])
                .disabled(list == nil || checking != nil)
        }
    }

    private func typedField(_ placeholder: String, width: CGFloat) -> some View {
        HStack(spacing: Space.s) {
            FerbKit.FerbField(placeholder, text: $typed).frame(width: width)
                .onSubmit(useTyped)
                .onExitCommand { typing = nil; typed = "" }
            ActionButton("Use", phase: checking != nil ? .working("Checking") : .idle, rank: .primary, compact: true, action: useTyped)
                .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var modelShown: String {
        if let role, currentModel.isEmpty { return "The provider’s (\(list?.current ?? setup.ai?.row(runtime)?.model ?? ""))" }
        _ = role
        return currentModel.isEmpty ? "Choose…" : currentModel
    }

    private var modelChoices: [SettingsChoice<String>] {
        var choices: [SettingsChoice<String>] = []
        if role != nil { choices.append(SettingsChoice("", "The provider’s (\(list?.current ?? ""))")) }
        // ST-G29: the model FERB runs when none is chosen is marked "Default", as the lab's open menu draws it
        choices += (list?.options(for: role) ?? (currentModel.isEmpty ? [] : [currentModel])).map {
            SettingsChoice($0, $0, note: $0 == list?.defaultModel ? "Default" : nil)
        }
        return choices
    }

    /// The default the step really gets (StepDefaults.note): the planner's low effort, the checker's that depends on the
    /// step, else the model's own (settings.thinking: A model for each step).
    private var defaultLabel: String {
        switch role {
        case "orchestrator"? where list?.levels(for: currentModel, keeping: "").contains("low") == true: return "Default (low)"
        case "checker"?: return "Default"
        default: return list?.defaultLabel(for: currentModel) ?? "Default"
        }
    }

    private func useTyped() {
        let value = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if typing == .model { save(model: value, effort: currentEffort) } else { save(model: currentModel, effort: value) }
    }

    private func load() async {
        list = await setup.models(runtime)
    }

    /// One save sends both (APP-881); the daemon checks them first and keeps the old ones when they fail.
    private func save(model: String, effort: String) {
        guard checking == nil, let list, !model.isEmpty || role != nil else { return }
        guard model != currentModel || effort != currentEffort else { typing = nil; return }
        checking = model.isEmpty ? list.current : model
        said = nil
        Task {
            let line = await setup.setModel(runtime, model, effort: effort, role: role, connectionModel: list.current)
            let fresh = await setup.models(runtime)
            if let fresh { self.list = fresh }
            let took = fresh.map { $0.current(for: role) == model && $0.effort(for: role) == effort } ?? false
            said = took ? .done(line) : .failed(line)
            checking = nil
            typing = nil
            typed = ""
        }
    }
}

// MARK: - AI › one provider

/// One provider one step in: an account (ChatGPT, Claude), a saved key (APP-792: "Saved in your Keychain", never the
/// key) or Antigravity (RUN-492, APP-1154): what FERB uses it for, Use, its own model and effort, and signing out or
/// replacing and removing the key, each asked first.
struct ProviderPage: View {
    @ObservedObject var setup: SetupModel
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var models: SettingsModels
    @ObservedObject var output: FerbOutput
    let actions: FERBAppActions
    let runtime: String
    @State private var action: AIAction?
    /// A Use or a key's save under way.
    @State private var busy = false
    @State private var asking: Asking?
    @State private var replacing = false
    @State private var key = ""
    /// A key the Keychain didn't take, held (never shown) for Try Again (MAC-21, APP-1165).
    @State private var unsaved: String?
    @State private var signOutSaid: RowNote?

    enum Asking: Equatable { case signOut, removeKey }

    private var key_: APIProvider? { APIProvider(rawValue: runtime) }
    private var name: String { ProviderNames.name(runtime) }

    var body: some View {
        Group {
            if let ai = setup.ai {
                page(ai)
            } else {
                SettingsWait(words: setup.daemonSilent ? "FERB isn’t answering yet" : "Asking FERB which AI it uses",
                             working: !setup.daemonSilent)
                SettingsSkeleton(rows: 3, control: 90)
            }
        }
        .modifier(AIRefresh(setup: setup))
        .settingsAsk(ask)
    }

    @ViewBuilder private func page(_ ai: AISnapshot) -> some View {
        let inUse = ai.inUse(runtime)
        let refused = ai.row(runtime)?.refused
        ListCard(tint: refused != nil ? .failed : .none) {
            if let provider = key_ {
                ListRow("Key", note: refused.map { .failed(AILines.refused(runtime, $0)) }) { RowValue("Saved in your Keychain") }
                    .accessibilityLabel("\(provider.label) key saved in your Keychain")
            } else if runtime == "agy" {
                ListRow("Signed in", note: refused.map { .failed(AILines.refused(runtime, $0)) } ?? .plain("Uses your own agy sign-in")) {
                    RowValue("On this Mac")
                }
            } else {
                accountRow(ai, refused: refused)
                if runtime == "claude" && setup.claudeSigningIn { ClaudeCodeRow(setup: setup) }
            }
            ListRow("FERB uses it for") { RowValue(inUse ? ai.rolesText(runtime) : "Nothing now") }
            if !inUse && (ai.signedIn(runtime) || ai.usable(runtime)) {
                ListRow("Use \(name)", note: useNote(ai)) {
                    Button("Use") { use() }.buttonStyle(.ferb(.regular, compact: true)).disabled(busy)
                }
            }
        }
        if ai.signedIn(runtime) || ai.usable(runtime) || ai.inUse(runtime) {
            ListCard {
                // the hint is drawn on an account's page only (settings.thinking: A provider, opened; a key's and agy's pages have none)
                ModelEffortRows(setup: setup, runtime: runtime,
                                resting: key_ == nil && runtime != "agy" ? .plain("Its own list, or Other… for a model id") : nil)
                    .id(runtime)
            }
        }
        if let provider = key_ {
            ListCard {
                replaceRow(provider)
                ListRow("Remove the key", note: inUse ? .plain("Use another provider first") : .plain("FERB deletes it from your Keychain")) {
                    Button("Remove…") { asking = .removeKey }.buttonStyle(.ferb(.destructive, compact: true)).disabled(inUse)
                }
            }
        } else if runtime != "agy" && ai.signedIn(runtime) {
            ListCard {
                ListRow("Sign out of \(name)", note: signOutNote) {
                    Button("Sign Out…") { asking = .signOut }.buttonStyle(.ferb(.regular, compact: true))
                        .disabled(actions.runFerb == nil || output.running)
                }
                .help(output.lines.joined(separator: "\n"))
            }
        }
    }

    // MARK: Signing in

    @ViewBuilder private func accountRow(_ ai: AISnapshot, refused: RuntimeRefusal?) -> some View {
        let waiting = runtime == "codex" ? setup.signingIn : setup.claudeSigningIn
        let account = ai.signedIn(runtime) && refused == nil && !waiting ? ai.row(runtime)?.account : nil
        ListRow(account != nil ? "Signed in as" : "Account", note: account != nil ? nil : accountNote(ai, refused: refused, waiting: waiting)) {
            if waiting {
                SignInWaiting(setup: setup, runtime: runtime)
            } else if let account {
                RowValue(account)
            } else if !ai.signedIn(runtime) || refused?.account == "signed_out" {
                ActionButton(refused == nil ? "Sign In" : "Sign In Again", rank: .primary, compact: true) { signIn() }
            } else {
                RowValue("Signed in")
            }
        }
    }

    private func accountNote(_ ai: AISnapshot, refused: RuntimeRefusal?, waiting: Bool) -> RowNote? {
        if waiting { return .working("Waiting for your browser…") }
        if case .signingIn? = action, let line = setup.aiMessage, !ai.signedIn(runtime) { return .failed(line) }
        if let refused { return .failed(AILines.refused(runtime, refused)) }
        return .plain(ai.signedIn(runtime) ? AILines.kind(runtime) : "Not signed in")
    }

    private func signIn() {
        action = .signingIn(runtime)
        if runtime == "codex" { setup.signInWithChatGPT() } else { Task { await setup.signInWithClaude() } }
    }

    private func use() {
        guard !busy else { return }
        action = .switching(runtime)
        busy = true
        Task {
            await AIUse.use(runtime, setup)
            busy = false
        }
    }

    private func useNote(_ ai: AISnapshot) -> RowNote {
        if case .switching? = action {
            if busy { return .working(workingWords(setup.aiMessage ?? "Checking that \(name) answers…")) }
            if let line = setup.aiMessage { return ai.inUse(runtime) ? .done(line) : .failed(line) }
        }
        let current = ai.runtimesInUse.isEmpty ? "" : "; " + ProviderNames.list(ai.runtimesInUse) + " stays if it fails"
        return .plain("One small call first" + current)
    }

    // MARK: A key (APP-792)

    @ViewBuilder private func replaceRow(_ provider: APIProvider) -> some View {
        if replacing {
            ListRow("Replace the key", note: keyNote ?? .plain("The key is kept in your Keychain")) {
                HStack(spacing: Space.s) {
                    FerbKit.FerbField("Paste the new key", text: $key, secure: true).frame(width: 190)
                        .onSubmit { save(provider) }
                        .onExitCommand { replacing = false; key = "" }
                    Button("Cancel") { replacing = false; key = "" }.buttonStyle(.ferb(.quiet, compact: true))
                    ActionButton("Save", rank: .primary, compact: true) { save(provider) }.disabled(key.isEmpty)
                }
            }
        } else {
            ListRow("Replace the key", note: keyNote) {
                HStack(spacing: Space.s) {
                    if let again = unsaved, !busy {
                        ActionButton("Try Again", compact: true) { save(provider, again: again) }
                    }
                    Button("Replace…") { replacing = true; key = ""; unsaved = nil }.buttonStyle(.ferb(.regular, compact: true))
                }
            }
        }
    }

    private var keyNote: RowNote? {
        guard case .savingKey(let provider)? = action else { return nil }
        if busy { return .working(workingWords(setup.aiMessage ?? "Saving the key in your Keychain…")) }
        guard let line = setup.aiMessage else { return nil }
        return setup.ai?.inUse(provider.rawValue) == true ? .done(line) : .failed(line)
    }

    private func save(_ provider: APIProvider, again: String? = nil) {
        let entered = again ?? key
        guard !entered.isEmpty, !busy else { return }
        key = ""                                               // the field never keeps it
        unsaved = nil
        replacing = false
        action = .savingKey(provider)
        busy = true
        Task {
            if !(await setup.saveAPIKey(provider, key: entered)) { unsaved = entered }
            busy = false
        }
    }

    // MARK: Signing out and removing, asked first

    private var signOutNote: RowNote? {
        if output.running { return .working("Signing out") }
        if let signOutSaid { return signOutSaid }
        if actions.runFerb == nil { return .plain(OnlyInstalled.line) }
        if let other = takesOver { return .plain("FERB uses \(ProviderNames.name(other)) instead") }
        return .plain("FERB stops using your \(name) account here")
    }

    /// The provider FERB moves to when this account signs out while a step runs on it: the first other one it can use.
    private var takesOver: String? {
        guard let ai = setup.ai, ai.inUse(runtime) else { return nil }
        return AILines.connected(ai).first { $0 != runtime && ai.row($0)?.refused == nil && (ai.signedIn($0) || ai.usable($0)) }
    }

    private var ask: SettingsAsk? {
        switch asking {
        case .signOut?:
            let other = takesOver
            return SettingsAsk(id: "signOut:" + runtime, title: "Sign out of \(name)?",
                               message: "FERB stops using your \(name) account"
                                   + (other.map { " and uses \(ProviderNames.name($0)) instead" } ?? "")
                                   + ". You can sign in again any time.",
                               confirm: "Sign Out", working: "Signing out", destructive: false,
                               onCancel: { asking = nil },
                               act: {
                                   let flag = runtime == "codex" ? "--codex-logout" : "--claude-logout"
                                   let status = await output.runAndWait(["setup", flag], with: actions)
                                   // what the question said takes over does, checked with one small call (AIUse)
                                   if status == 0, let other { await AIUse.use(other, setup) }
                                   await setup.refreshAI()
                                   signOutSaid = status == 0 ? .done("Signed out of \(name).")
                                       : .failed(output.lines.last ?? "FERB couldn’t sign out of \(name).")
                                   asking = nil
                               })
        case .removeKey?:
            guard let provider = key_ else { return nil }
            return SettingsAsk(id: "removeKey:" + runtime, title: "Remove your \(provider.label) key?",
                               message: "FERB deletes it from your Keychain. You can paste it again any time.",
                               confirm: "Remove Key", working: "Removing",
                               onCancel: { asking = nil },
                               act: {
                                   await setup.removeAPIKey(provider)
                                   models.said["ai.addProvider"] = setup.aiMessage.map { line in
                                       line.contains("wasn't") ? .failed(line) : .done(line)
                                   }
                                   asking = nil
                                   selection.back()
                               })
        case nil:
            return nil
        }
    }
}

/// The code the Claude sign-in page shows when its own redirect couldn't finish: it goes to the daemon's waiting
/// sign-in and is never kept here (the field is a hidden one, cleared at once).
struct ClaudeCodeRow: View {
    @ObservedObject var setup: SetupModel
    @State private var code = ""

    var body: some View {
        ListRow("Code from the page", "Only if it shows one") {
            HStack(spacing: Space.s) {
                FerbKit.FerbField("Paste the code", text: $code, secure: true).frame(width: 170).onSubmit(send)
                ActionButton("Send", compact: true, action: send).disabled(code.isEmpty)
            }
        }
    }

    private func send() {
        guard !code.isEmpty else { return }
        let entered = code
        code = ""                                              // the field never keeps it
        Task { await setup.sendClaudeCode(entered) }
    }
}

// MARK: - AI › Add a provider

/// Connecting another provider: ChatGPT or Claude with an account, or an API key pasted into a hidden field that never
/// keeps it (APP-792, APP-593: it reaches the Keychain as one word or not at all). Saving a key uses it at once, after
/// one tiny call (as today's Save).
struct AddProviderPage: View {
    @ObservedObject var setup: SetupModel
    @State private var adding: APIProvider?
    @State private var key = ""
    /// A key the Keychain didn't take, held (never shown) for Try Again (MAC-21, APP-1165).
    @State private var unsaved: String?
    @State private var action: AIAction?
    @State private var busy = false

    var body: some View {
        Group {
            if let ai = setup.ai {
                ListCard("With an account") {
                    accountRow(ai, "codex")
                    accountRow(ai, "claude")
                    if setup.claudeSigningIn { ClaudeCodeRow(setup: setup) }
                }
                ListCard("With an API key") {
                    ForEach(APIProvider.allCases) { provider in keyRow(ai, provider) }
                }
            } else {
                SettingsWait(words: setup.daemonSilent ? "FERB isn’t answering yet" : "Asking FERB which AI it uses",
                             working: !setup.daemonSilent)
            }
        }
        .modifier(AIRefresh(setup: setup))
    }

    private func accountRow(_ ai: AISnapshot, _ runtime: String) -> some View {
        let waiting = runtime == "codex" ? setup.signingIn : setup.claudeSigningIn
        return ListRow(ProviderNames.name(runtime), note: accountNote(ai, runtime, waiting: waiting)) {
            if waiting {
                SignInWaiting(setup: setup, runtime: runtime)
            } else if ai.signedIn(runtime) {
                RowValue("Connected")
            } else {
                Button("Sign In") {
                    action = .signingIn(runtime)
                    if runtime == "codex" { setup.signInWithChatGPT() } else { Task { await setup.signInWithClaude() } }
                }
                .buttonStyle(.ferb(.regular, compact: true))
            }
        }
    }

    private func accountNote(_ ai: AISnapshot, _ runtime: String, waiting: Bool) -> RowNote? {
        if waiting { return .working("Waiting for your browser…") }
        if case .signingIn(runtime)? = action, let line = setup.aiMessage {
            return ai.signedIn(runtime) ? .done(line) : .failed(line)
        }
        return nil
    }

    @ViewBuilder private func keyRow(_ ai: AISnapshot, _ provider: APIProvider) -> some View {
        if ai.signedIn(provider.rawValue) && adding != provider {
            ListRow(provider.label, note: savedNote(provider)) { RowValue("Key saved") }
        } else if adding == provider {
            ListRow(provider.label, note: savedNote(provider) ?? .plain("The key is kept in your Keychain")) {
                HStack(spacing: Space.s) {
                    // APP-792: a key is never shown, not even in part: the field is a hidden one
                    FerbKit.FerbField("Paste your API key", text: $key, secure: true).frame(width: 220)
                        .onSubmit { save(provider) }
                        .onExitCommand { adding = nil; key = ""; unsaved = nil }
                    if let again = unsaved, key.isEmpty, !busy {
                        ActionButton("Try Again", compact: true) { save(provider, again: again) }
                    } else {
                        ActionButton("Save", rank: .primary, compact: true) { save(provider) }.disabled(key.isEmpty)
                    }
                }
            }
        } else {
            ListRow(provider.label, note: savedNote(provider)) {
                Button("Paste a Key…") { key = ""; adding = provider }.buttonStyle(.ferb(.regular, compact: true))
            }
        }
    }

    private func savedNote(_ provider: APIProvider) -> RowNote? {
        guard case .savingKey(provider)? = action else { return nil }
        if busy { return .working(workingWords(setup.aiMessage ?? "Saving the key in your Keychain…")) }
        guard let line = setup.aiMessage else { return nil }
        return setup.ai?.inUse(provider.rawValue) == true ? .done(line) : .failed(line)
    }

    private func save(_ provider: APIProvider, again: String? = nil) {
        let entered = again ?? key
        guard !entered.isEmpty, !busy else { return }
        key = ""                                               // the field never keeps it
        unsaved = nil
        action = .savingKey(provider)
        busy = true
        Task {
            if !(await setup.saveAPIKey(provider, key: entered)) { unsaved = entered }
            busy = false
            if setup.ai?.signedIn(provider.rawValue) == true { adding = nil }
        }
    }
}

// MARK: - AI › A model and effort for each step

/// A model and effort for each step on the provider it runs on now (RUN-432, APP-793, APP-881): the provider's own by
/// default, its list, or Other… for a typed one; the Planner's and Checker's default effort on their line.
struct StepsPage: View {
    @ObservedObject var setup: SetupModel

    var body: some View {
        Group {
            if let ai = setup.ai, !ai.runtimesInUse.isEmpty {
                ForEach(AISnapshot.roleOrder, id: \.self) { role in
                    if let runtime = ai.roles[role] {
                        ListCard("\(RoleCopy.label(role)) · on \(ProviderNames.name(runtime))") {
                            ModelEffortRows(setup: setup, runtime: runtime, role: role, resting: Self.note(role))
                        }
                        .id(role + "/" + runtime)
                    }
                }
            } else if setup.ai != nil {
                ListCard { ListRow("No role runs on a connection yet.", dimmed: true) }
            } else {
                SettingsWait(words: setup.daemonSilent ? "FERB isn’t answering yet" : "Asking FERB which AI it uses",
                             working: !setup.daemonSilent)
            }
        }
        .modifier(AIRefresh(setup: setup))
    }

    /// The default effort FERB gives a step when none is chosen (RUN-432), in FERB's words.
    static func note(_ role: String) -> RowNote? {
        switch role {
        case "orchestrator": return .plain("Default: low effort, so replies come quickly.")
        case "checker": return .plain("Default: high effort for a step that changed files")
        default: return .plain("The provider’s list, or Other… for a model id")
        }
    }
}

// MARK: - AI › Test results

/// Each call of the last test of each provider in use, as FERB's check lists them (T-1069, RUN-439), under that
/// provider, with when it was taken (APP-882).
struct TestResultsPage: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var setup: SetupModel

    var body: some View {
        let runtimes = (setup.ai?.runtimesInUse ?? []).filter { store.checkResults[$0] != nil }
        ForEach(runtimes, id: \.self) { runtime in
            if let result = store.checkResults[runtime] {
                ListCard("\(ProviderNames.name(runtime)) · \(setup.ai?.rolesText(runtime) ?? "") · tested at \(SetupDates.clock(result.at))") {
                    ForEach(Self.rows(result.lines), id: \.name) { row in
                        ListRow(row.name, note: row.ok ? .done(row.what) : .failed(row.fault)) { RowValue(row.facts) }
                            .help(row.help)
                    }
                    // one closing row under the last provider, for every test (the lab's summary row)
                    if runtime == runtimes.last { ListRow(Self.closing(runtimes.compactMap { store.checkResults[$0] }), note: limit(result)) }
                }
            }
        }
    }

    private func limit(_ result: CheckResult) -> RowNote? {
        guard let range = result.summary.range(of: "Each call is given up after ") else { return nil }
        return .plain(String(result.summary[range.lowerBound...]).trimmingCharacters(in: CharacterSet(charactersIn: ".")))
    }

    /// "5 of 5 checks passed on each. Cost: $0.0175." (or one result's own count).
    static func closing(_ results: [CheckResult]) -> String {
        let counts = Set(results.map { "\($0.lines.filter(\.ok).count) of \($0.lines.count)" })
        let cost = results.flatMap(\.lines).compactMap(\.cost).reduce(0, +)
        let costWords = results.flatMap(\.lines).contains { $0.cost != nil } ? String(format: " Cost: $%.4f.", cost) : ""
        if counts.count == 1, let count = counts.first {
            return "\(count) checks passed\(results.count > 1 ? " on each" : "").\(costWords)"
        }
        let passed = results.flatMap(\.lines).filter(\.ok).count, all = results.flatMap(\.lines).count
        return "\(passed) of \(all) checks passed.\(costWords)"
    }

    struct Row { let name, what, fault, facts, help: String; let ok: Bool }

    /// One row a call; the two tool-call shapes that ran inside the worker call are one row, "Both" when both worked.
    static func rows(_ lines: [ConnectionCheck.Line]) -> [Row] {
        var rows: [Row] = []
        let inside = lines.filter { !$0.partOf.isEmpty }
        for line in lines where line.partOf.isEmpty {
            let what = TestLines.checks(line.name)
            rows.append(Row(name: TestLines.callName(line.name), what: what.isEmpty ? "It answered" : what,
                            fault: line.detail.isEmpty ? "It didn’t answer" : line.detail, facts: TestLines.facts(line),
                            help: line.text, ok: line.ok))
            if line.name.hasPrefix("Worker call"), inside.count == 2 {
                let failed = inside.first { !$0.ok }
                rows.append(Row(name: "Tool calls, with and without arguments", what: "Ran inside the worker call",
                                fault: failed.map { $0.name + ($0.detail.isEmpty ? "" : ": " + $0.detail) } ?? "",
                                facts: failed == nil ? "Both" : "\(inside.filter(\.ok).count) of 2",
                                help: inside.map(\.text).joined(separator: "\n"), ok: failed == nil))
            }
        }
        if inside.count != 2 || !lines.contains(where: { $0.partOf.isEmpty && $0.name.hasPrefix("Worker call") }) {
            for line in inside {
                rows.append(Row(name: line.name, what: "Ran inside the \(line.partOf)",
                                fault: line.detail.isEmpty ? "It didn’t answer" : line.detail, facts: "", help: line.text, ok: line.ok))
            }
        }
        return rows
    }
}

/// A sign-in waiting on the owner's browser: Claude's row also offers its sign-in page (settings.thinking: Signing in to
/// Claude), then Cancel.
struct SignInWaiting: View {
    @ObservedObject var setup: SetupModel
    let runtime: String

    var body: some View {
        HStack(spacing: Space.s) {
            if runtime == "claude", setup.claudeSignIn?.url != nil {
                Button("Open the Sign-in Page") { setup.openClaudeSignInPage() }.buttonStyle(.ferb(.regular, compact: true))
            }
            Button("Cancel") {
                if runtime == "codex" { setup.cancelSignIn() } else { Task { await setup.cancelClaudeSignIn() } }
            }
            .buttonStyle(.ferb(.quiet, compact: true))
        }
    }
}
