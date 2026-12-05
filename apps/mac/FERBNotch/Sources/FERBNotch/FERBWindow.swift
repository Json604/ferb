import AppKit
import SwiftUI
import NotchCore
import FerbKit

/// A page one step inside a Settings tab: the tab's card row with a chevron leads here, and the way back is at its top.
/// Never two steps in (the redesign's Settings rule). Each tab's own file names its pages (`SettingsInside.account`…).
struct SettingsInside: Hashable, Identifiable {
    let id: String
    /// Its name, beside the way back.
    let title: String
    init(_ id: String, _ title: String) {
        self.id = id
        self.title = title
    }
}

/// Where FERB's window is: one of its five places, and in Settings a tab and the page one step inside it.
struct WindowPlace: Hashable {
    var section: FERBSection
    var tab: SettingsTab = .inPlace
    var inside: SettingsInside?

    static func settings(_ tab: SettingsTab = .inPlace, inside: SettingsInside? = nil) -> WindowPlace {
        WindowPlace(section: .settings, tab: tab, inside: inside)
    }

    /// The window's places before the redesign (T-1369), by their old names, so a route or a value saved by an older
    /// FERB lands where that thing lives now (STORE-403): Tasks → Today, Schedules & Reminders → Week ahead, Noticed →
    /// Memory, and the thirteen Settings pages → their tab, one step in where they moved (Account → General,
    /// Stored data → Data, Advanced → About). Nil for a name FERB never had.
    static func legacy(_ name: String) -> WindowPlace? {
        switch name {
        case "tasks", "Tasks": return WindowPlace(section: .today)
        case "schedules", "Schedules & Reminders": return WindowPlace(section: .week)
        case "noticed", "Noticed", "memory", "Memory": return WindowPlace(section: .memory)
        case "settings", "Settings": return .settings()
        case "account", "Account": return .settings(.general, inside: .account)
        case "general", "General": return .settings(.general)
        case "notch", "Notch & Shortcuts": return .settings(.notch)
        case "notifications", "Sounds & Notifications": return .settings(.sound)
        case "ai", "Thinking", "AI": return .settings(.ai)
        case "browsers", "Browsers": return .settings(.browsers)
        case "permissions", "Permissions": return .settings(.permissions)
        case "phone", "Phone": return .settings(.phone)
        case "privacy", "Privacy", "data", "Data": return .settings(.data)
        case "stored", "Stored data": return .settings(.data, inside: .everythingStored)
        case "advanced", "Advanced": return .settings(.about, inside: .advanced)
        case "about", "About": return .settings(.about)
        default: return nil
        }
    }
}

extension SettingsInside {
    /// General › Account (the FERB account on this Mac, APP-1138).
    static let account = SettingsInside("account", "Account")
    /// Data › Everything FERB stores (the stored-data viewer, STORE-422).
    static let everythingStored = SettingsInside("stored", "Everything FERB stores")
    /// About › Advanced (checking FERB, diagnostics, logs and uninstalling).
    static let advanced = SettingsInside("advanced", "Advanced")
}

/// A request opened from Today or History: its task, and the place the way back returns to.
struct OpenedRequest: Hashable {
    let taskID: String
    let from: FERBSection
}

@MainActor
final class FERBWindowSelection: ObservableObject {
    /// The window opens on Today (the redesign: status is a place).
    @Published var section: FERBSection? = .today {
        didSet { if section != oldValue { opened = nil } }
    }
    /// Settings opens on In place, which answers whether everything FERB needs is here.
    @Published var settingsTab: SettingsTab = .inPlace {
        didSet { if settingsTab != oldValue { inside = nil } }
    }
    /// The page one step inside the tab; nil on the tab itself.
    @Published var inside: SettingsInside?
    /// A request opened from Today or History; nil on the place itself.
    @Published var opened: OpenedRequest?

    var place: WindowPlace {
        get { WindowPlace(section: section ?? .today, tab: settingsTab, inside: section == .settings ? inside : nil) }
        set {
            section = newValue.section
            if newValue.section == .settings {
                settingsTab = newValue.tab
                inside = newValue.inside
            }
        }
    }

    /// Opens a page one step inside the current tab.
    func open(_ page: SettingsInside) { inside = page }
    /// Back to the tab from a page inside it.
    func back() { inside = nil }

    var title: String {
        guard section == .settings else { return (section ?? .today).title }
        return inside?.title ?? settingsTab.title
    }
}

