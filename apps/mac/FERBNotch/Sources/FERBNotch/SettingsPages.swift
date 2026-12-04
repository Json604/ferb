import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// Settings in FERB's window (T-1369, APP-1161: Settings as tabs): the chosen tab's cards, or the page one step inside
/// it. `SettingsFrame` (FERBWindow.swift) draws the title, the ten tabs and the way back around it. A row is a name, at
/// most one line under it, and one control at its end; the line is where the row answers.
struct SettingsView: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions
    /// The window's models (its `settingsHost`); a Settings drawn without the window keeps its own.
    @Environment(\.settingsModels) private var shared
    @StateObject private var own: SettingsModels

    init(store: FERBWindowStore, selection: FERBWindowSelection, actions: FERBAppActions) {
        self.store = store
        self.selection = selection
        self.actions = actions
        _own = StateObject(wrappedValue: SettingsModels(store: store, actions: actions))
    }

    var body: some View {
        let models = shared ?? own
        Group {
            switch selection.settingsTab {
            case .inPlace:
                InPlaceTab(store: store, selection: selection, actions: actions, models: models)
            case .general:
                if selection.inside == .account, let account = actions.account {
                    AccountPage(account: account)
                } else if selection.inside == .signIn, let account = actions.account {
                    SignInPage(account: account, selection: selection, models: models)
                } else {
                    GeneralTab(selection: selection, actions: actions, models: models)
                }
            case .notch:
                NotchTab(cursor: actions.cursor, hotKeys: actions.hotKeys, onHoverEnabledChange: actions.setHoverEnabled)
            case .sound:
                if selection.inside == .sounds {
                    IndividualSoundsPage(feedback: actions.feedback)
                } else {
                    SoundTab(store: store, feedback: actions.feedback, selection: selection, models: models,
                             openSettings: actions.openNotificationSettings)
                }
            case .ai:
                if let setup = actions.setup { ai(setup, models) } else { TestCopyTab(tab: .ai) }
            case .browsers:
                if let setup = actions.setup {
                    BrowsersSection(setup: setup, selection: selection, models: models)
                } else {
                    TestCopyTab(tab: .browsers)
                }
            case .permissions:
                if let setup = actions.setup {
                    PermissionsSection(setup: setup, selection: selection)
                } else {
                    TestCopyTab(tab: .permissions)
                }
            case .phone:
                PhoneSection(model: models.phone, terminal: models.terminal, selection: selection)
            case .data:
                data(models)
            case .about:
                about(models)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func ai(_ setup: SetupModel, _ models: SettingsModels) -> some View {
        if let runtime = selection.inside?.value("provider") {
            ProviderPage(setup: setup, selection: selection, models: models, output: models.aiOutput, actions: actions,
                         runtime: runtime)
                .id(runtime)
        } else if selection.inside == .addProvider {
            AddProviderPage(setup: setup)
        } else if selection.inside == .steps {
            StepsPage(setup: setup)
        } else if selection.inside == .testResults {
            TestResultsPage(store: store, setup: setup)
        } else {
            AITab(store: store, setup: setup, selection: selection, models: models)
        }
    }

    @ViewBuilder private func data(_ models: SettingsModels) -> some View {
        switch selection.inside {
        case .everythingStored?: StoredDataSettingsPage(model: models.stored)
        case .keeping?: KeepingPage(store: store)
        case .ignores?: IgnoresPage(store: store, draft: models.privacyDraft)
        case .assistants?: AssistantsPage(store: store, selection: selection)
        case .putBack?: PutBackPage(store: store)
        case .secrets?: SecretsPage(store: store)
        case .projects?: ProjectsPage(store: store)
        case .cleanup?: CleanupPage(store: store, cleanup: models.cleanup, actions: actions)
        default: DataTab(store: store, selection: selection, models: models, actions: actions)
        }
    }

    @ViewBuilder private func about(_ models: SettingsModels) -> some View {
        switch selection.inside {
        case .advanced?: AdvancedPage(store: store, actions: actions, output: models.advancedOutput)
        case .itself?: AboutItselfPage(store: store)
        case .shortcuts?: ShortcutsPage()
        case .acknowledgements?: AcknowledgementsPage()
        case let page? where [SettingsInside.everyday.id, SettingsInside.settingUp.id, SettingsInside.upkeep.id].contains(page.id):
            HowToPage(page: page)
        default: AboutTab(store: store, selection: selection, actions: actions)
        }
    }
}

/// A tab in a test copy of FERB (a development build): its settings are set in the installed FERB.app, said once at
/// the top, with the tab's own rows dimmed under it (settings.thinking, settings.browsers, re.window.permissions: Test
/// copy). A test copy reads nothing from the installed FERB, so the rows carry no values.
struct TestCopyTab: View {
    let tab: SettingsTab
    var body: some View {
        switch tab {
        case .permissions:
            ListCard { ListRow("This is a test copy of FERB", OnlyInstalled.line) }
            ListCard { ListRow("Allowed", dimmed: true) { RowChevron() } }
        case .browsers:
            SettingsTestCopy()
            ListCard {
                ListRow("Pair the profiles that are ready", dimmed: true) {
                    Button("Pair All") {}.buttonStyle(.ferb(.regular, compact: true)).disabled(true)
                }
            }
            ListCard {
                ListRow("FERB’s own Google account", "For its own sign-ups and codes, so it never needs yours", dimmed: true) {
                    RowChevron()
                }
                ListRow("Your profile for tasks", "When a task needs your own sign-ins, FERB browses as you here", dimmed: true)
            }
        default:
            SettingsTestCopy()
            ListCard {
                ListRow("Provider", dimmed: true)
                ListRow("Model", dimmed: true)
                ListRow("Effort", dimmed: true)
            }
            ListCard("Your accounts and keys") { ListRow("Add a provider", dimmed: true) { RowChevron() } }
            ListCard {
                ListRow("A model and effort for each step", "Planning, doing and checking can each have their own", dimmed: true) {
                    RowChevron()
                }
                ListRow("Test the connection", "Five small calls, about a cent", dimmed: true) {
                    Button("Test") {}.buttonStyle(.ferb(.regular, compact: true)).disabled(true)
                }
            }
        }
    }
}

/// Settings → Browsers and its pages: the rows re-read every 3 s while any of them shows (APP-883), FERB's own account
/// read once, and a wait for an extension ends when they go.
struct BrowsersSection: View {
    @ObservedObject var setup: SetupModel
    @ObservedObject var selection: FERBWindowSelection
    @ObservedObject var models: SettingsModels

    var body: some View {
        Group {
            if let name = selection.inside?.value("browser") {
                BrowserPage(setup: setup, name: name)
            } else if selection.inside == .ownAccount {
                OwnAccountPage(setup: setup, selection: selection, models: models)
            } else {
                BrowsersTab(setup: setup, selection: selection, models: models)
            }
        }
        .task { await setup.refreshIdentity() }
        .onAppear { setup.startPolling(.browsers, every: .seconds(3)) }
        .onDisappear { setup.stopPolling(); setup.stopWatchingForExtension() }
    }
}

/// Settings → Permissions and its page: each row as FERB's background service (or FERB.app) itself sees it, re-read
/// every 2 s while shown; coming back from System Settings checks a switch that needs a restart (APP-598, APP-921).
struct PermissionsSection: View {
    @ObservedObject var setup: SetupModel
    @ObservedObject var selection: FERBWindowSelection

    var body: some View {
        Group {
            if selection.inside == .allowed {
                AllowedPermissionsPage(setup: setup)
            } else {
                PermissionsTab(setup: setup, selection: selection)
            }
        }
        .onAppear { setup.startPolling(.permissions) }
        .onDisappear { setup.stopPolling() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await setup.cameBack() }
        }
    }
}

// MARK: - A pop-up at a row's end

/// One choice in a Settings pop-up.
struct SettingsChoice<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var note: String?
    /// A line in the menu after this choice.
    var lineAfter = false
    var id: Value { value }
    init(_ value: Value, _ title: String, note: String? = nil, lineAfter: Bool = false) {
        self.value = value
        self.title = title
        self.note = note
        self.lineAfter = lineAfter
    }
}

