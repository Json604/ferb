import AppKit
import Combine
import SwiftUI
import NotchCore
import FerbKit

// Settings → In place (T-1369, the redesign: "status is a place"): Settings' first tab answers one question, is
// everything FERB needs here, from FERB's real state: the background service, the FERB account, the AI provider's
// sign-in, the permissions, the browsers' pairing and the phone. Each problem is one row with one sentence and the one
// button that fixes it. The same facts light an amber lamp on each tab that needs the owner, and so on the sidebar's
// Settings (`store.settingsLamps`).

// MARK: - The models Settings keeps while the window lives

/// What Settings' pages keep between visits, made once per window (the window's `settingsHost`): the phone page's
/// model, the terminal switch, the stored data, the clean-up and the output of FERB.app's own `ferb` commands, the
/// drafts typed into the ignore lists, and macOS's answer for FERB.app's notifications.
@MainActor
final class SettingsModels: ObservableObject {
    let phone: PhoneSettingsModel
    /// Settings → Phone → Terminal sessions on your phone (T-1367): FERB.app's own `ferb` runs the hook's command.
    let terminal: TerminalSessionsModel
    let stored: StoredDataModel
    let cleanup = CleanupRunner()
    let aiOutput = FerbOutput()
    let advancedOutput = FerbOutput()
    let privacyDraft = PrivacySettingsDraft()
    /// macOS's answer for FERB.app's notifications (Sound), as last read; nil before the first read.
    @Published var notifications: GrantStatus?
    /// General › Sign in to FERB just signed the owner in: General's first card says so once.
    @Published var accountJustSignedIn = false
    /// A row's answer that outlives the page it was given on (a key removed one step in, said on the AI tab), by row.
    @Published var said: [String: RowNote] = [:]
    /// How FERB.app reads it: through setup's own permissions when FERB.app set them up, else macOS's.
    var readNotifications: () async -> GrantStatus
    /// macOS's own question about them, while it hasn't asked yet (MAC-13).
    var requestNotifications: () async -> GrantStatus

    /// Changes of everything Settings reads, forwarded: a view that watches these models answers each of them.
    private var forwarding: [AnyCancellable] = []