/// `setup.uninstall_browser_files`' answer (DMN-598) as Uninstall shows it: a line per file removed or refused, and
/// whether nothing is left for `ferb uninstall` to do in the browsers' folders.
struct BrowserFilesRemoval: Equatable {
    var lines: [String]
    var done: Bool

    init(lines: [String], done: Bool) {
        self.lines = lines
        self.done = done
    }

    /// From the daemon's reply; nil (it didn't answer, or is too old for the method): `ferb uninstall` does it all.
    init(reply: [String: Any]?) {
        guard let reply else {
            self.init(lines: [], done: false)
            return
        }
        let removed = (reply["removed"] as? [String] ?? []).map { "removed \($0)" }
        let failed = (reply["failed"] as? [[String: Any]] ?? []).map { row in
            "couldn't remove \(row["path"] as? String ?? "a file"): \(row["error"] as? String ?? "no reason given")"
        }
        let why = (reply["why"] as? String).map { [$0] } ?? []
        self.init(lines: removed + failed + why, done: reply["done"] as? Bool == true)
    }
}

/// What Settings needs from the rest of the app. Plan C's setup model and its `ferb` runner exist only in the installed
/// FERB.app: in a development build they are nil and their pages say so.
@MainActor
struct FERBAppActions {
    let feedback: SoundFeedback
    let cursor: CursorController
    /// The notch's model: the window's sidebar foot says what FERB is doing from it (nil in a test).
    var notch: NotchModel?
    var setHoverEnabled: ((Bool) -> Void)?
    /// Settings → Notch records the owner's shortcut to open FERB here (D24).
    var hotKeys: HotKeyCenter?
    var appVersion: String? = NotchModel.appVersion
    /// Plan C's: Settings → AI, Permissions and Browsers embed its step views on this model.
    var setup: SetupModel?
    /// Settings → General → Replay intro: the first-run intro's every beat again (kb area app).
    var replayIntro: (() -> Void)?
    /// Settings → General → Account (APP-1138): the owner's FERB account; nil in a development build that sets nothing up.
    var account: AccountSession?
    /// Runs FERB.app's own `ferb` with these arguments (plan C's runner, one at a time): each output line, then the exit
    /// status. False when another run is under way.
    var runFerb: ((_ arguments: [String], _ line: @escaping (String) -> Void,
                   _ done: @escaping (Int32) -> Void) -> Bool)?
    /// Runs before `ferb uninstall` (plan F removes FERB.app's login item and unregisters the background service
    /// here): nil to go on, else why not, and the uninstall doesn't run.
    var beforeUninstall: (@MainActor () async -> String?)?
    /// Runs first of all at Uninstall (DMN-598): the background service removes FERB's files from the browsers'
    /// folders while it still runs (it holds Full Disk Access; FERB.app doesn't).
    var removeBrowserFiles: (@MainActor () async -> BrowserFilesRemoval)?
    /// Plan F's: Settings → General → Startup.
    var loginItems: LoginItemController?
    var updates: UpdateCoordinator?
    /// Settings → Data → Everything FERB stores deleted a turn (STORE-424): the chat this app holds drops it (its request id).
    var turnDeleted: ((String) -> Void)?
    /// Settings → Data → Start a fresh conversation (STORE-425): nil when done, else why not.
    var freshConversation: (() async -> String?)?
    /// Settings → Phone reaches the phone link's helper through this: the daemon's connection, which relays the
    /// `phone.link_status`, `phone.pair_*` and `phone.relay_*` calls to the helper (S4, T-1204); nil: no phone link
    /// (the page says pairing isn't available).
    var phoneLink: (any DaemonRPCTransport)?
    /// Settings → General → Turn FERB off until I open it again (APP-1110): FERB's background service stopped for good
    /// and FERB.app quit; false when it couldn't (nothing was stopped). Nil where FERB.app doesn't run its own service
    /// (a development build).
    var turnOff: (@MainActor () async -> Bool)?
    /// The running tasks' names: Turn FERB off asks first when any runs, naming each.
    var runningTasks: @MainActor () -> [String] = { [] }
    var logsDirectory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ferb/logs", isDirectory: true)
    /// MAC-13 (APP-1165): FERB's own row in Notifications, not the general pane.
    var openNotificationSettings: () -> Void = {
        let id = Bundle.main.bundleIdentifier ?? "com.ferb.FERB"
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" + id) {
            NSWorkspace.shared.open(url)
        }
    }
}