/// What a Settings pop-up offers after its choices, under a line: "Other…", "Add a provider…", "Delete…".
struct SettingsMenuAction: Identifiable {
    let title: String
    var destructive = false
    let run: () -> Void
    var id: String { title }
    init(_ title: String, destructive: Bool = false, run: @escaping () -> Void) {
        self.title = title
        self.destructive = destructive
        self.run = run
    }
}

/// A pop-up at a row's end showing its current value (the kit's RowMenu): a click opens the Mac's own menu with a tick
/// on the current choice and the other actions under a line. It brightens under the pointer through the AppKit hover
/// source, in the window as in FERB's panels.
struct SettingsPicker<Value: Hashable>: View {
    private var groups: [[SettingsChoice<Value>]] {
        var all: [[SettingsChoice<Value>]] = [[]]
        for choice in choices {
            all[all.count - 1].append(choice)
            if choice.lineAfter { all.append([]) }
        }
        return all.filter { !$0.isEmpty }
    }

    let shown: String
    var label = ""
    @Binding var selection: Value
    let choices: [SettingsChoice<Value>]
    var actions: [SettingsMenuAction] = []
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Menu {
            // a choice marked `lineAfter` closes its group: a line, then the next (settings.thinking's effort menu)
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider() }
                Picker(label, selection: $selection) {
                    ForEach(group) { choice in
                        Text(choice.note.map { "\(choice.title) — \($0)" } ?? choice.title).tag(choice.value)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if !actions.isEmpty {
                Divider()
                ForEach(actions) { action in
                    Button(action.title, role: action.destructive ? .destructive : nil, action: action.run)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(shown).font(.system(size: 12, weight: .medium)).foregroundStyle(Tone.text).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Tone.textFaint)
            }
            .padding(.horizontal, 10)
            .frame(height: Metric.control - 2)
            .background(hovered && enabled ? Tone.fill3 : Tone.fill2, in: Radius.shape(Radius.control))
            .contentShape(Radius.shape(Radius.control))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .ferbHover(pointing: enabled, label: "menu") { hovered = $0 }
        .animation(Motion.hover, value: hovered)
        .accessibilityLabel(label)
        .accessibilityValue(shown)
    }
}

// MARK: - FERB.app's own `ferb`

/// Output of FERB.app's own `ferb` commands run from Settings (plan C's runner): each line as it arrives, then the exit
/// status. Uninstall runs plan F's hook first.
@MainActor
final class FerbOutput: ObservableObject {
    @Published private(set) var lines: [String] = []
    @Published private(set) var status: Int32?
    @Published private(set) var running = false