    init(store: FERBWindowStore, actions: FERBAppActions) {
        let stored = StoredDataModel(rpc: store.rpc)
        stored.turnDeleted = actions.turnDeleted
        stored.freshConversation = actions.freshConversation
        self.stored = stored
        // Settings → Phone (T-1205): the daemon's phone area, and the phone link's helper once S4 hands it over
        phone = PhoneSettingsModel(service: RPCPhoneService(daemon: store.rpc, link: actions.phoneLink))
        terminal = TerminalSessionsModel(run: actions.runFerb)
        let setup = actions.setup
        readNotifications = { await (setup?.app ?? SystemAppPermissions()).notifications() }
        requestNotifications = { await (setup?.app ?? SystemAppPermissions()).requestNotifications() }
        var sources: [AnyPublisher<Void, Never>] = [phone.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                                                    terminal.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                                                    cleanup.objectWillChange.map { _ in () }.eraseToAnyPublisher()]
        if let setup { sources.append(setup.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        if let account = actions.account { sources.append(account.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        if let login = actions.loginItems { sources.append(login.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        if let updates = actions.updates { sources.append(updates.objectWillChange.map { _ in () }.eraseToAnyPublisher()) }
        forwarding = sources.map { $0.sink { [weak self] in self?.objectWillChange.send() } }
    }

    func readNotificationsNow() async {
        notifications = await readNotifications()
    }
}

private struct SettingsModelsKey: EnvironmentKey {
    static let defaultValue: SettingsModels? = nil
}

extension EnvironmentValues {
    /// The window's Settings models (`settingsHost`); nil where Settings is drawn without its window (a test).
    var settingsModels: SettingsModels? {
        get { self[SettingsModelsKey.self] }
        set { self[SettingsModelsKey.self] = newValue }
    }
}

// MARK: - The window's host for Settings

extension View {
    /// FERB's window hosts Settings: its models for the window's life, the question a page holds open drawn over the
    /// whole window, and the lamps on the tabs (and so on the sidebar's Settings) kept to FERB's real state.
    func settingsHost(store: FERBWindowStore, actions: FERBAppActions) -> some View {
        modifier(SettingsHost(store: store, actions: actions))
    }
}

struct SettingsHost: ViewModifier {
    let store: FERBWindowStore
    let actions: FERBAppActions
    @StateObject private var own: SettingsModels
    /// Models given from outside the window (a test drawing a page in a state): they win over the window's own.
    @Environment(\.settingsModels) private var given

    init(store: FERBWindowStore, actions: FERBAppActions) {
        self.store = store
        self.actions = actions
        _own = StateObject(wrappedValue: SettingsModels(store: store, actions: actions))
    }

    func body(content: Content) -> some View {
        let models = given ?? own
        content
            .environment(\.settingsModels, models)
            .overlayPreferenceValue(SettingsAskKey.self) { ask in
                SettingsAskOverlay(ask: ask).animation(Motion.enter, value: ask?.id)
            }
            .background { SettingsLampsWatch(store: store, actions: actions, models: models) }
    }
}

/// Keeps `store.settingsLamps` to FERB's state: it reads the facts In place needs when the window shows and when FERB
/// comes forward (at most every 10 s), and recomputes the lamps whenever one of them changes anywhere (a page's own
/// reads included). Nothing here decides anything: each lamp is a fact FERB reported.
struct SettingsLampsWatch: View {
    let store: FERBWindowStore
    let actions: FERBAppActions
    let models: SettingsModels
    @State private var lastRead = Date.distantPast

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .task { await read() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await read() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                guard note.object is FERBAppWindow else { return }
                Task { await read() }
            }
            .onReceive(changes) { _ in DispatchQueue.main.async { recompute() } }
    }

    /// Every object whose change can light or put out a lamp (the models forward setup's, the account's, the phone's).
    private var changes: AnyPublisher<Void, Never> {
        models.objectWillChange.map { _ in () }.merge(with: store.objectWillChange.map { _ in () }).eraseToAnyPublisher()
    }

    private func read() async {
        guard Date().timeIntervalSince(lastRead) > 10 else { recompute(); return }
        lastRead = Date()
        actions.loginItems?.refresh()
        await models.readNotificationsNow()
        if let setup = actions.setup {
            await setup.refreshPermissions()
            await setup.refreshAI()
            await setup.refreshBrowsers()
        }
        await models.phone.load()
        recompute()
    }

    private func recompute() {
        let lamps = SettingsReport(store: store, actions: actions, models: models).lamps
        if store.settingsLamps != lamps { store.settingsLamps = lamps }
    }
}

// MARK: - What In place finds

/// One thing FERB needs from the owner, as In place shows it: one sentence and the one button that fixes it.
struct InPlaceProblem: Identifiable, Equatable {
    enum Fix: Equatable {
        case openLoginItems
        case signInToFERB
        case chooseAI
        case signIn(runtime: String)
        case grant(String)
        case restart
        case permissions
        case pairProfile(String)
        case browser(String, label: String)
        case answerPairing
        case phone(String, name: String)
        case showAgent
        /// APP-1165: AI › one provider's page (a refused key is replaced there), FERB's own Notifications pane, and a
        /// browser profile's FERB page opened in it (an extension too old to pair, or one added and off).
        case provider(String)
        case notifications
        case openProfile(String)
    }

    let id: String
    let title: String
    let note: RowNote
    let button: String
    let fix: Fix
    /// The tab that fixes it lights its lamp.
    let tab: SettingsTab
    /// Said once it is fixed, on the answer's line ("Screen Recording is on").
    var fixed: String?
    /// A working step of it under way: its button is the way round it.
    var working = false
    /// Its title and line when it is not the card's first row among several ("Let FERB see your screen" ·
    /// "Screen Recording is off"); nil keeps the title and quiets the line.
    var among: (title: String, line: String)?

    static func == (a: InPlaceProblem, b: InPlaceProblem) -> Bool {
        a.id == b.id && a.title == b.title && a.note == b.note && a.button == b.button && a.fix == b.fix && a.tab == b.tab
            && a.fixed == b.fixed && a.working == b.working && a.among?.title == b.among?.title && a.among?.line == b.among?.line
    }
}

/// What In place reads, put together: the problems in the order they matter, the five things with their values, and
/// the tabs that need the owner. Built from what FERB last reported; never a default.
@MainActor
struct SettingsReport {
    let store: FERBWindowStore
    let actions: FERBAppActions
    let models: SettingsModels

    /// FERB's background service didn't answer the last read.
    var silent: Bool { actions.setup?.daemonSilent ?? false }
    /// Nothing read yet.
    var loading: Bool {
        guard let setup = actions.setup else { return false }
        return !setup.daemonSilent && setup.permissions == nil && setup.ai == nil
    }
    var testCopy: Bool { actions.setup == nil }

    var problems: [InPlaceProblem] {
        var found: [InPlaceProblem] = []
        if let setup = actions.setup, setup.serviceNeedsApproval {
            found.append(InPlaceProblem(id: "service", title: "FERB’s background service is off",
                                        note: .asks("macOS wants your OK: switch FERB on in Login Items"),
                                        button: "Open Login Items…", fix: .openLoginItems, tab: .inPlace))
        }
        if let account = actions.account, account.state == .signedOut {
            if let ended = account.ended {
                found.append(InPlaceProblem(id: "account", title: "Sign in to FERB again", note: .failed(AccountLines.ended(ended)),
                                            button: "Sign In…", fix: .signInToFERB, tab: .general,
                                            fixed: "You’re signed in to FERB"))
            } else {
                found.append(InPlaceProblem(id: "account", title: "Sign in to FERB",
                                            note: .asks(firstSentence(AccountWords.sameAccount)),
                                            button: "Sign In…", fix: .signInToFERB, tab: .general,
                                            fixed: "You’re signed in to FERB"))
            }
        }
        if let ai = actions.setup?.ai {
            if ai.runtimesInUse.isEmpty {
                found.append(InPlaceProblem(id: "ai", title: "Choose a provider",
                                            note: .asks(AILines.nothingToThinkWith), button: "Choose…", fix: .chooseAI,
                                            tab: .ai, fixed: "FERB has a provider now"))
            } else if case let (runtime, refused)? = AILines.refusal(ai) {
                let name = ProviderNames.name(runtime)
                if refused.account == "usage_limit" {
                    found.append(InPlaceProblem(id: "ai", title: "\(name)’s usage limit is reached",
                                                note: .asks("FERB’s calls are refused until it resets"), button: "Choose…",
                                                fix: .chooseAI, tab: .ai, fixed: "\(name) answers again"))
                } else if runtime == "codex" || runtime == "claude" {
                    found.append(InPlaceProblem(id: "ai", title: "Sign in to \(name) again",
                                                note: .asks("FERB has no AI to use until you do"), button: "Sign In",
                                                fix: .signIn(runtime: runtime), tab: .ai, fixed: "You’re signed in to \(name)"))
                } else if refused.account == "signed_out", APIProvider(rawValue: runtime) != nil {
                    // MAC-9 (APP-1165): the provider refused the key itself: straight to replacing it
                    found.append(InPlaceProblem(id: "ai", title: "\(name) refused FERB’s last call",
                                                note: .asks(refused.text()), button: "Replace Key…",
                                                fix: .provider(runtime), tab: .ai, fixed: "\(name) answers again"))
                } else {
                    found.append(InPlaceProblem(id: "ai", title: "\(name) refused FERB’s last call",
                                                note: .asks(refused.text()), button: "Choose…", fix: .chooseAI, tab: .ai,
                                                fixed: "\(name) answers again"))
                }
            }
        }
        if let setup = actions.setup {
            let missing = PermissionsReport.open(setup)
            if missing.count == 1, let row = missing.first {
                found.append(PermissionsReport.problem(row, setup: setup))
            } else if missing.count > 1 {
                found.append(InPlaceProblem(id: "permissions", title: "\(missing.count) permissions are off",
                                            note: .asks(joinedWords(missing.map { PermissionCopy.label($0.id) }) + " need you"),
                                            button: "Allow…", fix: .permissions, tab: .permissions,
                                            fixed: "Every permission is on"))
            }
        }
        if models.notifications == .denied {
            // MAC-13 (APP-1165): FERB's own Notifications pane, not only a lamp
            found.append(InPlaceProblem(id: "notifications", title: "Notifications from FERB are off",
                                        note: .asks("Off in macOS, so FERB can’t tell you when it needs you"),
                                        button: "Open Settings…", fix: .notifications, tab: .sound,
                                        fixed: "Notifications from FERB are on"))
        }
        if let request = pairingRequest {
            found.append(InPlaceProblem(id: "pairing", title: PhoneLines.wantsToPair(request), note: .asks("Compare its code and answer"),
                                        button: "Answer…", fix: .answerPairing, tab: .phone))
        }
        if let browsers = actions.setup?.browsers {
            for browser in browsers.browsers {
                guard let profile = browser.profiles.first(where: { !$0.ferbIdentity && ($0.needsAttention || $0.staleKey) })
                else { continue }
                let pairable = profile.offersPair && !profile.tooOld
                found.append(InPlaceProblem(id: "browser:" + profile.id,
                                            title: profile.tooOld ? "Update FERB’s extension in \(browser.label)"
                                                : "Pair \(browser.label) again",
                                            note: .asks(BrowserLines.attention(profile, named: true)),
                                            button: pairable ? "Pair" : "Details…",
                                            fix: pairable ? .pairProfile(profile.id) : .browser(browser.browser, label: browser.label),
                                            tab: .browsers, fixed: "\(browser.label) is paired"))
            }
        }
        return found
    }

    /// A phone waiting for the owner's Yes on this Mac.
    var pairingRequest: PairRequest? {
        if case .asking(let request, _) = models.phone.pairing { return request }
        return nil
    }

    /// The tabs that need the owner now, In place first whenever any of its problems stands.
    var lamps: Set<SettingsTab> {
        var lamps = Set(problems.map(\.tab))
        if !problems.isEmpty { lamps.insert(.inPlace) }
        if let account = actions.account, account.state == .signedOut { lamps.insert(.general) }
        if actions.loginItems?.needsApproval == true { lamps.insert(.general) }
        if case .asking? = actions.updates?.status { lamps.insert(.general) }
        if models.notifications == .denied || models.notifications == .notDetermined { lamps.insert(.sound) }
        if models.phone.screenUse?.active == true { lamps.insert(.phone) }
        if pairingRequest != nil { lamps.insert(.phone) }
        if let handover = models.phone.link?.handover, handover.closed, handover.phonesWaiting > 0 { lamps.insert(.phone) }
        if DataLines.cleanupWaits(store) { lamps.insert(.data) }
        return lamps
    }

    // MARK: The five things, with their values in words

    var accountValue: String? {
        guard let account = actions.account else { return nil }
        switch account.state {
        case .unknown: return nil
        case .signedOut: return "Not signed in"
        case .signedIn(let info):
            return info.providerWords.isEmpty ? "Signed in" : "Signed in " + info.providerWords
        }
    }

    var aiValue: String? {
        guard let ai = actions.setup?.ai else { return nil }
        return ai.runtimesInUse.isEmpty ? "Nothing yet" : ProviderNames.list(ai.runtimesInUse)
    }

    var permissionsValue: String? {
        guard let setup = actions.setup, setup.permissions != nil else { return nil }
        let missing = PermissionsReport.missing(setup)
        switch missing.count {
        case 0: return "All allowed"
        case 1: return PermissionCopy.label(missing[0].id) + " off"
        default: return "\(missing.count) off"
        }
    }

    var browsersValue: String? {
        guard let snapshot = actions.setup?.browsers else { return nil }
        if snapshot.browsers.isEmpty { return "None found" }
        if let broken = snapshot.browsers.first(where: { $0.profiles.contains { !$0.ferbIdentity && ($0.needsAttention || $0.staleKey) } }) {
            return "\(broken.label) not paired"
        }
        let paired = snapshot.browsers.filter { $0.profiles.contains { $0.state == .paired } }.map(\.label)
        return paired.isEmpty ? "None paired" : joinedWords(paired)
    }

    var phoneValue: String? {
        let phone = models.phone
        guard phone.loaded else { return nil }
        if !phone.hasLink && phone.phones.isEmpty { return "Not in this version" }
        switch phone.phones.count {
        case 0: return "None paired"
        case 1: return phone.phones[0].name
        default: return "\(phone.phones.count) phones"
        }
    }
}

/// "Use the same account on your Mac and your phone" from FERB's sentence, for a row's line.
func firstSentence(_ words: String) -> String {
    let first = words.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? words
    return first.trimmingCharacters(in: .whitespaces)
}

// MARK: - The tab

struct InPlaceTab: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions
    @ObservedObject var models: SettingsModels
    @ObservedObject var phone: PhoneSettingsModel
    /// What was fixed while the page showed, said on the answer's line.
    @State private var fixed: String?

    init(store: FERBWindowStore, selection: FERBWindowSelection, actions: FERBAppActions, models: SettingsModels) {
        self.store = store
        self.selection = selection
        self.actions = actions
        self.models = models
        self.phone = models.phone
    }

    var body: some View {
        Group {
            if actions.setup == nil {
                SettingsTestCopy()
                rows(SettingsReport(store: store, actions: actions, models: models), dimmed: true)
            } else {
                content
            }
        }
        .task {
            if phone.loaded == false { await phone.load() }
        }
    }

    @ViewBuilder private var content: some View {
        let report = SettingsReport(store: store, actions: actions, models: models)
        if report.loading {
            ListCard { ListRow("Checking what FERB needs", note: .working("Account, AI, permissions, browsers, phone")) }
            SettingsLoadingCard(names: ["Your account", "AI", "Permissions", "Browsers", "Phone"])
        } else if report.silent {
            ListCard {
                ListRow("FERB isn’t answering", note: .working("It’s starting again by itself; these fill in when it’s back"))
            }
            rows(report, dimmed: true)
        } else {
            answer(report.problems)
                .onChange(of: report.problems) { old, new in
                    if let gone = old.first(where: { was in !new.contains { $0.id == was.id } }), new.isEmpty {
                        fixed = gone.fixed
                    } else if !new.isEmpty {
                        fixed = nil
                    }
                }
            rows(report, dimmed: false)
        }
    }

    /// The first card answers the tab's question: neutral when all is well; amber with its one button when something
    /// needs the owner; a row each when several do, the most important first and the only primary.
    @ViewBuilder private func answer(_ problems: [InPlaceProblem]) -> some View {
        if problems.isEmpty {
            ListCard {
                if let fixed {
                    ListRow("Everything FERB needs is here", note: .done(fixed))
                } else {
                    ListRow("Everything FERB needs is here", "It checks again by itself whenever something changes")
                }
            }
        } else {
            ListCard(tint: .asks) {
                ForEach(Array(problems.enumerated()), id: \.element.id) { index, problem in
                    let first = index == 0 || problems.count == 1
                    ListRow(first ? problem.title : (problem.among?.title ?? problem.title),
                            note: first ? problem.note : (problem.among.map { .plain($0.line) } ?? quiet(problem.note))) {
                        Button(problem.button) { fix(problem) }
                            .buttonStyle(.ferb(index == 0 && !problem.working ? .primary : (problem.working ? .quiet : .regular),
                                               compact: true))
                    }
                }
            }
        }
    }

    /// A later problem's line stays plain, so the card has one voice: the first row's.
    private func quiet(_ note: RowNote) -> RowNote {
        switch note {
        case .asks(let words): return .plain(words)
        default: return note
        }
    }

    @ViewBuilder private func rows(_ report: SettingsReport, dimmed: Bool) -> some View {
        ListCard {
            thing("Your account", report.accountValue, dimmed: dimmed) { open(.general) }
            thing("AI", report.aiValue, dimmed: dimmed) { open(.ai) }
            thing("Permissions", report.permissionsValue, dimmed: dimmed) { open(.permissions) }
            thing("Browsers", report.browsersValue, dimmed: dimmed) { open(.browsers) }
            thing("Phone", report.phoneValue, dimmed: dimmed) { open(.phone) }
        }
    }

    private func thing(_ title: String, _ value: String?, dimmed: Bool, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            ListRow(title, dimmed: dimmed) {
                if dimmed { RowChevron() } else if let value { RowChevron(value) } else { Skeleton(width: 90, height: 10) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(SinkOnly())
        .pointingHand()
        .accessibilityLabel(title + (value.map { ", " + $0 } ?? ""))
    }

    private func open(_ tab: SettingsTab, inside: SettingsInside? = nil) {
        withAnimation(Motion.panel) {
            selection.settingsTab = tab
            selection.inside = inside
        }
    }

    private func fix(_ problem: InPlaceProblem) {
        problem.perform(actions: actions, open: open)
    }
}

extension InPlaceProblem {
    /// What its one button does, wherever it shows: In place, and the chat's alert for it (owner, 2026-12-04).
    @MainActor
    func perform(actions: FERBAppActions, open: (SettingsTab, SettingsInside?) -> Void) {
        guard let setup = actions.setup else { return }
        switch fix {
        case .openLoginItems: setup.openLoginItems()
        case .signInToFERB: open(.general, .signIn)
        case .chooseAI: open(.ai, nil)
        case .signIn(let runtime):
            if runtime == "codex" { setup.signInWithChatGPT() } else { Task { await setup.signInWithClaude() } }
            open(.ai, nil)
        case .grant(let id):
            if let row = setup.allRows.first(where: { $0.id == id }) { Task { await setup.grant(row) } }
        case .restart: Task { await setup.restartService() }
        case .permissions: open(.permissions, nil)
        case .pairProfile(let id):
            if let (_, profile) = setup.browserProfile(id) { Task { await setup.pairProfile(profile) } }
        case .browser(let name, let label): open(.browsers, .browser(name, label: label))
        case .answerPairing: open(.phone, .pair)
        case .phone(let id, let name): open(.phone, .phone(id, name: name))
        case .showAgent: setup.showAgentApp()
        case .provider(let runtime): open(.ai, .provider(runtime))
        case .notifications: actions.openNotificationSettings()
        case .openProfile(let id):
            if let (_, profile) = setup.browserProfile(id) { Task { await setup.addExtension(profile, watch: false) } }
        }
    }
}

/// What the Permissions tab and In place say about a missing permission.
@MainActor
enum PermissionsReport {
    /// Every permission FERB needs that is off or not asked yet (all are required, APP-508, APP-925), in setup's order.
    static func missing(_ setup: SetupModel) -> [PermissionRow] {
        let rows = setup.setupRows
        let order = SetupModel.allowAllSequence
        return rows.filter { $0.status == .denied || $0.status == .notDetermined }
            .sorted { (order.firstIndex(of: $0.id) ?? 99) < (order.firstIndex(of: $1.id) ?? 99) }
    }

    /// One missing permission as In place's one row.
    static func problem(_ row: PermissionRow, setup: SetupModel) -> InPlaceProblem {
        let label = PermissionCopy.label(row.id)
        let fixed = label + (row.id == "notifications" ? " are on" : " is on")
        let words = PermissionLines.consequence(row.id)
        let among = (title: words.let, line: PermissionLines.off(row))
        if row.restartNeeded {
            return InPlaceProblem(id: "permission:" + row.id, title: "\(label) needs a restart",
                                  note: .asks(PermissionLines.restartNeeded), button: "Restart FERB", fix: .restart,
                                  tab: .permissions, fixed: fixed)
        }
        if setup.askedRows.contains(row.id) && row.process == "daemon" && row.id != "full_disk_access" {
            return InPlaceProblem(id: "permission:" + row.id, title: words.cant,
                                  note: .working(PermissionLines.switchOn), button: "Not in the list?",
                                  fix: .showAgent, tab: .permissions, fixed: fixed, working: true, among: among)
        }
        return InPlaceProblem(id: "permission:" + row.id, title: words.cant,
                              note: .asks(PermissionLines.off(row) + ", so " + words.so), button: "Allow", fix: .grant(row.id),
                              tab: .permissions, fixed: fixed, among: among)
    }
}