/// The regular FERB window (L34 Phase E). It opens only when the owner asks (menu bar, ⌘,): their own foreground
/// action (rule 17).
@MainActor
final class FERBWindowController: NSObject, NSWindowDelegate {
    let store: FERBWindowStore
    let selection = FERBWindowSelection()
    private let actions: FERBAppActions
    /// Settings' models, shared with what says In place's problems in the chat (InPlaceAlerts); nil: the window's own.
    private let settingsModels: SettingsModels?
    private(set) var window: NSWindow?

    init(store: FERBWindowStore, actions: FERBAppActions, settingsModels: SettingsModels? = nil) {
        self.store = store
        self.actions = actions
        self.settingsModels = settingsModels
    }

    func select(_ place: WindowPlace) {
        selection.place = place
    }

    /// The Memory page, filtered to one import's source when given (a memory import notice's page card).
    func showMemory(importedFrom source: String?) {
        store.memoryFilter = source
        show(.memory)
        Task { await store.loadMemory() }
    }

    /// One of the five places; Settings opens on In place.
    func show(_ section: FERBSection) {
        show(section == .settings ? .settings() : WindowPlace(section: section))
    }

    /// A Settings tab, or a page one step inside it.
    func show(_ tab: SettingsTab, inside: SettingsInside? = nil) {
        show(.settings(tab, inside: inside))
    }

    func show(_ place: WindowPlace) {
        select(place)
        store.memoryReview.opened()        // MEM-485: the owner opened FERB's window
        if window == nil {
            let created = FERBAppWindow(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 760),
                                        styleMask: [.titled, .closable, .miniaturizable, .resizable,
                                                    .fullSizeContentView],
                                        backing: .buffered, defer: false)
            created.title = "FERB"
            created.titleVisibility = .hidden
            created.titlebarAppearsTransparent = true
            created.titlebarSeparatorStyle = .none
            created.backgroundColor = .black
            created.isOpaque = false
            created.minSize = NSSize(width: 880, height: 620)
            created.isReleasedWhenClosed = false
            created.delegate = self
            created.contentView = NSHostingView(rootView: FERBWindowView(store: store, selection: selection,
                                                                         actions: actions)
                .environment(\.settingsModels, settingsModels))
            created.center()
            created.setFrameAutosaveName("FERBWindow")
            window = created
        }
        if let window { AppWindowPresentation.show(window) }
    }

    /// Command-Q while this window is in front closes it and FERB keeps running (APP-654; owner, 2026-11-04: "cmd+q
    /// works but it quits it from the notch too"). True when it closed the window; otherwise the quit goes on.
    func closeOnQuitKey(keyWindow: NSWindow?) -> Bool {
        guard let window, keyWindow === window, window.isVisible else { return false }
        window.performClose(nil)
        return true
    }
}

/// FERB's window (T-1369, the redesign): black glass like the notch, a sidebar of five places on the same sheet of glass
/// with no line between it and the page (APP-632), FERB's status at the sidebar's foot, and the page beside it.
struct FERBWindowView: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions
    /// A page's confirmation is up: the sidebar dims with the page (WN-G19).
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar.modifier(PlaceConfirmDim(shown: confirming))
            // a place arriving rises into place while the last one fades out faster (re.window.frame, WindowPlacesParts)
            ZStack(alignment: .topLeading) {
                page.id(selection.section).transition(.placeArrives)
            }
            .animation(Motion.enter, value: selection.section)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // a file opened on a page shows over the page, in its box (FileViewerSpot); another page closes it
            .environment(\.fileViewerSpot, store.viewer)
            .fileViewer(store.viewer, inset: EdgeInsets(top: Space.l, leading: Space.l, bottom: Space.l, trailing: Space.l),
                        dim: 0.45)
            .onChange(of: selection.section) { _, _ in store.viewer.close() }
            .onDisappear { store.viewer.close() }
            .task(id: selection.section) { await store.refresh(selection.section ?? .today) }
            .onPreferenceChange(PlaceConfirmingKey.self) { confirming = $0 }
        }
        .frame(minWidth: 880, minHeight: 620)
        .font(Ink.body.font)
        .foregroundStyle(Tone.text)
        .background { WindowGlass() }
        // Settings' models for the window's life, its questions over the whole window, its tabs' lamps (SettingsInPlace.swift)
        .settingsHost(store: store, actions: actions)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 52)                          // room for the window's own traffic lights
            ScrollView(showsIndicators: true) {
                // the five places, their hover, press and sliding light, and the lamps (WindowPlacesParts.swift)
                PlacesList(store: store, selection: selection, notch: actions.notch)
                    .padding(.horizontal, Space.m)
                    .padding(.bottom, Space.l)
            }
            Spacer(minLength: 0)
            SidebarFoot(notch: actions.notch, store: store).padding(.horizontal, 18).padding(.bottom, 18)
        }
        .frame(width: 224)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var page: some View {
        switch selection.section ?? .today {
        case .today: TodayPage(store: store, selection: selection, actions: actions)
        case .history: HistoryPage(store: store, selection: selection, actions: actions)
        case .week: WeekAheadPage(store: store, selection: selection, actions: actions)
        case .memory: MemoryPlacePage(store: store, selection: selection, actions: actions)
        case .settings: SettingsFrame(store: store, selection: selection, actions: actions)
        }
    }
}