    /// `keeping`: lines already shown that stay above the command's own (the daemon's browser-file step, DMN-598).
    func run(_ arguments: [String], with actions: FERBAppActions, keeping: [String] = [], then: (() -> Void)? = nil) {
        guard let runFerb = actions.runFerb else { return }
        lines = keeping
        status = nil
        running = true
        let started = runFerb(arguments, { [weak self] line in self?.lines.append(line) },
                              { [weak self] code in
                                  self?.status = code
                                  self?.running = false
                                  then?()
                              })
        if !started {
            running = false
            lines = keeping + ["FERB is already running a setup step; try again when it finishes."]
        }
    }

    /// `run`, waited for: its exit status, or nil when it didn't start (another setup step runs, or no runner here).
    func runAndWait(_ arguments: [String], with actions: FERBAppActions) async -> Int32? {
        guard actions.runFerb != nil else { return nil }
        return await withCheckedContinuation { continuation in
            var resumed = false
            run(arguments, with: actions) { [weak self] in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: self?.status)
            }
            if !running && !resumed {
                resumed = true
                continuation.resume(returning: nil)
            }
        }
    }

    /// DMN-598: first the background service, which holds Full Disk Access, removes FERB's files from the browsers'
    /// folders (`removeBrowserFiles`); then the service is turned off (`beforeUninstall`, APP-5); then `ferb uninstall`,
    /// told to leave the browsers' folders alone when the service already removed everything there. Each step's lines
    /// stay shown.
    func uninstall(with actions: FERBAppActions, purge: Bool = false) {
        guard actions.beforeUninstall != nil || actions.removeBrowserFiles != nil else {
            run(Self.uninstallArguments(purge: purge), with: actions)
            return
        }
        guard !running else { return }
        lines = []
        status = nil
        running = true
        Task { @MainActor in
            var skipBrowserFiles = false
            if let removeBrowserFiles = actions.removeBrowserFiles {
                let removal = await removeBrowserFiles()
                lines = removal.lines
                skipBrowserFiles = removal.done
            }
            let refused = await actions.beforeUninstall?()   // the background service off, waited for
            running = false
            if let refused { lines += [refused]; return }
            run(Self.uninstallArguments(purge: purge, skipBrowserFiles: skipBrowserFiles), with: actions,
                keeping: lines)
        }
    }

    /// `ferb uninstall`, or with everything deleted after the owner's one Yes here (`--purge --yes`);
    /// `--skip-browser-files` once the background service removed FERB's browser files (DMN-598).
    static func uninstallArguments(purge: Bool, skipBrowserFiles: Bool = false) -> [String] {
        (purge ? ["uninstall", "--purge", "--yes"] : ["uninstall"]) + (skipBrowserFiles ? ["--skip-browser-files"] : [])
    }
}

// MARK: - Data's drafts and clean-up

/// Data → Apps and sites FERB ignores: the words typed into each list, kept until FERB has them (APP-637).
@MainActor
final class PrivacySettingsDraft: ObservableObject {
    let apps = SettingsListDraft()
    let sites = SettingsListDraft()
}

/// The one-time clean-up's runner (STORE-402): `ferb setup --cleanup` lists what it removes; OK runs it with the digest
/// of exactly that list (`--ok`), the daemon stopped meanwhile; then the result.
@MainActor
final class CleanupRunner: ObservableObject {
    enum Phase: Equatable { case idle, reading, plan(CleanupPlan), running, done(CleanupResult), failed(String) }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var lines: [String] = []
    /// The plan last read, kept while it runs so its page still lists what it removes.
    @Published private(set) var plan: CleanupPlan?
    /// ST-G45: the newest count line of the run (kept out of `lines`, so it is never read as words or as the result).
    @Published private(set) var progress: CleanupProgress?

    func preview(with actions: FERBAppActions) {
        guard let runFerb = actions.runFerb else { return }
        phase = .reading
        lines = []
        let started = runFerb(["setup", "--cleanup"], { [weak self] line in self?.lines.append(line) }) { [weak self] status in
            guard let self else { return }
            if let plan = CleanupPlan(FerbJSON.last(self.lines)), status == 0 {
                self.plan = plan
                self.phase = .plan(plan)
            } else {
                self.phase = .failed(self.lines.last ?? "FERB couldn’t read what the clean-up would remove.")
            }
        }
        if !started { phase = .failed("FERB is already running a setup step; try again when it finishes.") }
    }

    func apply(_ plan: CleanupPlan, with actions: FERBAppActions) {
        guard let runFerb = actions.runFerb, let arguments = plan.applyArguments else { return }
        phase = .running
        lines = []
        progress = nil
        let started = runFerb(arguments, { [weak self] line in self?.receive(line) }) { [weak self] status in
            guard let self else { return }
            self.phase = .done(CleanupResult(FerbJSON.last(self.lines), status: status))
        }
        if !started { phase = .failed("FERB is already running a setup step; try again when it finishes.") }
    }

    /// A line of the run: a count line moves the count; anything else is the run's words.
    func receive(_ line: String) {
        if let count = CleanupProgress(line: line) { progress = count } else { lines.append(line) }
    }
}

/// A setting FERB didn't give (its read failed): "Unknown" instead of a default that reads as the setting (APP-884).
/// Settings' own pages draw this as a skeleton; the Memory page's import switches still use this.
struct KnownToggle: View {
    let title: String
    let isOn: Binding<Bool>
    let known: Bool

    var body: some View {
        if known { Toggle(title, isOn: isOn) }
        else { LabeledContent(title, value: "Unknown") }
    }
}