/// The window's glass: FERB's own behind-window frost (progressive, APP-785) under the design kit's ink, lighter toward
/// the page so pages are readable (APP-631), the page side one step lighter with no edge (APP-632). With Reduce
/// Transparency it is solid ink, as the kit's Frost is.
struct WindowGlass: View {
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        ZStack {
            if solid {
                Tone.ink1
            } else {
                SetupGlass()
                LinearGradient(stops: [.init(color: Tone.ink1.opacity(0.80), location: 0),
                                       .init(color: Tone.ink1.opacity(0.66), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            LinearGradient(stops: [.init(color: .clear, location: 0.12), .init(color: Tone.text.opacity(0.035), location: 0.34)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .ignoresSafeArea()
    }
}

/// The sidebar's foot: FERB's mark and what it is doing, in two short lines, from the same state the menu bar shows
/// (MenuBarState), and "Settings needs you" while a Settings tab's lamp is on and nothing else waits
/// (re.window.sidebar). The lab's foot is the two lines only: no button under it (APP-1192). Without the notch (a test)
/// it says nothing.
struct SidebarFoot: View {
    let notch: NotchModel?
    let store: FERBWindowStore

    var body: some View {
        if let notch { Live(model: notch, store: store) }
    }

    /// Two lines only, as the lab's foot draws them (APP-1192): no button under them.
    private struct Live: View {
        @ObservedObject var model: NotchModel
        @ObservedObject var store: FERBWindowStore
        var body: some View {
            let foot = WindowFoot(state: model.menuBarState, running: model.runningTasks.count,
                                  questions: model.pendingApprovals.count, settingsNeedsYou: !store.settingsLamps.isEmpty)
            SidebarStatus(foot.mood, foot.line, foot.detail)
                .animation(Motion.quick, value: foot)
                .accessibilityElement(children: .combine)
        }
    }
}

/// The two lines at the sidebar's foot and the mark's mood, from the menu bar's state and its counts, in the lab's
/// words (re.window.sidebar's `Foot`): a question waiting keeps the working mood while tasks run, and stopped says how
/// to resume.
struct WindowFoot: Equatable {
    let mood: Mood
    let line: String
    let detail: String

    /// `settingsNeedsYou`: a Settings tab's lamp is lit; with no question waiting, the second line says so.
    init(state: MenuBarState, running: Int, questions: Int, settingsNeedsYou: Bool = false) {
        let working = running == 0 ? "Not working on anything" : (running == 1 ? "Working on 1 task" : "Working on \(running) tasks")
        let waiting = questions == 0 ? (settingsNeedsYou ? "Settings needs you" : "Nothing is waiting for you")
            : (questions == 1 ? "1 is waiting for you" : "\(questions) are waiting for you")
        switch state {
        case .connecting: (mood, line, detail) = (.paused, MenuBarState.connecting.statusLine, waiting)
        case .settingUp: (mood, line, detail) = (.paused, MenuBarState.settingUp.statusLine, waiting)
        case .notRunning: (mood, line, detail) = (.paused, "FERB isn’t answering", "It’s starting again by itself")
        case .needsYou: (mood, line, detail) = (running > 0 ? .working : .asks, working, waiting)
        case .stopped: (mood, line, detail) = (.paused, "FERB is stopped", "Resume it on Today")
        case .paused: (mood, line, detail) = (.paused, Self.head(.paused), Self.rest(.paused))
        case .working: (mood, line, detail) = (.working, working, waiting)
        case .ready: (mood, line, detail) = (.ready, "Ready", waiting)
        }
    }

    /// The menu bar's own words for a state, as the foot's two short lines: "Paused: FERB records nothing" is "Paused",
    /// then "FERB records nothing", so neither is cut off in the sidebar's width.
    static func head(_ state: MenuBarState) -> String {
        String(state.statusLine.split(separator: ":", maxSplits: 1).first ?? "")
    }

    static func rest(_ state: MenuBarState) -> String {
        let parts = state.statusLine.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return "" }
        let words = parts[1].trimmingCharacters(in: .whitespaces)
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// A page of the window: its title, one line about it, and its content in a column that stays readable; with `back`,
/// the way back above the title (a request opened from Today or History). The design kit's `Page` with that one
/// addition.
struct PlacePage<Trailing: View, Content: View>: View {
    let title: String
    let subtitle: String
    var back: (title: String, action: () -> Void)?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, _ subtitle: String, back: (title: String, action: () -> Void)? = nil,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.back = back
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        ScrollView(showsIndicators: true) {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    if let back {
                        Button(action: back.action) {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.left").font(.system(size: 9, weight: .bold))
                                Text(back.title)
                            }
                        }
                        .buttonStyle(.ferb(.quiet, compact: true))
                        .padding(.leading, -Space.s)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).ink(.display)
                            Text(subtitle).ink(.body, .dim).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: Space.m)
                        trailing
                    }
                }
                content
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, Space.xxl)
            .padding(.top, 28)
            .padding(.bottom, Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Settings in the window: its title, the ten tabs, and the chosen tab's cards; inside a tab, the way back and the
/// page's name above the page. Every tab fits the window without scrolling; a page inside may scroll.
struct SettingsFrame: View {
    @ObservedObject var store: FERBWindowStore
    @ObservedObject var selection: FERBWindowSelection
    let actions: FERBAppActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").ink(.display)
            SettingsTabs(selection.settingsTab.title, lamps: Set(store.settingsLamps.map(\.title))) { name in
                if let tab = SettingsTab(title: name) {
                    withAnimation(Motion.panel) { selection.settingsTab = tab; selection.inside = nil }
                }
            }
            .padding(.top, Space.l)
            if let inside = selection.inside {
                BackLink(to: selection.settingsTab.title, title: inside.title) { withAnimation(Motion.move) { selection.back() } }
                    .padding(.top, Space.l)
                    .transition(.opacity)
            }
            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    SettingsView(store: store, selection: selection, actions: actions)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, selection.inside == nil ? Space.xl : Space.m)
                .padding(.bottom, Space.xxl)
            }
        }
        .frame(maxWidth: 700, alignment: .leading)
        .padding(.horizontal, Space.xxl)
        .padding(.top, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The window's problem and note lines, where a page shows them: what FERB refused or couldn't reach, in its words, and
/// the last action's result.
struct WindowNotes: View {
    @ObservedObject var store: FERBWindowStore
    var body: some View {
        if store.problem != nil || store.note != nil {
            VStack(alignment: .leading, spacing: Space.s) {
                if let problem = store.problem { Problem(problem).textSelection(.enabled) }
                if let note = store.note { Text(note).ink(.note, .dim).textSelection(.enabled) }
            }
            .transition(.arrive)
        }
    }
}

/// The same quiet, rounded surfaces and controls as the setup and notch.
struct WindowCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct WindowPage<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 30).padding(.bottom, 28)
        }
    }
}

struct WindowSectionLabel: View {
    let title: String
    var count: Int? = nil
    var body: some View {
        HStack(spacing: 8) {
            Text(title.uppercased()).tracking(1.5)
            if let count { Text(String(count)).monospacedDigit().foregroundStyle(.white.opacity(0.28)) }
        }
        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
        .padding(.top, 6).padding(.bottom, 3)
    }
}

struct WindowSettingsSection<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { WindowSectionLabel(title: title) }
            WindowCard { VStack(alignment: .leading, spacing: 16) { content } }
                .toggleStyle(WindowToggleStyle())
                .labeledContentStyle(WindowSettingLabelStyle())
        }.padding(.bottom, 10)
    }
}

/// Keep the controls on one trailing axis while retaining the native switch interaction.
private struct WindowToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 20) {
            configuration.label.accessibilityHidden(true)
            Spacer(minLength: 12)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden().toggleStyle(.switch)
        }
    }
}

private struct WindowSettingLabelStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            configuration.label
            Spacer(minLength: 12)
            configuration.content.foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}
